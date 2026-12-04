package engine

import (
	"bufio"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// DialFunc dials an outbound TCP/UDP stream to target address ("host:port").
type DialFunc func(ctx context.Context, network, addr string) (net.Conn, error)

// TrafficCounter tracks live bytes and active connections using lock-free atomics.
type TrafficCounter struct {
	UploadBytes   atomic.Uint64
	DownloadBytes atomic.Uint64
	ActiveConns   atomic.Int64
}

type countingConn struct {
	net.Conn
	counter *TrafficCounter
}

func (c *countingConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	if n > 0 {
		c.counter.DownloadBytes.Add(uint64(n))
	}
	return n, err
}

func (c *countingConn) Write(p []byte) (int, error) {
	n, err := c.Conn.Write(p)
	if n > 0 {
		c.counter.UploadBytes.Add(uint64(n))
	}
	return n, err
}

// LocalProxy runs fast in-memory HTTP and SOCKS5 listeners feeding a shared DialFunc.
type LocalProxy struct {
	dial       DialFunc
	counter    *TrafficCounter
	logger     *RingLogger
	httpLn     net.Listener
	socksLn    net.Listener
	cancel     context.CancelFunc
	wg         sync.WaitGroup
}

func StartLocalProxy(
	parentCtx context.Context,
	httpAddr, socksAddr string,
	dial DialFunc,
	counter *TrafficCounter,
	logger *RingLogger,
) (*LocalProxy, error) {
	httpLn, err := net.Listen("tcp", httpAddr)
	if err != nil {
		return nil, fmt.Errorf("bind local HTTP proxy %s: %w", httpAddr, err)
	}
	socksLn, err := net.Listen("tcp", socksAddr)
	if err != nil {
		_ = httpLn.Close()
		return nil, fmt.Errorf("bind local SOCKS5 proxy %s: %w", socksAddr, err)
	}

	ctx, cancel := context.WithCancel(parentCtx)
	lp := &LocalProxy{
		dial:    dial,
		counter: counter,
		logger:  logger,
		httpLn:  httpLn,
		socksLn: socksLn,
		cancel:  cancel,
	}

	lp.wg.Add(2)
	go lp.serveHTTP(ctx)
	go lp.serveSOCKS5(ctx)

	return lp, nil
}

func (lp *LocalProxy) HTTPAddr() string  { return lp.httpLn.Addr().String() }
func (lp *LocalProxy) SOCKSAddr() string { return lp.socksLn.Addr().String() }

func (lp *LocalProxy) Close() {
	lp.cancel()
	_ = lp.httpLn.Close()
	_ = lp.socksLn.Close()
	lp.wg.Wait()
}

func (lp *LocalProxy) serveHTTP(ctx context.Context) {
	defer lp.wg.Done()
	for {
		conn, err := lp.httpLn.Accept()
		if err != nil {
			if ctx.Err() != nil || errors.Is(err, net.ErrClosed) {
				return
			}
			continue
		}
		go lp.handleHTTPConn(ctx, conn)
	}
}

func (lp *LocalProxy) handleHTTPConn(ctx context.Context, client net.Conn) {
	defer client.Close()
	lp.counter.ActiveConns.Add(1)
	defer lp.counter.ActiveConns.Add(-1)

	br := bufio.NewReaderSize(client, 16*1024)
	req, err := http.ReadRequest(br)
	if err != nil {
		return
	}

	if strings.EqualFold(req.Method, http.MethodConnect) {
		target := req.Host
		if !strings.Contains(target, ":") {
			target = net.JoinHostPort(target, "443")
		}
		dialCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
		upstream, err := lp.dial(dialCtx, "tcp", target)
		cancel()
		if err != nil {
			_, _ = io.WriteString(client, "HTTP/1.1 502 Bad Gateway\r\n\r\n")
			return
		}
		defer upstream.Close()

		_, _ = io.WriteString(client, "HTTP/1.1 200 Connection Established\r\n\r\n")
		relayBidirectional(client, br, &countingConn{Conn: upstream, counter: lp.counter})
		return
	}

	// Plain HTTP proxy request
	target := req.Host
	if target == "" {
		target = req.URL.Host
	}
	if !strings.Contains(target, ":") {
		target = net.JoinHostPort(target, "80")
	}
	dialCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	upstream, err := lp.dial(dialCtx, "tcp", target)
	cancel()
	if err != nil {
		_, _ = io.WriteString(client, "HTTP/1.1 502 Bad Gateway\r\n\r\n")
		return
	}
	defer upstream.Close()

	counted := &countingConn{Conn: upstream, counter: lp.counter}
	req.RequestURI = ""
	req.Header.Del("Proxy-Connection")
	if err := req.Write(counted); err != nil {
		return
	}
	_, _ = io.Copy(client, counted)
}

func (lp *LocalProxy) serveSOCKS5(ctx context.Context) {
	defer lp.wg.Done()
	for {
		conn, err := lp.socksLn.Accept()
		if err != nil {
			if ctx.Err() != nil || errors.Is(err, net.ErrClosed) {
				return
			}
			continue
		}
		go lp.handleSOCKS5Conn(ctx, conn)
	}
}

func (lp *LocalProxy) handleSOCKS5Conn(ctx context.Context, client net.Conn) {
	defer client.Close()
	lp.counter.ActiveConns.Add(1)
	defer lp.counter.ActiveConns.Add(-1)

	br := bufio.NewReaderSize(client, 16*1024)

	// 1. Greeting: VER(1) NMETHODS(1) METHODS(N)
	ver, err := br.ReadByte()
	if err != nil || ver != 0x05 {
		return
	}
	nMethods, err := br.ReadByte()
	if err != nil {
		return
	}
	if _, err := io.CopyN(io.Discard, br, int64(nMethods)); err != nil {
		return
	}
	// Accept NO AUTH (0x00)
	if _, err := client.Write([]byte{0x05, 0x00}); err != nil {
		return
	}

	// 2. Request: VER(1) CMD(1) RSV(1) ATYP(1) DST.ADDR DST.PORT(2)
	hdr := make([]byte, 4)
	if _, err := io.ReadFull(br, hdr); err != nil {
		return
	}
	if hdr[0] != 0x05 || hdr[1] != 0x01 { // Only CONNECT (0x01)
		_, _ = client.Write([]byte{0x05, 0x07, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
		return
	}

	var host string
	switch hdr[3] {
	case 0x01: // IPv4
		ip := make([]byte, 4)
		if _, err := io.ReadFull(br, ip); err != nil {
			return
		}
		host = net.IP(ip).String()
	case 0x03: // Domain
		dLen, err := br.ReadByte()
		if err != nil {
			return
		}
		domain := make([]byte, dLen)
		if _, err := io.ReadFull(br, domain); err != nil {
			return
		}
		host = string(domain)
	case 0x04: // IPv6
		ip := make([]byte, 16)
		if _, err := io.ReadFull(br, ip); err != nil {
			return
		}
		host = net.IP(ip).String()
	default:
		_, _ = client.Write([]byte{0x05, 0x08, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
		return
	}

	var portBuf [2]byte
	if _, err := io.ReadFull(br, portBuf[:]); err != nil {
		return
	}
	port := binary.BigEndian.Uint16(portBuf[:])
	target := net.JoinHostPort(host, strconv.Itoa(int(port)))

	dialCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	upstream, err := lp.dial(dialCtx, "tcp", target)
	cancel()
	if err != nil {
		_, _ = client.Write([]byte{0x05, 0x05, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
		return
	}
	defer upstream.Close()

	// Success reply
	if _, err := client.Write([]byte{0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0}); err != nil {
		return
	}
	relayBidirectional(client, br, &countingConn{Conn: upstream, counter: lp.counter})
}

func relayBidirectional(client net.Conn, clientReader *bufio.Reader, upstream net.Conn) {
	var wg sync.WaitGroup
	wg.Add(2)

	go func() {
		defer wg.Done()
		_, _ = io.Copy(upstream, clientReader)
		if tc, ok := upstream.(*countingConn); ok {
			if tcp, ok := tc.Conn.(*net.TCPConn); ok {
				_ = tcp.CloseWrite()
			}
		}
	}()

	go func() {
		defer wg.Done()
		_, _ = io.Copy(client, upstream)
		if tcp, ok := client.(*net.TCPConn); ok {
			_ = tcp.CloseWrite()
		}
	}()

	wg.Wait()
}
