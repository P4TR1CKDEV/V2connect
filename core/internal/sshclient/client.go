package sshclient

import (
	"context"
	"crypto/tls"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"strconv"
	"strings"
	"sync"
	"time"

	utls "github.com/refraction-networking/utls"
	"golang.org/x/crypto/ssh"

	"github.com/imran/v2connect/core/internal/config"
	"github.com/imran/v2connect/core/internal/payload"
)

// LoggerCallback forwards handshake events into v2core's ring logger.
type LoggerCallback func(level, tag, format string, args ...any)

// Tunnel manages a persistent, auto-keepalive SSH connection over Direct, TLS/SNI,
// HTTP Proxy + Payload, WebSocket, or an externally supplied transport conn (e.g. DNSTT).
type Tunnel struct {
	mu      sync.Mutex
	profile config.Profile
	timeout time.Duration
	ipv6    bool
	logf    LoggerCallback
	client  *ssh.Client
	cancel  context.CancelFunc
}

func NewTunnel(profile config.Profile, timeout time.Duration, enableIPv6 bool, logf LoggerCallback) *Tunnel {
	if timeout <= 0 {
		timeout = 10 * time.Second
	}
	if logf == nil {
		logf = func(string, string, string, ...any) {}
	}
	return &Tunnel{
		profile: profile,
		timeout: timeout,
		ipv6:    enableIPv6,
		logf:    logf,
	}
}

// Connect establishes the transport chain + SSH handshake.
func (t *Tunnel) Connect(ctx context.Context) error {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.connectLocked(ctx, nil)
}

// ConnectOverConn runs the SSH handshake over an already-established stream (e.g. DNSTT).
func (t *Tunnel) ConnectOverConn(ctx context.Context, transport net.Conn) error {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.connectLocked(ctx, transport)
}

func (t *Tunnel) connectLocked(ctx context.Context, presetConn net.Conn) error {
	if t.profile.Address == "" || t.profile.Port <= 0 {
		return errors.New("SSH server address and port are required")
	}

	sshCfg, err := t.buildSSHConfig()
	if err != nil {
		return err
	}

	var rawConn net.Conn
	if presetConn != nil {
		rawConn = presetConn
	} else {
		rawConn, err = t.dialTransport(ctx)
		if err != nil {
			return err
		}
	}

	targetAddr := net.JoinHostPort(t.profile.Address, strconv.Itoa(t.profile.Port))
	if deadline, ok := ctx.Deadline(); ok {
		_ = rawConn.SetDeadline(deadline)
	} else {
		_ = rawConn.SetDeadline(time.Now().Add(t.timeout))
	}

	t.logf("INFO", "SSH", "Performing SSH handshake with %s (user=%s)...", targetAddr, t.profile.Username)
	c, chans, reqs, err := ssh.NewClientConn(rawConn, targetAddr, sshCfg)
	if err != nil {
		_ = rawConn.Close()
		return fmt.Errorf("SSH handshake failed: %w", err)
	}
	_ = rawConn.SetDeadline(time.Time{})

	client := ssh.NewClient(c, chans, reqs)
	t.client = client

	keepCtx, cancel := context.WithCancel(context.Background())
	t.cancel = cancel

	keepAlive := 25 * time.Second
	if t.profile.SSH != nil && t.profile.SSH.KeepAliveSecs > 0 {
		keepAlive = time.Duration(t.profile.SSH.KeepAliveSecs) * time.Second
	}
	go t.keepAliveLoop(keepCtx, client, keepAlive)

	t.logf("INFO", "SSH", "SSH session authenticated cleanly (%s)", targetAddr)
	return nil
}

// DialContext opens a forwarded TCP stream through the SSH tunnel.
func (t *Tunnel) DialContext(ctx context.Context, network, addr string) (net.Conn, error) {
	t.mu.Lock()
	client := t.client
	t.mu.Unlock()

	if client == nil {
		if err := t.Connect(ctx); err != nil {
			return nil, err
		}
		t.mu.Lock()
		client = t.client
		t.mu.Unlock()
	}

	// Handle UDP via badvpn-udpgw if configured on the SSH server.
	if strings.HasPrefix(network, "udp") && t.profile.SSH != nil && t.profile.SSH.UDPGWPort > 0 {
		return t.dialUDPGW(client, addr, t.profile.SSH.UDPGWPort)
	}

	type dialRes struct {
		c   net.Conn
		err error
	}
	ch := make(chan dialRes, 1)
	go func() {
		conn, err := client.Dial("tcp", addr)
		ch <- dialRes{conn, err}
	}()

	select {
	case <-ctx.Done():
		return nil, ctx.Err()
	case r := <-ch:
		return r.c, r.err
	}
}

// Close shuts down the SSH client and keepalive loop.
func (t *Tunnel) Close() error {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.cancel != nil {
		t.cancel()
		t.cancel = nil
	}
	if t.client != nil {
		err := t.client.Close()
		t.client = nil
		return err
	}
	return nil
}

func (t *Tunnel) buildSSHConfig() (*ssh.ClientConfig, error) {
	var auths []ssh.AuthMethod
	if t.profile.SSH != nil && strings.TrimSpace(t.profile.SSH.PrivateKey) != "" {
		signer, err := ssh.ParsePrivateKey([]byte(t.profile.SSH.PrivateKey))
		if err != nil {
			return nil, fmt.Errorf("parse SSH private key: %w", err)
		}
		auths = append(auths, ssh.PublicKeys(signer))
	}
	if t.profile.Password != "" {
		auths = append(auths,
			ssh.Password(t.profile.Password),
			ssh.KeyboardInteractive(func(_, _ string, questions []string, _ []bool) ([]string, error) {
				ans := make([]string, len(questions))
				for i := range ans {
					ans[i] = t.profile.Password
				}
				return ans, nil
			}),
		)
	}
	if len(auths) == 0 {
		return nil, errors.New("SSH requires password or private key")
	}
	return &ssh.ClientConfig{
		User:            t.profile.Username,
		Auth:            auths,
		HostKeyCallback: ssh.InsecureIgnoreHostKey(),
		Timeout:         t.timeout,
	}, nil
}

func (t *Tunnel) dialTransport(ctx context.Context) (net.Conn, error) {
	network := "tcp4"
	if t.ipv6 {
		network = "tcp"
	}
	dialer := &net.Dialer{Timeout: t.timeout, KeepAlive: 30 * time.Second}

	mode := t.profile.Injection.Mode
	if mode == "" {
		switch {
		case t.profile.Injection.ProxyHost != "" && t.profile.TLS.Enabled:
			mode = config.InjectProxyPayloadSNI
		case t.profile.Injection.ProxyHost != "":
			mode = config.InjectProxyPayload
		case t.profile.Injection.Payload != "" && t.profile.TLS.Enabled:
			mode = config.InjectPayloadSNI
		case t.profile.Injection.Payload != "":
			mode = config.InjectPayload
		case t.profile.TLS.Enabled:
			mode = config.InjectDirectSNI
		default:
			mode = config.InjectDirect
		}
	}

	targetHost := t.profile.Address
	targetPort := t.profile.Port
	dialAddr := net.JoinHostPort(targetHost, strconv.Itoa(targetPort))

	// Use intermediate HTTP proxy when mode is proxy_*
	if mode == config.InjectProxyPayload || mode == config.InjectProxyPayloadSNI {
		pHost := t.profile.Injection.ProxyHost
		pPort := t.profile.Injection.ProxyPort
		if pHost == "" || pPort <= 0 {
			return nil, errors.New("proxy injection mode requires proxy_host and proxy_port")
		}
		dialAddr = net.JoinHostPort(pHost, strconv.Itoa(pPort))
	}

	t.logf("INFO", "SSH", "Dialing transport [%s] -> %s", mode, dialAddr)
	conn, err := dialer.DialContext(ctx, network, dialAddr)
	if err != nil {
		return nil, fmt.Errorf("dial transport %s: %w", dialAddr, err)
	}

	// Wrap in TLS / uTLS with SNI spoofing when requested.
	needsTLS := mode == config.InjectDirectSNI ||
		mode == config.InjectPayloadSNI ||
		mode == config.InjectProxyPayloadSNI ||
		mode == config.InjectWebSocketTLS ||
		t.profile.TLS.Enabled

	if needsTLS {
		sni := t.profile.TLS.ServerName
		if sni == "" {
			sni = targetHost
		}
		tlsConn, err := wrapTLSWithFingerprint(ctx, conn, sni, t.profile.TLS.Fingerprint, true)
		if err != nil {
			_ = conn.Close()
			return nil, fmt.Errorf("TLS/SNI handshake (%s): %w", sni, err)
		}
		conn = tlsConn
		t.logf("INFO", "TLS", "SNI handshake succeeded (sni=%s, fp=%s)", sni, t.profile.TLS.Fingerprint)
	}

	// Apply NetMod / HTTP Custom Payload + Response Replacer when needed.
	tmpl := t.profile.Injection.Payload
	if tmpl == "" && (mode == config.InjectWebSocket || mode == config.InjectWebSocketTLS) {
		sni := t.profile.TLS.ServerName
		if sni == "" {
			sni = targetHost
		}
		path := t.profile.Transport.Path
		if path == "" {
			path = "/"
		}
		tmpl = fmt.Sprintf(
			"GET %s HTTP/1.1[crlf]Host: %s[crlf]Upgrade: websocket[crlf]Connection: Upgrade[crlf][crlf]",
			path, sni,
		)
	}
	if tmpl == "" && (mode == config.InjectProxyPayload || mode == config.InjectProxyPayloadSNI) {
		tmpl = "CONNECT [host_port] [protocol][crlf]Host: [host_port][crlf][crlf]"
	}

	if tmpl != "" {
		rules := append([]config.ResponseRule{}, t.profile.Injection.ResponseReplace...)
		if t.profile.Injection.ResponseStatus != "" && len(rules) == 0 {
			rules = append(rules, config.ResponseRule{
				Match:       "101 Switching Protocols",
				Replacement: t.profile.Injection.ResponseStatus,
			})
		}
		injected, res, err := payload.Inject(ctx, conn, tmpl, payload.Vars{
			TargetHost: targetHost,
			TargetPort: targetPort,
			SNI:        t.profile.TLS.ServerName,
		}, rules)
		if err != nil {
			_ = conn.Close()
			return nil, fmt.Errorf("HTTP payload injection failed: %w", err)
		}
		t.logf("INFO", "PAYLOAD", "Response: %s -> %s", res.RawStatusLine, res.RewrittenStatus)
		conn = injected
	}

	return conn, nil
}

func wrapTLSWithFingerprint(ctx context.Context, raw net.Conn, sni, fp string, insecure bool) (net.Conn, error) {
	if fp == "" {
		c := tls.Client(raw, &tls.Config{
			ServerName:         sni,
			InsecureSkipVerify: insecure,
		})
		if err := c.HandshakeContext(ctx); err != nil {
			return nil, err
		}
		return c, nil
	}

	var helloID utls.ClientHelloID
	switch strings.ToLower(fp) {
	case "firefox":
		helloID = utls.HelloFirefox_Auto
	case "ios":
		helloID = utls.HelloIOS_Auto
	case "random", "randomized":
		helloID = utls.HelloRandomized
	default:
		helloID = utls.HelloChrome_Auto
	}

	uConn := utls.UClient(raw, &utls.Config{
		ServerName:         sni,
		InsecureSkipVerify: insecure,
	}, helloID)
	if err := uConn.HandshakeContext(ctx); err != nil {
		return nil, err
	}
	return uConn, nil
}

func (t *Tunnel) keepAliveLoop(ctx context.Context, client *ssh.Client, interval time.Duration) {
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			_, _, err := client.SendRequest("keepalive@v2connect", true, nil)
			if err != nil {
				t.logf("WARN", "SSH", "Keepalive failed: %v", err)
				return
			}
		}
	}
}

// dialUDPGW opens a badvpn-udpgw framed stream over SSH (port 7300) for UDP datagrams.
func (t *Tunnel) dialUDPGW(client *ssh.Client, dstAddr string, udpgwPort int) (net.Conn, error) {
	gwAddr := fmt.Sprintf("127.0.0.1:%d", udpgwPort)
	stream, err := client.Dial("tcp", gwAddr)
	if err != nil {
		return nil, fmt.Errorf("dial badvpn-udpgw %s: %w", gwAddr, err)
	}
	host, portStr, err := net.SplitHostPort(dstAddr)
	if err != nil {
		_ = stream.Close()
		return nil, err
	}
	ip := net.ParseIP(host).To4()
	if ip == nil {
		ips, err := net.LookupIP(host)
		if err != nil || len(ips) == 0 {
			_ = stream.Close()
			return nil, fmt.Errorf("udpgw resolve %s failed", host)
		}
		ip = ips[0].To4()
	}
	port, _ := strconv.Atoi(portStr)
	return &udpgwConn{
		Conn:    stream,
		dstIP:   ip,
		dstPort: uint16(port),
		connID:  1,
	}, nil
}

type udpgwConn struct {
	net.Conn
	dstIP   net.IP
	dstPort uint16
	connID  uint16
}

// Write encodes a badvpn-udpgw frame: [uint16 LE size][flags:1][conn_id:2][ipv4:4][port:2 BE][payload].
func (u *udpgwConn) Write(p []byte) (int, error) {
	bodyLen := 1 + 2 + 4 + 2 + len(p)
	frame := make([]byte, 2+bodyLen)
	binary.LittleEndian.PutUint16(frame[0:2], uint16(bodyLen))
	frame[2] = 0x00 // IPv4 flag
	binary.LittleEndian.PutUint16(frame[3:5], u.connID)
	copy(frame[5:9], u.dstIP.To4())
	binary.BigEndian.PutUint16(frame[9:11], u.dstPort)
	copy(frame[11:], p)

	if _, err := u.Conn.Write(frame); err != nil {
		return 0, err
	}
	return len(p), nil
}

// Read decodes a badvpn-udpgw response frame and returns the raw UDP payload.
func (u *udpgwConn) Read(p []byte) (int, error) {
	var lenBuf [2]byte
	if _, err := io.ReadFull(u.Conn, lenBuf[:]); err != nil {
		return 0, err
	}
	bodyLen := int(binary.LittleEndian.Uint16(lenBuf[:]))
	if bodyLen < 9 {
		return 0, errors.New("short udpgw frame")
	}
	body := make([]byte, bodyLen)
	if _, err := io.ReadFull(u.Conn, body); err != nil {
		return 0, err
	}
	n := copy(p, body[9:])
	return n, nil
}
