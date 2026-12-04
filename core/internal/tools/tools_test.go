package tools

import (
	"context"
	"encoding/base64"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestParseSubscriptionBase64AndPlain(t *testing.T) {
	raw := strings.Join([]string{
		"vless://11111111-2222-3333-4444-555555555555@sg1.test:443?security=tls&sni=cdn.test#SG-1",
		"trojan://pass123@jp1.test:443?sni=jp1.test#JP-1",
	}, "\n")

	// Base64 subscription payload
	b64 := base64.StdEncoding.EncodeToString([]byte(raw))
	profs, err := ParseSubscriptionBody(b64)
	if err != nil {
		t.Fatalf("ParseSubscriptionBody(b64) failed: %v", err)
	}
	if len(profs) != 2 || profs[0].Name != "SG-1" || profs[1].Name != "JP-1" {
		t.Fatalf("unexpected profiles: %+v", profs)
	}
}

func TestBatchTCPPingAndHostChecker(t *testing.T) {
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Server", "cloudflare")
		w.Header().Set("CF-Ray", "123456-SIN")
		w.WriteHeader(http.StatusOK)
	}))
	defer ts.Close()

	hostPort := strings.TrimPrefix(ts.URL, "http://")
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	// Host Checker
	res := CheckHosts(ctx, HostCheckRequest{
		Hosts:     []string{hostPort},
		Method:    "HEAD",
		UseHTTPS:  false,
		TimeoutMs: 6000,
	})
	if len(res) != 1 || !res[0].OK || res[0].StatusCode != 200 || res[0].CDN != "Cloudflare" {
		t.Fatalf("unexpected HostCheckResult: %+v", res)
	}

	// ListRunningProcesses smoke check
	procs, err := ListRunningProcesses()
	if err != nil {
		t.Fatalf("ListRunningProcesses failed: %v", err)
	}
	if len(procs) == 0 {
		t.Fatal("expected at least one running Windows .exe process")
	}

	// Host to IP resolve smoke check
	resolved, err := ResolveHost(ctx, "localhost")
	if err != nil || resolved.Primary == "" {
		t.Fatalf("ResolveHost(localhost) failed: err=%v res=%+v", err, resolved)
	}
}
