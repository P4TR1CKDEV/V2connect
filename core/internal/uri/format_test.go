package uri

import (
	"strings"
	"testing"

	"github.com/imran/v2connect/core/internal/config"
)

func TestFormatRoundTrip(t *testing.T) {
	samples := []config.Profile{
		{
			Name:     "VLESS WS TLS",
			Protocol: config.ProtocolVLESS,
			Address:  "example.com",
			Port:     443,
			UUID:     "4ae5dcfb-cdbf-4325-a6c4-478615062d0b",
			Transport: config.TransportConfig{
				Type: config.TransportWebSocket,
				Path: "/vless",
				Host: "example.com",
			},
			TLS: config.TLSConfig{Enabled: true, ServerName: "example.com", Fingerprint: "chrome"},
		},
		{
			Name:     "Trojan NonTLS",
			Protocol: config.ProtocolTrojan,
			Address:  "trojan.example.com",
			Port:     80,
			Password: "secret",
			Transport: config.TransportConfig{
				Type: config.TransportWebSocket,
				Path: "/ws",
			},
		},
		{
			Name:     "SSH WS",
			Protocol: config.ProtocolSSH,
			Address:  "ssh.example.com",
			Port:     80,
			Username: "alice",
			Password: "pwd",
			Injection: config.InjectionConfig{
				ProxyType: "ws",
			},
		},
	}

	for _, s := range samples {
		link, err := Format(s)
		if err != nil {
			t.Fatalf("Format(%s) failed: %v", s.Name, err)
		}
		parsed, err := Parse(link)
		if err != nil {
			t.Fatalf("Parse(Format(%s) = %q) failed: %v", s.Name, link, err)
		}
		if parsed.Protocol != s.Protocol || parsed.Address != s.Address || parsed.Port != s.Port {
			t.Fatalf("round-trip mismatch for %s: got %+v", s.Name, parsed)
		}
		if !strings.Contains(link, "://") {
			t.Fatalf("unexpected link: %s", link)
		}
	}
}
