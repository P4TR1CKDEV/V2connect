package udpcustom

import (
	"testing"

	"github.com/imran/v2connect/core/internal/config"
)

func TestParsePortRangeAndHopping(t *testing.T) {
	lo, hi, err := ParsePortRange("20000-40000")
	if err != nil || lo != 20000 || hi != 40000 {
		t.Fatalf("unexpected range: %d-%d err=%v", lo, hi, err)
	}

	cli, err := NewClient(config.Profile{
		Address: "1.2.3.4",
		Port:    36712,
		UDPCustom: &config.UDPCustomConfig{
			PortRange: "10000-20000",
			Obfs:      "my-obfs",
		},
	})
	if err != nil {
		t.Fatalf("NewClient failed: %v", err)
	}
	p := cli.PickPort()
	if p < 10000 || p > 20000 {
		t.Fatalf("picked port %d outside 10000-20000", p)
	}
}
