package engine

import (
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"
	"time"

	"github.com/imran/v2connect/core/internal/config"
)

func TestEngineFastStartupAndProxyForwarding(t *testing.T) {
	// Local test HTTP server to verify traffic passes through V2connect's local HTTP proxy.
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = io.WriteString(w, "v2connect-ok")
	}))
	defer ts.Close()

	eng := New()
	settings := config.DefaultRuntimeSettings()
	settings.Mode = config.ModeProxyOnly
	settings.HTTPPort = 18809
	settings.SOCKSPort = 18808
	settings.AsyncPingURL = ts.URL

	prof := config.Profile{
		ID:       "test-direct",
		Name:     "Local Direct Smoke",
		Protocol: config.ProtocolDirect,
	}

	if err := eng.Start(prof, settings); err != nil {
		t.Fatalf("Engine Start failed: %v", err)
	}
	defer eng.Stop()

	st := eng.Status()
	if st.State != "connected" {
		t.Fatalf("expected connected state, got %q", st.State)
	}
	if st.StartupMs > 200 {
		t.Fatalf("expected fast optimistic startup (<200ms), got %d ms", st.StartupMs)
	}

	// Send an actual HTTP request through the local proxy.
	proxyURL, _ := url.Parse(fmt.Sprintf("http://%s", st.HTTPListen))
	client := &http.Client{
		Transport: &http.Transport{Proxy: http.ProxyURL(proxyURL)},
		Timeout:   3 * time.Second,
	}
	resp, err := client.Get(ts.URL)
	if err != nil {
		t.Fatalf("HTTP GET via local proxy failed: %v", err)
	}
	body, _ := io.ReadAll(resp.Body)
	_ = resp.Body.Close()
	if string(body) != "v2connect-ok" {
		t.Fatalf("unexpected proxied response: %q", string(body))
	}

	stats := eng.Stats()
	if stats.DownloadBytes == 0 || stats.UploadBytes == 0 {
		t.Fatalf("expected non-zero traffic stats, got %+v", stats)
	}
}
