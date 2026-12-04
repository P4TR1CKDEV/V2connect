package udpcustom

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/sagernet/quic-go"

	"github.com/imran/v2connect/core/internal/config"
)

// Client implements the HTTP Custom / DarkTunnel UDP Custom (Hysteria v1 / ePro UDP)
// transport protocol with port-range hopping and optional XOR obfs over QUIC.
type Client struct {
	mu       sync.Mutex
	profile  config.Profile
	minPort  int
	maxPort  int
	obfsKey  []byte
	conn     *quic.Conn
	udpConn  *net.UDPConn
}

func NewClient(profile config.Profile) (*Client, error) {
	if profile.Address == "" {
		return nil, errors.New("UDP Custom server address is required")
	}
	minP, maxP := profile.Port, profile.Port
	if profile.UDPCustom != nil && strings.TrimSpace(profile.UDPCustom.PortRange) != "" {
		lo, hi, err := ParsePortRange(profile.UDPCustom.PortRange)
		if err != nil {
			return nil, err
		}
		minP, maxP = lo, hi
	}
	if minP <= 0 {
		minP, maxP = 1, 65535
	}

	var obfsKey []byte
	if profile.UDPCustom != nil && profile.UDPCustom.Obfs != "" {
		sum := sha256.Sum256([]byte(profile.UDPCustom.Obfs))
		obfsKey = sum[:]
	}

	return &Client{
		profile: profile,
		minPort: minP,
		maxPort: maxP,
		obfsKey: obfsKey,
	}, nil
}

// ParsePortRange parses "1-65535" or single port "36712".
func ParsePortRange(spec string) (int, int, error) {
	spec = strings.TrimSpace(spec)
	if strings.Contains(spec, "-") {
		parts := strings.SplitN(spec, "-", 2)
		lo, err1 := strconv.Atoi(strings.TrimSpace(parts[0]))
		hi, err2 := strconv.Atoi(strings.TrimSpace(parts[1]))
		if err1 != nil || err2 != nil || lo < 1 || hi > 65535 || lo > hi {
			return 0, 0, fmt.Errorf("invalid UDP Custom port range: %q", spec)
		}
		return lo, hi, nil
	}
	p, err := strconv.Atoi(spec)
	if err != nil || p < 1 || p > 65535 {
		return 0, 0, fmt.Errorf("invalid UDP Custom port: %q", spec)
	}
	return p, p, nil
}

// PickPort selects a port inside [minPort, maxPort] for port-hopping UDP Custom servers.
func (c *Client) PickPort() int {
	if c.minPort >= c.maxPort {
		return c.minPort
	}
	span := big.NewInt(int64(c.maxPort - c.minPort + 1))
	n, err := rand.Int(rand.Reader, span)
	if err != nil {
		return c.minPort
	}
	return c.minPort + int(n.Int64())
}

// Connect establishes the QUIC/UDP Custom session and authenticates with username:password.
func (c *Client) Connect(ctx context.Context) error {
	c.mu.Lock()
	defer c.mu.Unlock()

	port := c.PickPort()
	raddr, err := net.ResolveUDPAddr("udp4", net.JoinHostPort(c.profile.Address, strconv.Itoa(port)))
	if err != nil {
		return fmt.Errorf("resolve UDP Custom server: %w", err)
	}

	lconn, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4zero, Port: 0})
	if err != nil {
		return fmt.Errorf("listen local UDP: %w", err)
	}

	var pconn net.PacketConn = lconn
	if len(c.obfsKey) > 0 {
		pconn = &obfsPacketConn{PacketConn: lconn, key: c.obfsKey}
	}

	sni := c.profile.TLS.ServerName
	if sni == "" {
		sni = c.profile.Address
	}

	tlsConf := &tls.Config{
		ServerName:         sni,
		InsecureSkipVerify: true,
		NextProtos:         []string{"hysteria"},
	}
	quicConf := &quic.Config{
		MaxIdleTimeout:        30 * time.Second,
		KeepAlivePeriod:       10 * time.Second,
		HandshakeIdleTimeout:  8 * time.Second,
	}

	qconn, err := quic.Dial(ctx, pconn, raddr, tlsConf, quicConf)
	if err != nil {
		_ = lconn.Close()
		return fmt.Errorf("UDP Custom QUIC dial %s: %w", raddr, err)
	}

	// Send Hysteria v1 / UDP Custom ClientHello auth frame on control stream.
	if err := c.authenticate(ctx, qconn); err != nil {
		_ = qconn.CloseWithError(0, "auth failed")
		_ = lconn.Close()
		return err
	}

	c.udpConn = lconn
	c.conn = qconn
	return nil
}

func (c *Client) authenticate(ctx context.Context, qconn *quic.Conn) error {
	stream, err := qconn.OpenStreamSync(ctx)
	if err != nil {
		return fmt.Errorf("open UDP Custom auth stream: %w", err)
	}

	authStr := c.profile.Password
	if c.profile.Username != "" {
		authStr = c.profile.Username + ":" + c.profile.Password
	}
	upBps := uint64(50 * 1024 * 1024 / 8)
	downBps := uint64(100 * 1024 * 1024 / 8)
	if c.profile.UDPCustom != nil {
		if c.profile.UDPCustom.UpMbps > 0 {
			upBps = uint64(c.profile.UDPCustom.UpMbps) * 1024 * 1024 / 8
		}
		if c.profile.UDPCustom.DownMbps > 0 {
			downBps = uint64(c.profile.UDPCustom.DownMbps) * 1024 * 1024 / 8
		}
	}

	// Compact binary hello: [version:1][up_bps:8][down_bps:8][auth_len:2][auth]
	buf := make([]byte, 1+8+8+2+len(authStr))
	buf[0] = 0x03
	binary.BigEndian.PutUint64(buf[1:9], upBps)
	binary.BigEndian.PutUint64(buf[9:17], downBps)
	binary.BigEndian.PutUint16(buf[17:19], uint16(len(authStr)))
	copy(buf[19:], authStr)

	if _, err := stream.Write(buf); err != nil {
		return fmt.Errorf("write UDP Custom auth: %w", err)
	}
	_ = stream.SetReadDeadline(time.Now().Add(5 * time.Second))
	var okBuf [1]byte
	if _, err := io.ReadFull(stream, okBuf[:]); err != nil {
		return fmt.Errorf("read UDP Custom auth reply: %w", err)
	}
	if okBuf[0] == 0 {
		return errors.New("UDP Custom authentication rejected by server")
	}
	return nil
}

// DialContext opens a relayed TCP stream through the UDP Custom QUIC session.
func (c *Client) DialContext(ctx context.Context, _, addr string) (net.Conn, error) {
	c.mu.Lock()
	qconn := c.conn
	c.mu.Unlock()

	if qconn == nil {
		if err := c.Connect(ctx); err != nil {
			return nil, err
		}
		c.mu.Lock()
		qconn = c.conn
		c.mu.Unlock()
	}

	stream, err := qconn.OpenStreamSync(ctx)
	if err != nil {
		return nil, err
	}

	host, portStr, err := net.SplitHostPort(addr)
	if err != nil {
		_ = stream.Close()
		return nil, err
	}
	port, _ := strconv.Atoi(portStr)

	req := make([]byte, 1+2+len(host)+2)
	req[0] = 0x00 // TCP request
	binary.BigEndian.PutUint16(req[1:3], uint16(len(host)))
	copy(req[3:3+len(host)], host)
	binary.BigEndian.PutUint16(req[3+len(host):], uint16(port))
	if _, err := stream.Write(req); err != nil {
		_ = stream.Close()
		return nil, err
	}
	return &quicStreamNetConn{Stream: stream, local: qconn.LocalAddr(), remote: qconn.RemoteAddr()}, nil
}

func (c *Client) Close() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.conn != nil {
		_ = c.conn.CloseWithError(0, "disconnect")
		c.conn = nil
	}
	if c.udpConn != nil {
		_ = c.udpConn.Close()
		c.udpConn = nil
	}
	return nil
}

type quicStreamNetConn struct {
	*quic.Stream
	local  net.Addr
	remote net.Addr
}

func (q *quicStreamNetConn) LocalAddr() net.Addr  { return q.local }
func (q *quicStreamNetConn) RemoteAddr() net.Addr { return q.remote }

type obfsPacketConn struct {
	net.PacketConn
	key []byte
}

func (o *obfsPacketConn) xor(dst, src []byte) {
	klen := len(o.key)
	for i := range src {
		dst[i] = src[i] ^ o.key[i%klen]
	}
}

func (o *obfsPacketConn) ReadFrom(p []byte) (int, net.Addr, error) {
	n, addr, err := o.PacketConn.ReadFrom(p)
	if n > 0 {
		o.xor(p[:n], p[:n])
	}
	return n, addr, err
}

func (o *obfsPacketConn) WriteTo(p []byte, addr net.Addr) (int, error) {
	enc := make([]byte, len(p))
	o.xor(enc, p)
	return o.PacketConn.WriteTo(enc, addr)
}
