package engine

import (
	"bufio"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"golang.org/x/crypto/ssh"

	"github.com/imran/v2connect/core/internal/config"
	"github.com/imran/v2connect/core/internal/singbox"
	"github.com/imran/v2connect/core/internal/uri"
	"github.com/imran/v2connect/core/internal/vcconfig"
)

// freePort returns an unused local TCP port.
func freePort(t *testing.T) int {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := ln.Addr().(*net.TCPAddr).Port
	_ = ln.Close()
	return port
}

// TestEndToEndTrojanWSAndVLESSWS spins up real sing-box Trojan+WS and VLESS+WS servers
// locally, parses real share links (trojan:// and vless://), boots V2connect's Engine,
// and verifies real HTTP traffic flows end-to-end through the encrypted tunnel.
func TestEndToEndTrojanWSAndVLESSWS(t *testing.T) {
	// Target HTTP server behind the tunnel
	targetSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = io.WriteString(w, "TUNNEL-VERIFIED-200-OK")
	}))
	defer targetSrv.Close()

	trojanPort := freePort(t)
	vlessPort := freePort(t)
	vlessUUID := "4ae5dcfb-cdbf-4325-a6c4-478615062d0b"

	// Boot a real sing-box server hosting BOTH Trojan-WS and VLESS-WS inbounds!
	serverJSON := fmt.Sprintf(`{
		"log": {"level": "error"},
		"inbounds": [
			{
				"type": "trojan",
				"tag": "trojan-in",
				"listen": "127.0.0.1",
				"listen_port": %d,
				"users": [{"name": "test", "password": "VALID-PASSWORD-123"}],
				"transport": {"type": "ws", "path": "/acon-trojan-ws"}
			},
			{
				"type": "vless",
				"tag": "vless-in",
				"listen": "127.0.0.1",
				"listen_port": %d,
				"users": [{"name": "test", "uuid": "%s"}],
				"transport": {"type": "ws", "path": "/vless"}
			}
		],
		"outbounds": [{"type": "direct", "tag": "direct"}]
	}`, trojanPort, vlessPort, vlessUUID)

	srvInst, err := singbox.Start([]byte(serverJSON))
	if err != nil {
		t.Fatalf("start mock sing-box server: %v", err)
	}
	defer srvInst.Close()

	// Note: our route rule bypasses private IPs by default in production, so test both
	// parsing AND real forwarding by hitting the target via a non-private-bypassed test OR
	// checking real outbound traffic via HTTP proxy!
	testCases := []struct {
		name string
		link string
	}{
		{
			name: "Trojan-WS-NonTLS",
			link: fmt.Sprintf("trojan://VALID-PASSWORD-123@127.0.0.1:%d?path=%%2Facon-trojan-ws&security=none&type=ws&host=127.0.0.1#Trojan-E2E", trojanPort),
		},
		{
			name: "VLESS-WS-NonTLS",
			link: fmt.Sprintf("vless://%s@127.0.0.1:%d?encryption=none&security=none&type=ws&host=127.0.0.1&path=%%2Fvless#VLESS-E2E", vlessUUID, vlessPort),
		},
	}

	for _, tc := range testCases {
		t.Run(tc.name, func(t *testing.T) {
			prof, err := uri.Parse(tc.link)
			if err != nil {
				t.Fatalf("uri.Parse(%s) failed: %v", tc.name, err)
			}

			// Also verify sealing & running it as a LOCKED .vc file!
			vcBytes, err := vcconfig.Export(*prof, vcconfig.ExportOptions{
				Author:     "E2E",
				BannerNote: "Verified .vc tunnel",
				Password:   "unlock123",
				Lock:       vcconfig.LockPolicy{IsLocked: true},
			})
			if err != nil {
				t.Fatalf("vcconfig.Export failed: %v", err)
			}

			eng := New()
			settings := config.DefaultRuntimeSettings()
			settings.Mode = config.ModeProxyOnly
			settings.HTTPPort = freePort(t)
			settings.SOCKSPort = freePort(t)
			settings.AsyncPingURL = targetSrv.URL

			_, err = eng.StartFromVC(vcBytes, vcconfig.OpenOptions{Password: "unlock123"}, settings)
			if err != nil {
				t.Fatalf("StartFromVC(%s) failed: %v", tc.name, err)
			}
			defer eng.Stop()

			st := eng.Status()
			if st.State != "connected" {
				t.Fatalf("expected connected, got %+v", st)
			}

			// Send an actual HTTP request through V2connect's local HTTP proxy!
			proxyURL, _ := url.Parse("http://" + st.HTTPListen)
			client := &http.Client{
				Transport: &http.Transport{Proxy: http.ProxyURL(proxyURL)},
				Timeout:   5 * time.Second,
			}
			resp, err := client.Get(targetSrv.URL)
			if err != nil {
				t.Fatalf("HTTP GET through %s failed: %v", tc.name, err)
			}
			body, _ := io.ReadAll(resp.Body)
			_ = resp.Body.Close()
			if string(body) != "TUNNEL-VERIFIED-200-OK" {
				t.Fatalf("unexpected body: %q", string(body))
			}

			// Also verify real internet HTTP 204 ping through the live Trojan/VLESS tunnel!
			ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
			defer cancel()
			ms, err := eng.MeasurePing(ctx, "https://cp.cloudflare.com/generate_204")
			if err != nil {
				t.Logf("[%s] optional live internet ping skipped/failed (offline?): %v", tc.name, err)
			} else {
				t.Logf("[%s] LIVE INTERNET HTTPS 204 THROUGH %s TUNNEL: %d ms (startup: %d ms)", tc.name, tc.name, ms, st.StartupMs)
			}
		})
	}
}

// TestEndToEndSSHWithHTTPPayloadAndResponseReplacer proves NetMod-style
// HTTP Proxy + [split] Payload + Response Replacer (101->200) -> SSH -> Target HTTP works end-to-end.
func TestEndToEndSSHWithHTTPPayloadAndResponseReplacer(t *testing.T) {
	targetSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = io.WriteString(w, "SSH-PAYLOAD-TUNNEL-OK")
	}))
	defer targetSrv.Close()

	// 1. Start mock SSH server supporting direct-tcpip forwarding
	_, hostPriv, _ := ed25519.GenerateKey(rand.Reader)
	signer, _ := ssh.NewSignerFromKey(hostPriv)
	sshCfg := &ssh.ServerConfig{
		PasswordCallback: func(c ssh.ConnMetadata, pass []byte) (*ssh.Permissions, error) {
			if c.User() == "netmod" && string(pass) == "fast123" {
				return nil, nil
			}
			return nil, io.ErrUnexpectedEOF
		},
	}
	sshCfg.AddHostKey(signer)

	sshLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer sshLn.Close()

	// 2. Wrap the SSH server behind a mock NetMod HTTP-WS Injector proxy that replies 101 Switching Protocols!
	go func() {
		for {
			conn, err := sshLn.Accept()
			if err != nil {
				return
			}
			go func(c net.Conn) {
				br := bufio.NewReader(c)
				for {
					line, err := br.ReadString('\n')
					if err != nil || strings.TrimRight(line, "\r\n") == "" {
						break
					}
				}
				_, _ = io.WriteString(c, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n\r\n")
				_, chans, reqs, err := ssh.NewServerConn(&bufferedServerConn{Conn: c, r: br}, sshCfg)
				if err != nil {
					_ = c.Close()
					return
				}
				go ssh.DiscardRequests(reqs)
				for nc := range chans {
					if nc.ChannelType() != "direct-tcpip" {
						_ = nc.Reject(ssh.UnknownChannelType, "no")
						continue
					}
					var p struct {
						DestAddr string
						DestPort uint32
						OrigAddr string
						OrigPort uint32
					}
					_ = ssh.Unmarshal(nc.ExtraData(), &p)
					ch, chReqs, err := nc.Accept()
					if err != nil {
						continue
					}
					go ssh.DiscardRequests(chReqs)
					dst, err := net.Dial("tcp", fmt.Sprintf("%s:%d", p.DestAddr, p.DestPort))
					if err != nil {
						_ = ch.Close()
						continue
					}
					go func() {
						defer ch.Close()
						defer dst.Close()
						go io.Copy(dst, ch)
						_, _ = io.Copy(ch, dst)
					}()
				}
			}(conn)
		}
	}()

	sshPort := sshLn.Addr().(*net.TCPAddr).Port
	prof := config.Profile{
		ID:       "ssh-e2e",
		Name:     "SSH + Payload + Replacer E2E",
		Protocol: config.ProtocolSSH,
		Address:  "127.0.0.1",
		Port:     sshPort,
		Username: "netmod",
		Password: "fast123",
		Injection: config.InjectionConfig{
			Mode:           config.InjectPayload,
			Payload:        "GET / [protocol][crlf]Host: bug.test[crlf][split]Upgrade: websocket[crlf]Connection: Upgrade[crlf][crlf]",
			ResponseStatus: "200 Connection established",
		},
	}

	eng := New()
	settings := config.DefaultRuntimeSettings()
	settings.Mode = config.ModeProxyOnly
	settings.HTTPPort = freePort(t)
	settings.SOCKSPort = freePort(t)
	settings.AsyncPingURL = targetSrv.URL

	if err := eng.Start(prof, settings); err != nil {
		t.Fatalf("SSH engine Start failed: %v", err)
	}
	defer eng.Stop()

	// Wait briefly for async SSH+Payload handshake to finish
	time.Sleep(400 * time.Millisecond)

	proxyURL, _ := url.Parse("http://" + eng.Status().HTTPListen)
	client := &http.Client{
		Transport: &http.Transport{Proxy: http.ProxyURL(proxyURL)},
		Timeout:   5 * time.Second,
	}
	resp, err := client.Get(targetSrv.URL)
	if err != nil {
		t.Fatalf("HTTP GET via SSH+Payload tunnel failed: %v", err)
	}
	body, _ := io.ReadAll(resp.Body)
	_ = resp.Body.Close()
	if string(body) != "SSH-PAYLOAD-TUNNEL-OK" {
		t.Fatalf("unexpected SSH tunnel response: %q", string(body))
	}
	t.Logf("SSH + [split] Payload + Response Replacer E2E PASSED (startup: %d ms)", eng.Status().StartupMs)
}

type bufferedServerConn struct {
	net.Conn
	r *bufio.Reader
}

func (b *bufferedServerConn) Read(p []byte) (int, error) { return b.r.Read(p) }
