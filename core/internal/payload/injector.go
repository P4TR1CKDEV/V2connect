package payload

import (
	"bufio"
	"bytes"
	"context"
	"fmt"
	"io"
	"net"
	"strconv"
	"strings"
	"time"

	"github.com/imran/v2connect/core/internal/config"
)

const defaultUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"

// Vars supplies dynamic substitutions for NetMod / HTTP Custom payload placeholders.
type Vars struct {
	TargetHost string
	TargetPort int
	SNI        string
	UserAgent  string
	Protocol   string // default "HTTP/1.1"
	Method     string // default "CONNECT"
}

// Segment represents one write step in a split HTTP payload.
type Segment struct {
	Data  []byte
	Delay time.Duration
}

// Render expands NetMod / HTTP Custom payload macros into ordered write segments.
// Supported macros:
//   [crlf], [cr], [lf], [lfcr], [host], [port], [host_port], [sni], [protocol], [ua],
//   [raw], [real_raw], [split], [instant_split], [delay_split]
func Render(template string, v Vars) []Segment {
	if v.Protocol == "" {
		v.Protocol = "HTTP/1.1"
	}
	if v.UserAgent == "" {
		v.UserAgent = defaultUserAgent
	}
	if v.Method == "" {
		v.Method = "CONNECT"
	}

	hostPort := net.JoinHostPort(v.TargetHost, strconv.Itoa(v.TargetPort))
	rawLine := fmt.Sprintf("%s %s %s\r\n", v.Method, hostPort, v.Protocol)

	replacer := strings.NewReplacer(
		"[crlf]", "\r\n",
		"[cr]", "\r",
		"[lf]", "\n",
		"[lfcr]", "\n\r",
		"[host_port]", hostPort,
		"[host]", v.TargetHost,
		"[port]", strconv.Itoa(v.TargetPort),
		"[sni]", v.SNI,
		"[protocol]", v.Protocol,
		"[ua]", v.UserAgent,
		"[raw]", rawLine,
		"[real_raw]", rawLine,
		"[netData]", rawLine,
	)

	expanded := replacer.Replace(template)

	// Split payload on [delay_split], [split], or [instant_split]
	var segments []Segment
	remaining := expanded

	for len(remaining) > 0 {
		idxDelay := strings.Index(remaining, "[delay_split]")
		idxSplit := strings.Index(remaining, "[split]")
		idxInstant := strings.Index(remaining, "[instant_split]")

		nextIdx := -1
		tokenLen := 0
		var nextDelay time.Duration

		check := func(idx, tlen int, d time.Duration) {
			if idx >= 0 && (nextIdx == -1 || idx < nextIdx) {
				nextIdx = idx
				tokenLen = tlen
				nextDelay = d
			}
		}

		check(idxDelay, len("[delay_split]"), 250*time.Millisecond)
		check(idxSplit, len("[split]"), 50*time.Millisecond)
		check(idxInstant, len("[instant_split]"), 0)

		if nextIdx == -1 {
			segments = append(segments, Segment{Data: []byte(remaining)})
			break
		}

		if nextIdx > 0 {
			segments = append(segments, Segment{
				Data:  []byte(remaining[:nextIdx]),
				Delay: nextDelay,
			})
		}
		remaining = remaining[nextIdx+tokenLen:]
	}

	return segments
}

// HandshakeResult contains the parsed HTTP response after payload injection.
type HandshakeResult struct {
	RawStatusLine      string
	RewrittenStatus    string
	StatusCode         int
	Headers            map[string]string
}

// BufferedConn wraps a net.Conn so any bytes already read into a bufio.Reader
// during HTTP header parsing are returned before reading directly from the socket.
type BufferedConn struct {
	net.Conn
	reader *bufio.Reader
}

func (b *BufferedConn) Read(p []byte) (int, error) {
	return b.reader.Read(p)
}

// Inject writes the rendered HTTP payload segments to conn, reads the proxy's HTTP
// response header block, applies optional NetMod-style ResponseReplacer rules, and
// returns a BufferedConn ready for SSH / TLS / WebSocket upgrade.
func Inject(
	ctx context.Context,
	conn net.Conn,
	template string,
	v Vars,
	rules []config.ResponseRule,
) (net.Conn, *HandshakeResult, error) {
	segments := Render(template, v)
	if len(segments) == 0 {
		return conn, &HandshakeResult{}, nil
	}

	// Ensure write respects context deadline.
	if deadline, ok := ctx.Deadline(); ok {
		_ = conn.SetDeadline(deadline)
		defer conn.SetDeadline(time.Time{})
	}

	for i, seg := range segments {
		if len(seg.Data) > 0 {
			if _, err := conn.Write(seg.Data); err != nil {
				return nil, nil, fmt.Errorf("payload write segment %d failed: %w", i, err)
			}
		}
		if seg.Delay > 0 && i < len(segments)-1 {
			select {
			case <-ctx.Done():
				return nil, nil, ctx.Err()
			case <-time.After(seg.Delay):
			}
		}
	}

	br := bufio.NewReaderSize(conn, 8192)
	statusLine, err := br.ReadString('\n')
	if err != nil {
		return nil, nil, fmt.Errorf("read payload response status failed: %w", err)
	}
	statusLineTrimmed := strings.TrimRight(statusLine, "\r\n")
	rewritten := ApplyResponseReplacer(statusLineTrimmed, rules)

	headers := make(map[string]string)
	for {
		line, err := br.ReadString('\n')
		if err != nil {
			if err == io.EOF {
				break
			}
			return nil, nil, fmt.Errorf("read payload response header failed: %w", err)
		}
		trimmed := strings.TrimRight(line, "\r\n")
		if trimmed == "" {
			break // End of HTTP header block
		}
		if k, val, ok := strings.Cut(trimmed, ":"); ok {
			headers[strings.TrimSpace(k)] = strings.TrimSpace(val)
		}
	}

	code := parseHTTPStatusCode(rewritten)
	res := &HandshakeResult{
		RawStatusLine:   statusLineTrimmed,
		RewrittenStatus: rewritten,
		StatusCode:      code,
		Headers:         headers,
	}

	return &BufferedConn{Conn: conn, reader: br}, res, nil
}

// ApplyResponseReplacer rewrites an incoming HTTP response line using NetMod rules.
func ApplyResponseReplacer(statusLine string, rules []config.ResponseRule) string {
	out := statusLine
	for _, r := range rules {
		if r.Match == "" {
			continue
		}
		if strings.Contains(out, r.Match) {
			out = strings.ReplaceAll(out, r.Match, r.Replacement)
		}
	}
	return out
}

func parseHTTPStatusCode(statusLine string) int {
	fields := strings.Fields(statusLine)
	if len(fields) < 2 {
		return 0
	}
	code, err := strconv.Atoi(fields[1])
	if err != nil {
		return 0
	}
	return code
}

// BuildQuickPayload generates standard NetMod-style payload strings for the UI Payload Generator.
func BuildQuickPayload(method, host string, split, frontInject, keepAlive, dualConnect bool) string {
	if method == "" {
		method = "GET"
	}
	var b bytes.Buffer
	if frontInject {
		b.WriteString(fmt.Sprintf("%s http://%s/ [protocol][crlf]Host: %s[crlf]", method, host, host))
		if keepAlive {
			b.WriteString("Connection: Keep-Alive[crlf]")
		}
		b.WriteString("[crlf]")
		if split {
			b.WriteString("[split]")
		}
		b.WriteString("CONNECT [host_port] [protocol][crlf][crlf]")
	} else {
		b.WriteString("CONNECT [host_port] [protocol][crlf]")
		if split {
			b.WriteString("[split]")
		}
		b.WriteString(fmt.Sprintf("%s http://%s/ [protocol][crlf]Host: %s[crlf]", method, host, host))
		if keepAlive {
			b.WriteString("Connection: Keep-Alive[crlf]")
		}
		if dualConnect {
			b.WriteString("CONNECT [host_port] [protocol][crlf]")
		}
		b.WriteString("[crlf]")
	}
	return b.String()
}
