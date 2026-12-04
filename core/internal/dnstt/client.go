package dnstt

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base32"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/flynn/noise"
	"github.com/miekg/dns"
	kcp "github.com/xtaci/kcp-go/v5"
	"github.com/xtaci/smux"

	"github.com/imran/v2connect/core/internal/config"
)

const (
	// NoisePrologue is the exact upstream bamsoftware dnstt 2020-04-13 prologue.
	NoisePrologue = "dnstt 2020-04-13"

	numPaddingData = 3
	numPaddingPoll = 8
)

var (
	// Standard DNSTT base32 alphabet (RFC 4648 lowercase without padding).
	b32 = base32.StdEncoding.WithPadding(base32.NoPadding)

	// NoiseCipherSuite matches bamsoftware.com/software/dnstt (Noise_NK_25519_ChaChaPoly_BLAKE2s).
	NoiseCipherSuite = noise.NewCipherSuite(noise.DH25519, noise.CipherChaChaPoly, noise.HashBLAKE2s)
)

// LoggerCallback forwards SlowDNS diagnostics into v2core's ring logger.
type LoggerCallback func(level, tag, format string, args ...any)

// PacketCodec encodes/decodes DNSTT (2020-04-13) tunnel payloads into DNS TXT queries and responses.
type PacketCodec struct {
	Domain   string // e.g. "ns-gea.acon-script.store."
	ClientID [8]byte
}

func NewPacketCodec(nameserver string) (*PacketCodec, error) {
	ns := strings.TrimSpace(nameserver)
	if ns == "" {
		return nil, errors.New("DNSTT nameserver domain is required")
	}
	if !strings.HasSuffix(ns, ".") {
		ns += "."
	}
	var cid [8]byte
	if _, err := rand.Read(cid[:]); err != nil {
		return nil, err
	}
	return &PacketCodec{
		Domain:   ns,
		ClientID: cid,
	}, nil
}

// MaxPayloadMTU calculates the maximum safe KCP MTU that fits inside a 253-byte DNS QNAME
// under this codec's nameserver domain (exact upstream dnstt budget math).
func (c *PacketCodec) MaxPayloadMTU() int {
	availChars := 250 - len(c.Domain)
	if availChars < 60 {
		return 60
	}
	numLabels := (availChars + 63) / 64
	b32Chars := availChars - numLabels
	rawBytes := (b32Chars * 5) / 8
	// Subtract ClientID(8) + PaddingHeader(1) + PaddingData(3) + PacketLen(1)
	mtu := rawBytes - 8 - 1 - numPaddingData - 1
	if mtu > 220 {
		mtu = 220
	}
	if mtu < 60 {
		mtu = 60
	}
	return mtu
}

// EncodeQuery packs ClientID + 0xe0-tagged random padding + length-prefixed payload
// into base32 DNS TXT subdomain labels (exact upstream dnstt 2020-04-13 wire format).
func (c *PacketCodec) EncodeQuery(payload []byte) (*dns.Msg, error) {
	if len(payload) >= 0xe0 {
		return nil, fmt.Errorf("DNSTT payload %d exceeds max single-packet size 223", len(payload))
	}

	var raw bytes.Buffer
	raw.Write(c.ClientID[:])

	padLen := numPaddingPoll
	if len(payload) > 0 {
		padLen = numPaddingData
	}
	pad := make([]byte, padLen)
	_, _ = rand.Read(pad)
	raw.WriteByte(byte(0xe0 + padLen))
	raw.Write(pad)

	if len(payload) > 0 {
		raw.WriteByte(byte(len(payload)))
		raw.Write(payload)
	}

	encoded := strings.ToLower(b32.EncodeToString(raw.Bytes()))
	var labels []string
	for len(encoded) > 0 {
		chunk := 63
		if len(encoded) < chunk {
			chunk = len(encoded)
		}
		labels = append(labels, encoded[:chunk])
		encoded = encoded[chunk:]
	}
	qname := strings.Join(labels, ".") + "." + c.Domain

	msg := new(dns.Msg)
	msg.SetQuestion(qname, dns.TypeTXT)
	msg.RecursionDesired = true
	msg.SetEdns0(1232, false)
	return msg, nil
}

// unescapeDNSTXT converts miekg/dns RFC 1035 presentation-escaped TXT strings
// (\DDD octal/decimal byte escapes and \\, \") back to exact raw binary bytes.
func unescapeDNSTXT(s string) []byte {
	out := make([]byte, 0, len(s))
	for i := 0; i < len(s); i++ {
		if s[i] == '\\' && i+1 < len(s) {
			if i+3 < len(s) && isDigit(s[i+1]) && isDigit(s[i+2]) && isDigit(s[i+3]) {
				val := int(s[i+1]-'0')*100 + int(s[i+2]-'0')*10 + int(s[i+3]-'0')
				out = append(out, byte(val))
				i += 3
				continue
			}
			i++
			out = append(out, s[i])
			continue
		}
		out = append(out, s[i])
	}
	return out
}

func isDigit(b byte) bool { return b >= '0' && b <= '9' }

// DecodeResponsePackets extracts all uint16-BE length-prefixed KCP packets from DNS TXT answers.
func (c *PacketCodec) DecodeResponsePackets(resp *dns.Msg) ([][]byte, error) {
	if resp == nil {
		return nil, errors.New("nil DNS response")
	}
	var joined bytes.Buffer
	for _, ans := range resp.Answer {
		txt, ok := ans.(*dns.TXT)
		if !ok {
			continue
		}
		for _, s := range txt.Txt {
			joined.Write(unescapeDNSTXT(s))
		}
	}
	raw := joined.Bytes()
	if len(raw) == 0 {
		return nil, nil
	}

	var packets [][]byte
	r := bytes.NewReader(raw)
	for r.Len() >= 2 {
		var pLen uint16
		if err := binary.Read(r, binary.BigEndian, &pLen); err != nil {
			break
		}
		if int(pLen) > r.Len() {
			break
		}
		pkt := make([]byte, pLen)
		if _, err := io.ReadFull(r, pkt); err != nil {
			break
		}
		if len(pkt) > 0 {
			packets = append(packets, pkt)
		}
	}
	return packets, nil
}

// ResolverTransport sends DNS wire messages over UDP, DoH, or DoT.
type ResolverTransport struct {
	Resolver     string
	ResolverType string // "udp", "doh", "dot"
	httpClient   *http.Client
	dnsClient    *dns.Client
}

func NewResolverTransport(resolver, resolverType string) *ResolverTransport {
	if resolver == "" {
		resolver = "8.8.8.8:53"
	}
	rt := strings.ToLower(strings.TrimSpace(resolverType))
	if rt == "" {
		if strings.HasPrefix(resolver, "https://") {
			rt = "doh"
		} else {
			rt = "udp"
		}
	}
	if rt == "udp" && !strings.Contains(resolver, ":") {
		resolver += ":53"
	}
	if rt == "dot" && !strings.Contains(resolver, ":") {
		resolver += ":853"
	}
	netType := "udp"
	if rt == "dot" {
		netType = "tcp-tls"
	}
	return &ResolverTransport{
		Resolver:     resolver,
		ResolverType: rt,
		httpClient:   &http.Client{Timeout: 8 * time.Second},
		dnsClient:    &dns.Client{Net: netType, Timeout: 5 * time.Second, UDPSize: 1232},
	}
}

func (r *ResolverTransport) Exchange(ctx context.Context, msg *dns.Msg) (*dns.Msg, error) {
	if r.ResolverType == "doh" {
		wire, err := msg.Pack()
		if err != nil {
			return nil, err
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodPost, r.Resolver, bytes.NewReader(wire))
		if err != nil {
			return nil, err
		}
		req.Header.Set("Content-Type", "application/dns-message")
		req.Header.Set("Accept", "application/dns-message")

		resp, err := r.httpClient.Do(req)
		if err != nil {
			return nil, err
		}
		defer resp.Body.Close()
		body, err := io.ReadAll(resp.Body)
		if err != nil {
			return nil, err
		}
		out := new(dns.Msg)
		if err := out.Unpack(body); err != nil {
			return nil, err
		}
		return out, nil
	}

	reply, _, err := r.dnsClient.ExchangeContext(ctx, msg, r.Resolver)
	return reply, err
}

// ParsePublicKey decodes a 32-byte hex-encoded DNSTT Noise server public key.
func ParsePublicKey(hexKey string) ([]byte, error) {
	b, err := hex.DecodeString(strings.TrimSpace(hexKey))
	if err != nil {
		return nil, fmt.Errorf("invalid DNSTT public key hex: %w", err)
	}
	if len(b) != 32 {
		return nil, fmt.Errorf("DNSTT public key must be 32 bytes (64 hex chars), got %d bytes", len(b))
	}
	return b, nil
}

// NewNoiseClientHandshake initializes a Noise_NK_25519_ChaChaPoly_BLAKE2s initiator state
// with the exact upstream "dnstt 2020-04-13" prologue.
func NewNoiseClientHandshake(serverPubKey []byte) (*noise.HandshakeState, error) {
	return noise.NewHandshakeState(noise.Config{
		CipherSuite: NoiseCipherSuite,
		Pattern:     noise.HandshakeNK,
		Initiator:   true,
		Prologue:    []byte(NoisePrologue),
		PeerStatic:  serverPubKey,
	})
}

// Client manages an in-process DNSTT (SlowDNS) multiplexed tunnel session.
type Client struct {
	mu        sync.Mutex
	cfg       config.DNSTTConfig
	codec     *PacketCodec
	transport *ResolverTransport
	logf      LoggerCallback
	session   *smux.Session
	kcpConn   *kcp.UDPSession
	pconn     *dnsPacketConn
	cancel    context.CancelFunc
}

func NewClient(cfg config.DNSTTConfig, logf ...LoggerCallback) (*Client, error) {
	if _, err := ParsePublicKey(cfg.PublicKey); err != nil {
		return nil, err
	}
	codec, err := NewPacketCodec(cfg.Nameserver)
	if err != nil {
		return nil, err
	}
	cb := LoggerCallback(func(string, string, string, ...any) {})
	if len(logf) > 0 && logf[0] != nil {
		cb = logf[0]
	}
	return &Client{
		cfg:       cfg,
		codec:     codec,
		transport: NewResolverTransport(cfg.Resolver, cfg.ResolverType),
		logf:      cb,
	}, nil
}

// Connect establishes the DNS -> KCP -> Noise_NK -> SMUX tunnel stream in memory.
func (c *Client) Connect(ctx context.Context) error {
	pubKey, err := ParsePublicKey(c.cfg.PublicKey)
	if err != nil {
		return err
	}

	runCtx, cancel := context.WithCancel(context.Background())
	pconn := newDNSPacketConn(runCtx, c.codec, c.transport, c.logf)

	var convBuf [4]byte
	_, _ = rand.Read(convBuf[:])
	conv := binary.BigEndian.Uint32(convBuf[:])

	kcpConn, err := kcp.NewConn3(conv, dummyAddr(c.cfg.Nameserver), nil, 0, 0, pconn)
	if err != nil {
		cancel()
		_ = pconn.Close()
		return fmt.Errorf("init DNSTT KCP transport: %w", err)
	}
	kcpConn.SetStreamMode(true)
	kcpConn.SetNoDelay(0, 40, 0, 0)
	kcpConn.SetWindowSize(64, 64)

	maxMTU := c.codec.MaxPayloadMTU()
	mtu := c.cfg.MTU
	if mtu <= 0 || mtu > maxMTU {
		mtu = maxMTU
	}
	kcpConn.SetMtu(mtu)

	c.mu.Lock()
	c.cancel = cancel
	c.pconn = pconn
	c.kcpConn = kcpConn
	c.mu.Unlock()

	// Guarantee context cancellation immediately unblocks Noise handshake reads.
	doneWatch := make(chan struct{})
	go func() {
		select {
		case <-ctx.Done():
			_ = kcpConn.SetDeadline(time.Now())
		case <-doneWatch:
		}
	}()

	if deadline, ok := ctx.Deadline(); ok {
		_ = kcpConn.SetDeadline(deadline)
	}
	noiseConn, err := wrapNoiseNKClient(kcpConn, pubKey)
	close(doneWatch)
	if err != nil {
		_ = c.Close()
		return fmt.Errorf("DNSTT Noise_NK handshake failed: %w", err)
	}
	_ = kcpConn.SetDeadline(time.Time{})

	smuxCfg := smux.DefaultConfig()
	smuxCfg.Version = 2
	smuxCfg.KeepAliveTimeout = 60 * time.Second
	smuxCfg.MaxStreamBuffer = 1024 * 1024
	sess, err := smux.Client(noiseConn, smuxCfg)
	if err != nil {
		_ = c.Close()
		return fmt.Errorf("init DNSTT smux session: %w", err)
	}

	c.mu.Lock()
	c.session = sess
	c.mu.Unlock()
	return nil
}

// OpenStream opens a multiplexed logical stream inside the DNSTT tunnel (e.g. for SSH-over-SlowDNS).
func (c *Client) OpenStream() (net.Conn, error) {
	c.mu.Lock()
	sess := c.session
	c.mu.Unlock()
	if sess == nil {
		return nil, errors.New("DNSTT session is not connected")
	}
	return sess.OpenStream()
}

func (c *Client) Close() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.cancel != nil {
		c.cancel()
		c.cancel = nil
	}
	var err error
	if c.session != nil {
		err = c.session.Close()
		c.session = nil
	}
	if c.kcpConn != nil {
		_ = c.kcpConn.Close()
		c.kcpConn = nil
	}
	if c.pconn != nil {
		_ = c.pconn.Close()
		c.pconn = nil
	}
	return err
}

func wrapNoiseNKClient(raw net.Conn, serverPubKey []byte) (net.Conn, error) {
	hs, err := NewNoiseClientHandshake(serverPubKey)
	if err != nil {
		return nil, err
	}
	msg1, _, _, err := hs.WriteMessage(nil, nil)
	if err != nil {
		return nil, err
	}
	if err := writeLenPrefixed(raw, msg1); err != nil {
		return nil, err
	}
	msg2, err := readLenPrefixed(raw)
	if err != nil {
		return nil, err
	}
	_, sendCS, recvCS, err := hs.ReadMessage(nil, msg2)
	if err != nil {
		return nil, err
	}
	return &noiseStreamConn{Conn: raw, send: sendCS, recv: recvCS}, nil
}

type noiseStreamConn struct {
	net.Conn
	send    *noise.CipherState
	recv    *noise.CipherState
	readBuf bytes.Buffer
	rmu     sync.Mutex
	wmu     sync.Mutex
}

func (n *noiseStreamConn) Write(p []byte) (int, error) {
	n.wmu.Lock()
	defer n.wmu.Unlock()
	written := 0
	for len(p) > 0 {
		chunk := len(p)
		if chunk > 4096 {
			chunk = 4096
		}
		ct, err := n.send.Encrypt(nil, nil, p[:chunk])
		if err != nil {
			return written, err
		}
		if err := writeLenPrefixed(n.Conn, ct); err != nil {
			return written, err
		}
		written += chunk
		p = p[chunk:]
	}
	return written, nil
}

func (n *noiseStreamConn) Read(p []byte) (int, error) {
	n.rmu.Lock()
	defer n.rmu.Unlock()
	if n.readBuf.Len() > 0 {
		return n.readBuf.Read(p)
	}
	ct, err := readLenPrefixed(n.Conn)
	if err != nil {
		return 0, err
	}
	pt, err := n.recv.Decrypt(nil, nil, ct)
	if err != nil {
		return 0, err
	}
	n.readBuf.Write(pt)
	return n.readBuf.Read(p)
}

func writeLenPrefixed(w io.Writer, data []byte) error {
	if len(data) > 0xFFFF {
		return errors.New("noise frame exceeds uint16")
	}
	hdr := []byte{byte(len(data) >> 8), byte(len(data))}
	if _, err := w.Write(hdr); err != nil {
		return err
	}
	_, err := w.Write(data)
	return err
}

func readLenPrefixed(r io.Reader) ([]byte, error) {
	var hdr [2]byte
	if _, err := io.ReadFull(r, hdr[:]); err != nil {
		return nil, err
	}
	n := int(hdr[0])<<8 | int(hdr[1])
	buf := make([]byte, n)
	if _, err := io.ReadFull(r, buf); err != nil {
		return nil, err
	}
	return buf, nil
}

type dnsPacketConn struct {
	ctx       context.Context
	cancel    context.CancelFunc
	codec     *PacketCodec
	transport *ResolverTransport
	logf      LoggerCallback
	recvCh    chan []byte
	pollCh    chan struct{}
	loggedErr atomic.Bool
	loggedRx  atomic.Bool
	closed    bool
	mu        sync.Mutex
}

func newDNSPacketConn(parent context.Context, codec *PacketCodec, tr *ResolverTransport, logf LoggerCallback) *dnsPacketConn {
	ctx, cancel := context.WithCancel(parent)
	d := &dnsPacketConn{
		ctx:       ctx,
		cancel:    cancel,
		codec:     codec,
		transport: tr,
		logf:      logf,
		recvCh:    make(chan []byte, 256),
		pollCh:    make(chan struct{}, 8),
	}
	go d.pollLoop()
	return d
}

func (d *dnsPacketConn) pollLoop() {
	ticker := time.NewTicker(250 * time.Millisecond)
	defer ticker.Stop()
	for {
		select {
		case <-d.ctx.Done():
			return
		case <-d.pollCh:
			_, _ = d.WriteTo(nil, dummyAddr(d.codec.Domain))
		case <-ticker.C:
			_, _ = d.WriteTo(nil, dummyAddr(d.codec.Domain))
		}
	}
}

func (d *dnsPacketConn) ReadFrom(p []byte) (int, net.Addr, error) {
	select {
	case <-d.ctx.Done():
		return 0, nil, net.ErrClosed
	case data := <-d.recvCh:
		n := copy(p, data)
		return n, dummyAddr(d.codec.Domain), nil
	}
}

func (d *dnsPacketConn) WriteTo(p []byte, _ net.Addr) (int, error) {
	var copyBuf []byte
	if len(p) > 0 {
		copyBuf = append([]byte(nil), p...)
	}
	msg, err := d.codec.EncodeQuery(copyBuf)
	if err != nil {
		return 0, err
	}
	go func() {
		resp, err := d.transport.Exchange(d.ctx, msg)
		if err != nil {
			if d.ctx.Err() == nil && d.loggedErr.CompareAndSwap(false, true) {
				d.logf("WARN", "DNSTT", "DNS resolver %s error: %v", d.transport.Resolver, err)
			}
			return
		}
		if resp.Rcode != dns.RcodeSuccess {
			if d.loggedErr.CompareAndSwap(false, true) {
				d.logf("WARN", "DNSTT", "DNS reply RCODE=%s from %s for %s", dns.RcodeToString[resp.Rcode], d.transport.Resolver, d.codec.Domain)
			}
			return
		}
		packets, err := d.codec.DecodeResponsePackets(resp)
		if err != nil || len(packets) == 0 {
			return
		}
		if d.loggedRx.CompareAndSwap(false, true) {
			d.logf("INFO", "DNSTT", "Receiving SlowDNS TXT tunnel packets (%d pkt, %d bytes)", len(packets), len(packets[0]))
		}
		for _, pkt := range packets {
			select {
			case d.recvCh <- pkt:
			case <-d.ctx.Done():
				return
			}
		}
		select {
		case d.pollCh <- struct{}{}:
		default:
		}
	}()
	return len(p), nil
}

func (d *dnsPacketConn) Close() error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if !d.closed {
		d.closed = true
		d.cancel()
	}
	return nil
}

func (d *dnsPacketConn) LocalAddr() net.Addr              { return dummyAddr("dnstt-local") }
func (d *dnsPacketConn) SetDeadline(time.Time) error      { return nil }
func (d *dnsPacketConn) SetReadDeadline(time.Time) error  { return nil }
func (d *dnsPacketConn) SetWriteDeadline(time.Time) error { return nil }

type dummyAddr string

func (a dummyAddr) Network() string { return "dnstt" }
func (a dummyAddr) String() string  { return string(a) }
