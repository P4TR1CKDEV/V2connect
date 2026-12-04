package hotspot

import (
	"context"
	"runtime"
	"testing"
	"time"
)

func TestHotspotStatusQuery(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	st, err := GetStatus(ctx, 10809, 10808, true)
	if runtime.GOOS == "windows" {
		if !st.Supported {
			t.Fatalf("expected Supported=true on Windows")
		}
		if err != nil {
			t.Logf("hotspot query note (adapter may be unavailable in CI): %v", err)
		} else {
			t.Logf("Windows Mobile Hotspot: state=%s ssid=%q clients=%d/%d gw=%s",
				st.State, st.SSID, st.Clients, st.MaxClients, st.GatewayIP)
		}
	} else if st.Supported {
		t.Fatalf("expected Supported=false on non-Windows")
	}
}
