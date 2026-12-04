package dnstt

import (
	"crypto/rand"
	"encoding/binary"
	"encoding/hex"
	"net"
	"strings"
	"testing"

	"github.com/flynn/noise"
	"github.com/miekg/dns"
)

func TestDNSTTPacketCodecAndNoiseNK(t *testing.T) {
	codec, err := NewPacketCodec("ns-gea.acon-script.store")
	if err != nil {
		t.Fatalf("NewPacketCodec failed: %v", err)
	}

	mtu := codec.MaxPayloadMTU()
	if mtu < 80 || mtu > 160 {
		t.Fatalf("unexpected calculated MTU for 24-char domain: %d", mtu)
	}

	msg, err := codec.EncodeQuery([]byte("hello-dnstt"))
	if err != nil {
		t.Fatalf("EncodeQuery failed: %v", err)
	}
	if len(msg.Question) != 1 || msg.Question[0].Qtype != dns.TypeTXT {
		t.Fatalf("expected 1 TXT question, got %+v", msg.Question)
	}
	if !strings.HasSuffix(msg.Question[0].Name, ".ns-gea.acon-script.store.") {
		t.Fatalf("unexpected qname: %s", msg.Question[0].Name)
	}

	// Verify uint16-BE TXT response packet unpacking INCLUDING raw binary bytes packed/unpacked via miekg/dns wire!
	p1 := []byte{0x00, 0x01, 0x02, 0xff, 0xfe, '"', '\\', 'A', 'B'}
	p2 := []byte("packet-two")
	var txtBuf []byte
	txtBuf = binary.BigEndian.AppendUint16(txtBuf, uint16(len(p1)))
	txtBuf = append(txtBuf, p1...)
	txtBuf = binary.BigEndian.AppendUint16(txtBuf, uint16(len(p2)))
	txtBuf = append(txtBuf, p2...)

	// Escape backslash/quote when constructing miekg/dns presentation TXT before Pack(),
	// matching how a real DNS wire TXT RR with arbitrary binary bytes unpacks.
	escaped := strings.NewReplacer(`\`, `\\`, `"`, `\"`).Replace(string(txtBuf))
	wireResp := new(dns.Msg)
	wireResp.SetQuestion("test.ns-gea.acon-script.store.", dns.TypeTXT)
	wireResp.Answer = []dns.RR{
		&dns.TXT{
			Hdr: dns.RR_Header{Name: "test.ns-gea.acon-script.store.", Rrtype: dns.TypeTXT, Class: dns.ClassINET, Ttl: 60},
			Txt: []string{escaped},
		},
	}
	packed, err := wireResp.Pack()
	if err != nil {
		t.Fatalf("Pack TXT failed: %v", err)
	}
	unpacked := new(dns.Msg)
	if err := unpacked.Unpack(packed); err != nil {
		t.Fatalf("Unpack TXT failed: %v", err)
	}
	pkts, err := codec.DecodeResponsePackets(unpacked)
	if err != nil || len(pkts) != 2 || string(pkts[0]) != string(p1) || string(pkts[1]) != "packet-two" {
		t.Fatalf("DecodeResponsePackets binary wire round-trip failed: err=%v pkts=%x", err, pkts)
	}

	// Verify Noise_NK handshake with upstream "dnstt 2020-04-13" prologue
	kp, err := NoiseCipherSuite.GenerateKeypair(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	pubHex := hex.EncodeToString(kp.Public)
	parsedPub, err := ParsePublicKey(pubHex)
	if err != nil {
		t.Fatalf("ParsePublicKey failed: %v", err)
	}

	c1, c2 := net.Pipe()
	defer c1.Close()
	defer c2.Close()

	errCh := make(chan error, 1)
	go func() {
		hs, err := noise.NewHandshakeState(noise.Config{
			CipherSuite:   NoiseCipherSuite,
			Pattern:       noise.HandshakeNK,
			Initiator:     false,
			Prologue:      []byte(NoisePrologue),
			StaticKeypair: kp,
		})
		if err != nil {
			errCh <- err
			return
		}
		m1, err := readLenPrefixed(c2)
		if err != nil {
			errCh <- err
			return
		}
		if _, _, _, err := hs.ReadMessage(nil, m1); err != nil {
			errCh <- err
			return
		}
		m2, recvCS, sendCS, err := hs.WriteMessage(nil, nil)
		if err != nil {
			errCh <- err
			return
		}
		if err := writeLenPrefixed(c2, m2); err != nil {
			errCh <- err
			return
		}
		srv := &noiseStreamConn{Conn: c2, send: sendCS, recv: recvCS}
		buf := make([]byte, 32)
		n, err := srv.Read(buf)
		if err != nil {
			errCh <- err
			return
		}
		_, err = srv.Write(buf[:n])
		errCh <- err
	}()

	cli, err := wrapNoiseNKClient(c1, parsedPub)
	if err != nil {
		t.Fatalf("wrapNoiseNKClient failed: %v", err)
	}
	if _, err := cli.Write([]byte("slowdns-secret")); err != nil {
		t.Fatal(err)
	}
	out := make([]byte, 14)
	if _, err := cli.Read(out); err != nil {
		t.Fatal(err)
	}
	if string(out) != "slowdns-secret" {
		t.Fatalf("unexpected echo: %q", string(out))
	}
	if err := <-errCh; err != nil {
		t.Fatalf("responder error: %v", err)
	}
}
