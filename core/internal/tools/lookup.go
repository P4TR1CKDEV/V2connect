package tools

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"runtime"
	"strings"
	"time"
)

// ResolveResult returns IPv4 & IPv6 addresses for the NetMod "Host to IP" dialog.
type ResolveResult struct {
	Hostname string   `json:"hostname"`
	IPv4     []string `json:"ipv4"`
	IPv6     []string `json:"ipv6"`
	Primary  string   `json:"primary"`
}

// IPGeoResult returns geolocation & ISP details for the IP Geo Lookup screen.
type IPGeoResult struct {
	IP       string  `json:"ip"`
	Country  string  `json:"country"`
	Code     string  `json:"country_code"`
	Region   string  `json:"region"`
	City     string  `json:"city"`
	ISP      string  `json:"isp"`
	Org      string  `json:"org"`
	ASN      string  `json:"asn"`
	Timezone string  `json:"timezone"`
	Lat      float64 `json:"lat"`
	Lon      float64 `json:"lon"`
}

// SystemInfo captures startup environment & active adapter info for the Log view.
type SystemInfo struct {
	OS        string   `json:"os"`
	Arch      string   `json:"arch"`
	Hostname  string   `json:"hostname"`
	LocalIPs  []string `json:"local_ips"`
}

// GetSystemInfo gathers host OS, hostname, and local IPv4 addresses.
func GetSystemInfo() SystemInfo {
	host, _ := os.Hostname()
	return SystemInfo{
		OS:       runtime.GOOS,
		Arch:     runtime.GOARCH,
		Hostname: host,
		LocalIPs: LocalIPv4Addresses(),
	}
}

// ResolveHost resolves a hostname into IPv4 and IPv6 addresses.
func ResolveHost(ctx context.Context, rawHost string) (*ResolveResult, error) {
	h := strings.TrimSpace(rawHost)
	h = strings.TrimPrefix(h, "https://")
	h = strings.TrimPrefix(h, "http://")
	if idx := strings.Index(h, "/"); idx >= 0 {
		h = h[:idx]
	}
	if parsed, _, err := net.SplitHostPort(h); err == nil {
		h = parsed
	}
	if h == "" {
		return nil, errors.New("hostname is required")
	}

	ips, err := net.DefaultResolver.LookupIP(ctx, "ip", h)
	if err != nil {
		return nil, fmt.Errorf("resolve %s: %w", h, err)
	}

	res := &ResolveResult{
		Hostname: h,
		IPv4:     []string{},
		IPv6:     []string{},
	}
	for _, ip := range ips {
		if ip4 := ip.To4(); ip4 != nil {
			res.IPv4 = append(res.IPv4, ip4.String())
		} else {
			res.IPv6 = append(res.IPv6, ip.String())
		}
	}
	if len(res.IPv4) > 0 {
		res.Primary = res.IPv4[0]
	} else if len(res.IPv6) > 0 {
		res.Primary = res.IPv6[0]
	}
	return res, nil
}

// LookupIPGeo queries IP geolocation & ISP metadata (optionally through the active local proxy).
func LookupIPGeo(ctx context.Context, ipOrHost, httpProxyAddr string) (*IPGeoResult, error) {
	target := strings.TrimSpace(ipOrHost)
	apiURL := "http://ip-api.com/json/"
	if target != "" {
		apiURL = "http://ip-api.com/json/" + url.PathEscape(target)
	}

	tr := &http.Transport{
		DisableKeepAlives: true,
		DialContext:       (&net.Dialer{Timeout: 6 * time.Second}).DialContext,
	}
	if strings.TrimSpace(httpProxyAddr) != "" {
		pStr := strings.TrimSpace(httpProxyAddr)
		if !strings.Contains(pStr, "://") {
			pStr = "http://" + pStr
		}
		if pu, err := url.Parse(pStr); err == nil {
			tr.Proxy = http.ProxyURL(pu)
		}
	}

	client := &http.Client{Transport: tr, Timeout: 8 * time.Second}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, apiURL, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "V2connect/1.0")

	resp, err := client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("IP geo lookup failed: %w", err)
	}
	defer resp.Body.Close()

	body, err := io.ReadAll(io.LimitReader(resp.Body, 64*1024))
	if err != nil {
		return nil, err
	}

	var raw struct {
		Status      string  `json:"status"`
		Message     string  `json:"message"`
		Query       string  `json:"query"`
		Country     string  `json:"country"`
		CountryCode string  `json:"countryCode"`
		RegionName  string  `json:"regionName"`
		City        string  `json:"city"`
		ISP         string  `json:"isp"`
		Org         string  `json:"org"`
		AS          string  `json:"as"`
		Timezone    string  `json:"timezone"`
		Lat         float64 `json:"lat"`
		Lon         float64 `json:"lon"`
	}
	if err := json.Unmarshal(body, &raw); err != nil {
		return nil, fmt.Errorf("decode IP geo response: %w", err)
	}
	if raw.Status != "success" {
		if raw.Message == "" {
			raw.Message = "lookup failed"
		}
		return nil, errors.New(raw.Message)
	}

	return &IPGeoResult{
		IP:       raw.Query,
		Country:  raw.Country,
		Code:     raw.CountryCode,
		Region:   raw.RegionName,
		City:     raw.City,
		ISP:      raw.ISP,
		Org:      raw.Org,
		ASN:      raw.AS,
		Timezone: raw.Timezone,
		Lat:      raw.Lat,
		Lon:      raw.Lon,
	}, nil
}
