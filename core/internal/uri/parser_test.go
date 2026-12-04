package uri

import (
	"encoding/base64"
	"testing"

	"github.com/imran/v2connect/core/internal/config"
)

func TestParseStandardShareLinks(t *testing.T) {
	vless := "vless://11111111-2222-3333-4444-555555555555@sg.example.com:443?encryption=none&security=reality&sni=www.cloudflare.com&fp=chrome&pbk=PUBKEY123&sid=abcd&flow=xtls-rprx-vision#SG-Fast"
	p, err := Parse(vless)
	if err != nil {
		t.Fatalf("parse vless failed: %v", err)
	}
	if p.Protocol != config.ProtocolVLESS || p.Name != "SG-Fast" || p.TLS.RealityPubKey != "PUBKEY123" || p.Flow != "xtls-rprx-vision" {
		t.Fatalf("unexpected VLESS profile: %+v", p)
	}

	vmessJSON := `{"v":"2","ps":"JP-VMess","add":"jp.example.com","port":"443","id":"11111111-2222-3333-4444-555555555555","aid":"0","net":"ws","host":"cdn.jp.test","path":"/ws","tls":"tls"}`
	vmess := "vmess://" + base64.StdEncoding.EncodeToString([]byte(vmessJSON))
	p, err = Parse(vmess)
	if err != nil || p.Protocol != config.ProtocolVMess || p.Transport.Path != "/ws" {
		t.Fatalf("parse vmess failed: %v %+v", err, p)
	}

	trojan := "trojan://secretpass@tr.example.com:443?sni=tr.example.com&type=grpc&serviceName=svc#Trojan-1"
	p, err = Parse(trojan)
	if err != nil || p.Protocol != config.ProtocolTrojan || p.Password != "secretpass" {
		t.Fatalf("parse trojan failed: %v %+v", err, p)
	}

	ss := "ss://" + base64.RawURLEncoding.EncodeToString([]byte("aes-256-gcm:mysecret")) + "@ss.example.com:8388#SS-Node"
	p, err = Parse(ss)
	if err != nil || p.Protocol != config.ProtocolShadowsocks || p.Method != "aes-256-gcm" || p.Password != "mysecret" {
		t.Fatalf("parse ss failed: %v %+v", err, p)
	}

	hy2 := "hy2://mypass@hy.example.com:443?sni=hy.example.com&obfs=salamander&obfs-password=obfspw#HY2-Fast"
	p, err = Parse(hy2)
	if err != nil || p.Protocol != config.ProtocolHysteria2 || p.Hysteria2.ObfsType != "salamander" {
		t.Fatalf("parse hy2 failed: %v %+v", err, p)
	}

	sshURI := "ssh://alice:pass123@ssh.example.com:443?sni=bug.test&udpgw=7300#SSH-WS"
	p, err = Parse(sshURI)
	if err != nil || p.Protocol != config.ProtocolSSH || p.SSH.UDPGWPort != 7300 || p.TLS.ServerName != "bug.test" {
		t.Fatalf("parse ssh failed: %v %+v", err, p)
	}
}
