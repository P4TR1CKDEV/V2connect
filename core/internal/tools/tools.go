package tools

import (
	"bufio"
	"context"
	"crypto/tls"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/imran/v2connect/core/internal/config"
	"github.com/imran/v2connect/core/internal/uri"
)

// PingTarget identifies one profile endpoint to latency-probe.
type PingTarget struct {
	ID      string `json:"id"`
	Address string `json:"address"`
	Port    int    `json:"port"`
}

// PingResult returns the measured TCP connect latency (-1 on failure/timeout).
type PingResult struct {
	ID        string `json:"id"`
	LatencyMs int64  `json:"latency_ms"`
	Error     string `json:"error,omitempty"`
}

// HostCheckRequest configures a batch NetMod-style Host / SNI bug checker run.
type HostCheckRequest struct {
	Hosts     []string `json:"hosts"`
	Method    string   `json:"method,omitempty"`     // default "HEAD" or "GET"
	UseHTTPS  bool     `json:"use_https"`
	ProxyAddr string   `json:"proxy_addr,omitempty"` // optional "host:port"
	TimeoutMs int      `json:"timeout_ms,omitempty"` // default 4000
}

// HostCheckResult reports HTTP status, resolved IP, Server header, CDN detection, and TLS version.
type HostCheckResult struct {
	Host       string `json:"host"`
	IP         string `json:"ip,omitempty"`
	StatusCode int    `json:"status_code"`
	Server     string `json:"server,omitempty"`
	CDN        string `json:"cdn,omitempty"`
	TLSVersion string `json:"tls_version,omitempty"`
	LatencyMs  int64  `json:"latency_ms"`
	OK         bool   `json:"ok"`
	Error      string `json:"error,omitempty"`
}

// FetchSubscription downloads a subscription URL (base64 or plaintext share links)
// and parses all supported profiles (VLESS, VMess, Trojan, SS, Hysteria2, SSH).
func FetchSubscription(ctx context.Context, subURL string) ([]config.Profile, error) {
	subURL = strings.TrimSpace(subURL)
	if subURL == "" {
		return nil, errors.New("subscription URL is required")
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, subURL, nil)
	if err != nil {
		return nil, fmt.Errorf("invalid subscription URL: %w", err)
	}
	req.Header.Set("User-Agent", "V2connect/1.0 (sing-box; v2rayN)")

	client := &http.Client{Timeout: 12 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("fetch subscription: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, fmt.Errorf("subscription HTTP status %d", resp.StatusCode)
	}

	raw, err := io.ReadAll(io.LimitReader(resp.Body, 4*1024*1024))
	if err != nil {
		return nil, err
	}

	return ParseSubscriptionBody(string(raw))
}

// ParseSubscriptionBody decodes either raw newline-separated URIs or a base64-encoded list.
func ParseSubscriptionBody(body string) ([]config.Profile, error) {
	trimmed := strings.TrimSpace(body)
	if trimmed == "" {
		return nil, errors.New("empty subscription content")
	}

	content := trimmed
	if !strings.Contains(trimmed, "://") {
		if dec, err := decodeFlexBase64(trimmed); err == nil && strings.Contains(string(dec), "://") {
			content = string(dec)
		}
	}

	var profiles []config.Profile
	scanner := bufio.NewScanner(strings.NewReader(content))
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		if p, err := uri.Parse(line); err == nil && p != nil {
			profiles = append(profiles, *p)
		}
	}

	if len(profiles) == 0 {
		return nil, errors.New("no valid share links found in subscription")
	}
	return profiles, nil
}

// BatchTCPPing probes multiple profile servers concurrently for NPV-style Smart Auto-Select.
func BatchTCPPing(ctx context.Context, targets []PingTarget, timeout time.Duration) []PingResult {
	if timeout <= 0 {
		timeout = 3 * time.Second
	}
	results := make([]PingResult, len(targets))
	sem := make(chan struct{}, 16)
	var wg sync.WaitGroup

	for i, tgt := range targets {
		wg.Add(1)
		go func(idx int, t PingTarget) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()

			if t.Address == "" || t.Port <= 0 {
				results[idx] = PingResult{ID: t.ID, LatencyMs: -1, Error: "missing host/port"}
				return
			}
			addr := net.JoinHostPort(t.Address, strconv.Itoa(t.Port))
			d := net.Dialer{Timeout: timeout}
			t0 := time.Now()
			conn, err := d.DialContext(ctx, "tcp4", addr)
			if err != nil {
				results[idx] = PingResult{ID: t.ID, LatencyMs: -1, Error: err.Error()}
				return
			}
			_ = conn.Close()
			results[idx] = PingResult{
				ID:        t.ID,
				LatencyMs: time.Since(t0).Milliseconds(),
			}
		}(i, tgt)
	}

	wg.Wait()
	return results
}

// CheckHosts runs a concurrent NetMod-style Host / SNI bug checker.
func CheckHosts(ctx context.Context, req HostCheckRequest) []HostCheckResult {
	method := strings.ToUpper(strings.TrimSpace(req.Method))
	if method == "" {
		method = http.MethodHead
	}
	timeout := time.Duration(req.TimeoutMs) * time.Millisecond
	if timeout <= 0 {
		timeout = 4 * time.Second
	}

	results := make([]HostCheckResult, len(req.Hosts))
	sem := make(chan struct{}, 10)
	var wg sync.WaitGroup

	for i, rawHost := range req.Hosts {
		wg.Add(1)
		go func(idx int, h string) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			results[idx] = checkSingleHost(ctx, h, method, req.UseHTTPS, req.ProxyAddr, timeout)
		}(i, rawHost)
	}

	wg.Wait()
	return results
}

func checkSingleHost(
	ctx context.Context,
	rawHost, method string,
	useHTTPS bool,
	proxyAddr string,
	timeout time.Duration,
) HostCheckResult {
	h := strings.TrimSpace(rawHost)
	h = strings.TrimPrefix(h, "https://")
	h = strings.TrimPrefix(h, "http://")
	if slash := strings.Index(h, "/"); slash >= 0 {
		h = h[:slash]
	}
	res := HostCheckResult{Host: h}
	if h == "" {
		res.Error = "empty host"
		return res
	}

	// Quick IPv4 lookup
	hostOnly := h
	if parsedHost, _, err := net.SplitHostPort(h); err == nil {
		hostOnly = parsedHost
	}
	if ips, err := net.DefaultResolver.LookupIP(ctx, "ip4", hostOnly); err == nil && len(ips) > 0 {
		res.IP = ips[0].String()
	}

	scheme := "http"
	if useHTTPS {
		scheme = "https"
	}
	targetURL := fmt.Sprintf("%s://%s/", scheme, h)

	tr := &http.Transport{
		DisableKeepAlives: true,
		TLSClientConfig: &tls.Config{
			ServerName:         hostOnly,
			InsecureSkipVerify: true,
		},
		DialContext: (&net.Dialer{Timeout: timeout}).DialContext,
	}
	if strings.TrimSpace(proxyAddr) != "" {
		pStr := strings.TrimSpace(proxyAddr)
		if !strings.Contains(pStr, "://") {
			pStr = "http://" + pStr
		}
		if pu, err := url.Parse(pStr); err == nil {
			tr.Proxy = http.ProxyURL(pu)
		}
	}

	client := &http.Client{
		Transport: tr,
		Timeout:   timeout,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}

	httpReq, err := http.NewRequestWithContext(ctx, method, targetURL, nil)
	if err != nil {
		res.Error = err.Error()
		return res
	}
	httpReq.Header.Set("User-Agent", "Mozilla/5.0 V2connect-HostChecker/1.0")

	t0 := time.Now()
	resp, err := client.Do(httpReq)
	res.LatencyMs = time.Since(t0).Milliseconds()
	if err != nil {
		res.Error = err.Error()
		return res
	}
	defer resp.Body.Close()

	res.StatusCode = resp.StatusCode
	res.Server = resp.Header.Get("Server")
	res.CDN = detectCDN(resp.Header)
	if resp.TLS != nil {
		res.TLSVersion = tlsVersionName(resp.TLS.Version)
	}
	res.OK = resp.StatusCode > 0
	return res
}

func detectCDN(hdr http.Header) string {
	srv := strings.ToLower(hdr.Get("Server"))
	via := strings.ToLower(hdr.Get("Via"))
	switch {
	case strings.Contains(srv, "cloudflare") || hdr.Get("CF-Ray") != "":
		return "Cloudflare"
	case strings.Contains(srv, "cloudfront") || strings.Contains(via, "cloudfront") || hdr.Get("X-Amz-Cf-Id") != "":
		return "CloudFront"
	case strings.Contains(srv, "akamai") || hdr.Get("X-Akamai-Transformed") != "":
		return "Akamai"
	case strings.Contains(via, "varnish") || hdr.Get("X-Fastly-Request-ID") != "" || hdr.Get("Fastly-Debug-Digest") != "":
		return "Fastly"
	case strings.Contains(srv, "gws") || strings.Contains(srv, "gfe") || strings.Contains(srv, "sffe"):
		return "Google"
	case strings.Contains(srv, "azure") || hdr.Get("X-Azure-Ref") != "":
		return "Azure CDN"
	case strings.Contains(srv, "nginx"):
		return "Nginx"
	default:
		return "Direct / Other"
	}
}

func tlsVersionName(v uint16) string {
	switch v {
	case tls.VersionTLS13:
		return "TLS 1.3"
	case tls.VersionTLS12:
		return "TLS 1.2"
	case tls.VersionTLS11:
		return "TLS 1.1"
	case tls.VersionTLS10:
		return "TLS 1.0"
	default:
		return ""
	}
}

// LocalIPv4Addresses returns non-loopback LAN IPv4 addresses for Hotspot / LAN Proxy Sharing.
func LocalIPv4Addresses() []string {
	var ips []string
	ifaces, err := net.Interfaces()
	if err != nil {
		return ips
	}
	for _, iface := range ifaces {
		if (iface.Flags&net.FlagUp) == 0 || (iface.Flags&net.FlagLoopback) != 0 {
			continue
		}
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, a := range addrs {
			if ipnet, ok := a.(*net.IPNet); ok {
				if ip4 := ipnet.IP.To4(); ip4 != nil && !ip4.IsLinkLocalUnicast() {
					ips = append(ips, ip4.String())
				}
			}
		}
	}
	sort.Strings(ips)
	return ips
}

func decodeFlexBase64(s string) ([]byte, error) {
	cleaned := strings.NewReplacer("\r", "", "\n", "", " ", "").Replace(s)
	if b, err := base64.StdEncoding.DecodeString(cleaned); err == nil {
		return b, nil
	}
	if b, err := base64.RawStdEncoding.DecodeString(cleaned); err == nil {
		return b, nil
	}
	if b, err := base64.RawURLEncoding.DecodeString(cleaned); err == nil {
		return b, nil
	}
	return base64.URLEncoding.DecodeString(cleaned)
}
