package singbox

import (
	"strings"
	"testing"

	"github.com/imran/v2connect/core/internal/config"
)

func TestBuildAndBootSingBoxVLESSReality(t *testing.T) {
	prof := config.Profile{
		ID:       "vless-reality-test",
		Name:     "SG VLESS Reality",
		Protocol: config.ProtocolVLESS,
		Address:  "127.0.0.1",
		Port:     443,
		UUID:     "11111111-2222-3333-4444-555555555555",
		Flow:     "xtls-rprx-vision",
		TLS: config.TLSConfig{
			Enabled:        true,
			ServerName:     "www.cloudflare.com",
			Fingerprint:    "chrome",
			RealityPubKey:  "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
			RealityShortID: "abcd1234",
		},
	}

	settings := config.DefaultRuntimeSettings()
	settings.Mode = config.ModeProxyOnly
	settings.HTTPPort = 19109
	settings.SOCKSPort = 19108

	raw, err := BuildConfigJSON(prof, settings)
	if err != nil {
		t.Fatalf("BuildConfigJSON failed: %v", err)
	}
	if !strings.Contains(string(raw), `"type": "vless"`) || !strings.Contains(string(raw), `"reality"`) {
		t.Fatalf("unexpected generated sing-box JSON:\n%s", string(raw))
	}

	inst, err := Start(raw)
	if err != nil {
		t.Fatalf("sing-box Start failed: %v", err)
	}
	defer inst.Close()
}

func TestBuildConfigsForAllModernProtocols(t *testing.T) {
	settings := config.DefaultRuntimeSettings()
	settings.Mode = config.ModeProxyOnly

	cases := []config.Profile{
		{
			Name: "VMess WS", Protocol: config.ProtocolVMess, Address: "1.2.3.4", Port: 443,
			UUID: "11111111-2222-3333-4444-555555555555",
			Transport: config.TransportConfig{Type: config.TransportWebSocket, Path: "/ws", Host: "cdn.test"},
			TLS:       config.TLSConfig{Enabled: true, ServerName: "cdn.test"},
		},
		{
			Name: "Trojan gRPC", Protocol: config.ProtocolTrojan, Address: "1.2.3.4", Port: 443,
			Password:  "pass123",
			Transport: config.TransportConfig{Type: config.TransportGRPC, ServiceName: "grpc-svc"},
			TLS:       config.TLSConfig{Enabled: true, ServerName: "tr.test"},
		},
		{
			Name: "Shadowsocks", Protocol: config.ProtocolShadowsocks, Address: "1.2.3.4", Port: 8388,
			Method: "aes-256-gcm", Password: "secret",
		},
		{
			Name: "Hysteria2", Protocol: config.ProtocolHysteria2, Address: "1.2.3.4", Port: 443,
			Password: "hy2-password",
			Hysteria2: &config.Hysteria2Config{ObfsType: "salamander", ObfsPassword: "obfs", UpMbps: 50, DownMbps: 100},
		},
		{
			Name: "WireGuard", Protocol: config.ProtocolWireGuard, Address: "1.2.3.4", Port: 51820,
			WireGuard: &config.WireGuardConfig{
				PrivateKey:   "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
				PeerPubKey:   "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=",
				LocalAddress: []string{"10.0.0.2/32"},
				Reserved:     []uint8{1, 2, 3},
			},
		},
	}

	for _, tc := range cases {
		raw, err := BuildConfigJSON(tc, settings)
		if err != nil {
			t.Errorf("%s failed: %v", tc.Name, err)
		}
		if len(raw) == 0 {
			t.Errorf("%s produced empty JSON", tc.Name)
		}
	}
}
