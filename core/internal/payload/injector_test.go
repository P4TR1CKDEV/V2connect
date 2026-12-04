package payload

import (
	"bufio"
	"context"
	"io"
	"net"
	"strings"
	"testing"
	"time"

	"github.com/imran/v2connect/core/internal/config"
)

func TestRenderMacrosAndSplit(t *testing.T) {
	tmpl := "GET http://bug.example.com/ [protocol][crlf]Host: [sni][crlf][split]CONNECT [host_port] [protocol][crlf][crlf]"
	segs := Render(tmpl, Vars{
		TargetHost: "1.2.3.4",
		TargetPort: 443,
		SNI:        "bug.example.com",
	})

	if len(segs) != 2 {
		t.Fatalf("expected 2 segments from [split], got %d", len(segs))
	}
	if !strings.Contains(string(segs[0].Data), "Host: bug.example.com\r\n") {
		t.Fatalf("unexpected segment 0: %q", string(segs[0].Data))
	}
	if string(segs[1].Data) != "CONNECT 1.2.3.4:443 HTTP/1.1\r\n\r\n" {
		t.Fatalf("unexpected segment 1: %q", string(segs[1].Data))
	}
	if segs[0].Delay != 50*time.Millisecond {
		t.Fatalf("expected 50ms split delay, got %v", segs[0].Delay)
	}
}

func TestInjectAndResponseReplacer(t *testing.T) {
	clientConn, serverConn := net.Pipe()
	defer clientConn.Close()
	defer serverConn.Close()

	// Simulated upstream proxy that returns 101 Switching Protocols + trailing tunnel data.
	go func() {
		br := bufio.NewReader(serverConn)
		line, _ := br.ReadString('\n')
		if !strings.HasPrefix(line, "CONNECT target.test:443") {
			t.Errorf("unexpected first line: %q", line)
		}
		for {
			l, err := br.ReadString('\n')
			if err != nil || strings.TrimRight(l, "\r\n") == "" {
				break
			}
		}
		_, _ = io.WriteString(serverConn, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n\r\nSSH-2.0-OpenSSH_9.6\r\n")
	}()

	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()

	rules := []config.ResponseRule{
		{Match: "101 Switching Protocols", Replacement: "200 Connection established"},
	}

	wrapped, res, err := Inject(ctx, clientConn, "CONNECT [host_port] [protocol][crlf]Host: [host][crlf][crlf]", Vars{
		TargetHost: "target.test",
		TargetPort: 443,
	}, rules)
	if err != nil {
		t.Fatalf("Inject failed: %v", err)
	}

	if res.RawStatusLine != "HTTP/1.1 101 Switching Protocols" {
		t.Fatalf("unexpected raw status: %q", res.RawStatusLine)
	}
	if res.RewrittenStatus != "HTTP/1.1 200 Connection established" || res.StatusCode != 200 {
		t.Fatalf("response replacer failed: %+v", res)
	}

	// Ensure buffered bytes after HTTP header block are preserved cleanly.
	buf := make([]byte, 32)
	n, err := wrapped.Read(buf)
	if err != nil {
		t.Fatalf("read trailing banner failed: %v", err)
	}
	if !strings.HasPrefix(string(buf[:n]), "SSH-2.0-OpenSSH") {
		t.Fatalf("expected SSH banner after HTTP header, got %q", string(buf[:n]))
	}
}
