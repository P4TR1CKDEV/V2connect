//go:build !windows

package hotspot

import (
	"context"
	"errors"
)

// Status describes hotspot availability (Windows-only feature).
type Status struct {
	Supported   bool   `json:"supported"`
	Active      bool   `json:"active"`
	State       string `json:"state"`
	SSID        string `json:"ssid"`
	Passphrase  string `json:"passphrase"`
	Clients     int    `json:"clients"`
	MaxClients  int    `json:"max_clients"`
	GatewayIP   string `json:"gateway_ip"`
	HTTPPort    int    `json:"http_port"`
	SOCKSPort   int    `json:"socks_port"`
	ProxyShared bool   `json:"proxy_shared"`
}

func GetStatus(_ context.Context, httpPort, socksPort int, proxyShared bool) (Status, error) {
	return Status{
		Supported:   false,
		State:       "Unsupported",
		HTTPPort:    httpPort,
		SOCKSPort:   socksPort,
		ProxyShared: proxyShared,
	}, nil
}

func Start(_ context.Context, _, _ string, _, _ int) (Status, error) {
	return Status{Supported: false}, errors.New("integrated Wi-Fi Hotspot is only supported on Windows")
}

func Stop(_ context.Context, _, _ int, _ bool) (Status, error) {
	return Status{Supported: false}, errors.New("integrated Wi-Fi Hotspot is only supported on Windows")
}
