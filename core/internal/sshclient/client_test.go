package sshclient

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"io"
	"net"
	"testing"
	"time"

	"golang.org/x/crypto/ssh"

	"github.com/imran/v2connect/core/internal/config"
)

func TestSSHDirectTunnelEndToEnd(t *testing.T) {
	// 1. Start a local TCP echo server as the destination behind SSH.
	echoLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer echoLn.Close()
	go func() {
		for {
			c, err := echoLn.Accept()
			if err != nil {
				return
			}
			go func(conn net.Conn) {
				defer conn.Close()
				_, _ = io.Copy(conn, conn)
			}(c)
		}
	}()

	// 2. Start an in-process mock SSH server supporting direct-tcpip forwarding.
	_, hostPriv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	signer, err := ssh.NewSignerFromKey(hostPriv)
	if err != nil {
		t.Fatal(err)
	}

	srvCfg := &ssh.ServerConfig{
		PasswordCallback: func(c ssh.ConnMetadata, pass []byte) (*ssh.Permissions, error) {
			if c.User() == "v2user" && string(pass) == "v2pass" {
				return nil, nil
			}
			return nil, io.ErrUnexpectedEOF
		},
	}
	srvCfg.AddHostKey(signer)

	sshLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer sshLn.Close()

	go func() {
		conn, err := sshLn.Accept()
		if err != nil {
			return
		}
		_, chans, reqs, err := ssh.NewServerConn(conn, srvCfg)
		if err != nil {
			return
		}
		go ssh.DiscardRequests(reqs)
		for newChan := range chans {
			if newChan.ChannelType() != "direct-tcpip" {
				_ = newChan.Reject(ssh.UnknownChannelType, "unsupported")
				continue
			}
			var payload struct {
				DestAddr string
				DestPort uint32
				OrigAddr string
				OrigPort uint32
			}
			_ = ssh.Unmarshal(newChan.ExtraData(), &payload)
			ch, requests, err := newChan.Accept()
			if err != nil {
				continue
			}
			go ssh.DiscardRequests(requests)
			dst, err := net.Dial("tcp", echoLn.Addr().String())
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
	}()

	// 3. Connect V2connect's native Go SSH client and tunnel traffic to echoLn.
	sshAddr := sshLn.Addr().(*net.TCPAddr)
	prof := config.Profile{
		Name:     "Local SSH Test",
		Protocol: config.ProtocolSSH,
		Address:  "127.0.0.1",
		Port:     sshAddr.Port,
		Username: "v2user",
		Password: "v2pass",
		Injection: config.InjectionConfig{
			Mode: config.InjectDirect,
		},
	}

	tun := NewTunnel(prof, 4*time.Second, false, nil)
	defer tun.Close()

	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer cancel()

	if err := tun.Connect(ctx); err != nil {
		t.Fatalf("SSH Connect failed: %v", err)
	}

	c, err := tun.DialContext(ctx, "tcp", echoLn.Addr().String())
	if err != nil {
		t.Fatalf("SSH DialContext failed: %v", err)
	}
	defer c.Close()

	msg := "hello-over-v2connect-ssh"
	if _, err := io.WriteString(c, msg); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, len(msg))
	if _, err := io.ReadFull(c, buf); err != nil {
		t.Fatal(err)
	}
	if string(buf) != msg {
		t.Fatalf("expected %q, got %q", msg, string(buf))
	}
}
