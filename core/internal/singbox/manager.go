package singbox

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"sync"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/include"
	sblog "github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	tun "github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/bufio"
	sbjson "github.com/sagernet/sing/common/json"
	N "github.com/sagernet/sing/common/network"

	"github.com/imran/v2connect/core/internal/config"
)

// Hooks allows the V2connect engine to receive streaming sing-box logs and live byte counters.
type Hooks struct {
	LogFn       func(level, tag, format string, args ...any)
	OnUpload    func(n int64)
	OnDownload  func(n int64)
	OnConnDelta func(delta int64)
}

// Instance wraps a live in-memory sing-box engine instance.
type Instance struct {
	mu      sync.Mutex
	box     *box.Box
	cancel  context.CancelFunc
	rawJSON []byte
}

// SupportsProtocol returns true if sing-box handles this protocol natively in memory.
func SupportsProtocol(p config.Protocol) bool {
	switch p {
	case config.ProtocolVLESS,
		config.ProtocolVMess,
		config.ProtocolTrojan,
		config.ProtocolShadowsocks,
		config.ProtocolHysteria2,
		config.ProtocolWireGuard,
		config.ProtocolSOCKS,
		config.ProtocolRawJSON:
		return true
	default:
		return false
	}
}

// BuildConfigJSON generates a lean, NPV/DarkTunnel-fast sing-box JSON config
// (zero heavy geoip/geosite .dat files, remote DNS over tunnel, IPv4-first to prevent AAAA stalls).
func BuildConfigJSON(profile config.Profile, settings config.RuntimeSettings) ([]byte, error) {
	if profile.Protocol == config.ProtocolRawJSON {
		raw := strings.TrimSpace(profile.RawJSON)
		if raw == "" {
			return nil, errors.New("raw JSON config is empty")
		}
		if !json.Valid([]byte(raw)) {
			return nil, errors.New("invalid JSON syntax in Raw JSON config")
		}
		return []byte(raw), nil
	}
	outbound, err := buildOutboundMap(profile)
	if err != nil {
		return nil, err
	}

	inbounds := buildInbounds(settings)
	dnsCfg := buildDNS(profile, settings)

	rules := []map[string]any{
		{"protocol": "dns", "action": "hijack-dns"},
		{"ip_is_private": true, "outbound": "direct"},
	}
	// Windows / Linux Per-App Split Tunneling by executable process name (e.g. "steam.exe").
	if len(settings.BypassApps) > 0 {
		rules = append(rules, map[string]any{
			"process_name": settings.BypassApps,
			"outbound":     "direct",
		})
	}
	finalOutbound := "proxy"
	if len(settings.ProxyApps) > 0 {
		rules = append(rules, map[string]any{
			"process_name": settings.ProxyApps,
			"outbound":     "proxy",
		})
		finalOutbound = "direct"
	}

	cfg := map[string]any{
		"log": map[string]any{
			"disabled":  true,
			"level":     "fatal",
			"timestamp": false,
		},
		"experimental": map[string]any{
			"cache_file": map[string]any{
				"enabled": true,
				"path":    writableCacheFilePath(),
			},
		},
		"dns":      dnsCfg,
		"inbounds": inbounds,
		"outbounds": []map[string]any{
			outbound,
			{"type": "direct", "tag": "direct"},
		},
		"route": map[string]any{
			"auto_detect_interface":   runtime.GOOS != "android",
			"default_domain_resolver": "local-dns",
			"final":                   finalOutbound,
			"rules":                   rules,
		},
	}

	return json.MarshalIndent(cfg, "", "  ")
}

// BuildTUNBridgeJSON creates a lean wintun TUN -> local SOCKS5 bridge so custom
// Go protocols (SSH + Payload, DNSTT, UDP Custom, HTTP Payload) get full Windows TUN mode.
func BuildTUNBridgeJSON(localSOCKSHost string, localSOCKSPort int, settings config.RuntimeSettings) ([]byte, error) {
	tunInbound := buildTUNInbound(settings)
	cfg := map[string]any{
		"log": map[string]any{
			"disabled":  true,
			"level":     "fatal",
			"timestamp": false,
		},
		"experimental": map[string]any{
			"cache_file": map[string]any{
				"enabled": true,
				"path":    writableCacheFilePath(),
			},
		},
		"dns":      buildDNS(config.Profile{}, settings),
		"inbounds": []map[string]any{tunInbound},
		"outbounds": []map[string]any{
			{
				"type":        "socks",
				"tag":         "proxy",
				"server":      localSOCKSHost,
				"server_port": localSOCKSPort,
				"version":     "5",
			},
			{"type": "direct", "tag": "direct"},
		},
		"route": map[string]any{
			"auto_detect_interface": runtime.GOOS != "android",
			"final":                 "proxy",
			"rules": []map[string]any{
				{"protocol": "dns", "action": "hijack-dns"},
				{"ip_is_private": true, "outbound": "direct"},
			},
		},
	}
	return json.MarshalIndent(cfg, "", "  ")
}

// Start boots an in-memory sing-box instance from raw JSON config.
func Start(rawJSON []byte) (*Instance, error) {
	return StartWithHooks(rawJSON, Hooks{})
}

// StartWithHooks boots sing-box with optional live log streaming and traffic byte counters.
func StartWithHooks(rawJSON []byte, hooks Hooks) (*Instance, error) {
	baseCtx, cancel := context.WithCancel(context.Background())
	ctx := include.Context(baseCtx)

	var opts option.Options
	if err := sbjson.UnmarshalContext(ctx, rawJSON, &opts); err != nil {
		cancel()
		return nil, fmt.Errorf("parse sing-box options: %w", err)
	}
	// Ensure cache_file never tries to open relative "cache.db" on Android's read-only "/" root.
	if opts.Experimental == nil {
		opts.Experimental = &option.ExperimentalOptions{}
	}
	if opts.Experimental.CacheFile == nil {
		opts.Experimental.CacheFile = &option.CacheFileOptions{}
	}
	if opts.Experimental.CacheFile.Path == "" {
		opts.Experimental.CacheFile.Path = writableCacheFilePath()
	}

	boxOpts := box.Options{
		Context: ctx,
		Options: opts,
	}
	if hooks.LogFn != nil {
		boxOpts.PlatformLogWriter = &sbLogWriter{logFn: hooks.LogFn}
	}

	b, err := box.New(boxOpts)
	if err != nil {
		cancel()
		return nil, fmt.Errorf("create sing-box instance: %w", err)
	}

	if hooks.OnUpload != nil || hooks.OnDownload != nil || hooks.OnConnDelta != nil {
		if r := b.Router(); r != nil {
			r.AppendTracker(&trafficTracker{hooks: hooks})
		}
	}

	if err := b.Start(); err != nil {
		_ = b.Close()
		cancel()
		return nil, fmt.Errorf("start sing-box instance: %w", err)
	}

	return &Instance{
		box:     b,
		cancel:  cancel,
		rawJSON: rawJSON,
	}, nil
}

// ResetNetwork asks sing-box to drop stale outbound sockets after a network interface switch.
func (i *Instance) ResetNetwork() {
	i.mu.Lock()
	defer i.mu.Unlock()
	if i.box != nil && i.box.Router() != nil {
		i.box.Router().ResetNetwork()
		i.box.CloseIdleConnections()
	}
}

var ansiEscapeRe = regexp.MustCompile(`\x1b\[[0-9;]*[a-zA-Z]`)

type sbLogWriter struct {
	logFn func(level, tag, format string, args ...any)
}

func (w *sbLogWriter) WriteMessage(level sblog.Level, message string) {
	if w.logFn == nil {
		return
	}
	clean := strings.TrimSpace(ansiEscapeRe.ReplaceAllString(message, ""))
	if clean == "" {
		return
	}
	lvl := "INFO"
	switch {
	case level <= sblog.LevelError:
		lvl = "ERROR"
	case level == sblog.LevelWarn:
		lvl = "WARN"
	case level == sblog.LevelInfo:
		lvl = "INFO"
	default:
		lvl = "DEBUG"
	}
	w.logFn(lvl, "SINGBOX", "%s", clean)
}

type trafficTracker struct {
	hooks Hooks
}

func (t *trafficTracker) RoutedConnection(_ context.Context, conn net.Conn, _ adapter.InboundContext, _ adapter.Rule, _ adapter.Outbound) net.Conn {
	var readCounters []N.CountFunc
	var writeCounters []N.CountFunc
	if t.hooks.OnUpload != nil {
		readCounters = append(readCounters, func(n int64) {
			if n > 0 {
				t.hooks.OnUpload(n)
			}
		})
	}
	if t.hooks.OnDownload != nil {
		writeCounters = append(writeCounters, func(n int64) {
			if n > 0 {
				t.hooks.OnDownload(n)
			}
		})
	}
	return bufio.NewCounterConn(conn, readCounters, writeCounters)
}

func (t *trafficTracker) RoutedPacketConnection(_ context.Context, conn N.PacketConn, _ adapter.InboundContext, _ adapter.Rule, _ adapter.Outbound) N.PacketConn {
	var readCounters []N.CountFunc
	var writeCounters []N.CountFunc
	if t.hooks.OnUpload != nil {
		readCounters = append(readCounters, func(n int64) {
			if n > 0 {
				t.hooks.OnUpload(n)
			}
		})
	}
	if t.hooks.OnDownload != nil {
		writeCounters = append(writeCounters, func(n int64) {
			if n > 0 {
				t.hooks.OnDownload(n)
			}
		})
	}
	return bufio.NewCounterPacketConn(conn, readCounters, writeCounters)
}

func (t *trafficTracker) RoutedFlow(_ context.Context, _ adapter.InboundContext, _ adapter.Rule, _ adapter.Outbound) tun.FlowTracker {
	return nil
}

func writableCacheFilePath() string {
	if runtime.GOOS == "android" {
		const androidCache = "/data/user/0/com.v2connect.v2connect/cache"
		if err := os.MkdirAll(androidCache, 0o755); err == nil {
			return filepath.Join(androidCache, "singbox-cache.db")
		}
	}
	if dir, err := os.UserCacheDir(); err == nil && dir != "" {
		v2dir := filepath.Join(dir, "V2connect")
		if err := os.MkdirAll(v2dir, 0o755); err == nil {
			return filepath.Join(v2dir, "singbox-cache.db")
		}
	}
	return filepath.Join(os.TempDir(), "v2connect-singbox-cache.db")
}

// RawConfig returns the generated JSON for debugging/logging.
func (i *Instance) RawConfig() string {
	return string(i.rawJSON)
}

// Close shuts down sing-box and releases TUN/proxy sockets cleanly.
func (i *Instance) Close() error {
	i.mu.Lock()
	defer i.mu.Unlock()
	if i.cancel != nil {
		i.cancel()
		i.cancel = nil
	}
	if i.box != nil {
		err := i.box.Close()
		i.box = nil
		return err
	}
	return nil
}

func buildInbounds(settings config.RuntimeSettings) []map[string]any {
	listen := settings.ListenAddr
	if listen == "" {
		listen = "127.0.0.1"
	}
	inbounds := []map[string]any{
		{
			"type":        "http",
			"tag":         "http-in",
			"listen":      listen,
			"listen_port": settings.HTTPPort,
		},
		{
			"type":        "socks",
			"tag":         "socks-in",
			"listen":      listen,
			"listen_port": settings.SOCKSPort,
		},
	}
	if settings.Mode == config.ModeTUN && runtime.GOOS != "android" {
		inbounds = append(inbounds, buildTUNInbound(settings))
	}
	return inbounds
}

func buildTUNInbound(settings config.RuntimeSettings) map[string]any {
	mtu := settings.TUNMTU
	if mtu <= 0 {
		mtu = 1420
	}
	name := settings.TUNName
	if name == "" {
		name = "V2connect-TUN"
	}
	addrs := []string{"172.19.0.1/30"}
	if settings.EnableIPv6 {
		addrs = append(addrs, "fdfe:dcba:9876::1/126")
	}
	tun := map[string]any{
		"type":           "tun",
		"tag":            "tun-in",
		"interface_name": name,
		"address":        addrs,
		"mtu":            mtu,
		"auto_route":     true,
		"strict_route":   true,
		"stack":          "gvisor",
		"sniff":          true,
	}
	return tun
}

func buildDNS(profile config.Profile, settings config.RuntimeSettings) map[string]any {
	remote := settings.RemoteDNS
	if remote == "" {
		remote = "1.1.1.1"
	}
	strategy := "ipv4_only"
	if settings.EnableIPv6 {
		strategy = "prefer_ipv4"
	}
	dnsRules := []map[string]any{}
	if profile.Address != "" && net.ParseIP(profile.Address) == nil {
		dnsRules = append(dnsRules, map[string]any{
			"domain": []string{profile.Address},
			"server": "local-dns",
		})
	}
	localDNS := map[string]any{
		"type": "local",
		"tag":  "local-dns",
	}
	// Android does not have /etc/resolv.conf; use direct UDP resolver for bootstrap lookups.
	if runtime.GOOS == "android" {
		localDNS = map[string]any{
			"type":   "udp",
			"tag":    "local-dns",
			"server": "8.8.8.8",
		}
	}
	cfg := map[string]any{
		"strategy": strategy,
		"servers": []map[string]any{
			{
				"type":   "udp",
				"tag":    "remote-dns",
				"server": remote,
				"detour": "proxy",
			},
			localDNS,
		},
		"final": "remote-dns",
	}
	if len(dnsRules) > 0 {
		cfg["rules"] = dnsRules
	}
	return cfg
}

func buildOutboundMap(p config.Profile) (map[string]any, error) {
	if p.Protocol != config.ProtocolWireGuard && (p.Address == "" || p.Port <= 0) {
		return nil, fmt.Errorf("%s requires server address and port", p.Protocol)
	}

	switch p.Protocol {
	case config.ProtocolVLESS:
		if p.UUID == "" {
			return nil, errors.New("VLESS requires UUID")
		}
		out := map[string]any{
			"type":        "vless",
			"tag":         "proxy",
			"server":      p.Address,
			"server_port": p.Port,
			"uuid":        p.UUID,
		}
		if p.Flow != "" {
			out["flow"] = p.Flow
		}
		attachTLS(out, p)
		attachTransport(out, p)
		return out, nil

	case config.ProtocolVMess:
		if p.UUID == "" {
			return nil, errors.New("VMess requires UUID")
		}
		sec := p.Method
		if sec == "" {
			sec = "auto"
		}
		out := map[string]any{
			"type":        "vmess",
			"tag":         "proxy",
			"server":      p.Address,
			"server_port": p.Port,
			"uuid":        p.UUID,
			"security":    sec,
			"alter_id":    p.AlterID,
		}
		attachTLS(out, p)
		attachTransport(out, p)
		return out, nil

	case config.ProtocolTrojan:
		if p.Password == "" {
			return nil, errors.New("Trojan requires password")
		}
		out := map[string]any{
			"type":        "trojan",
			"tag":         "proxy",
			"server":      p.Address,
			"server_port": p.Port,
			"password":    p.Password,
		}
		attachTLS(out, p)
		attachTransport(out, p)
		return out, nil

	case config.ProtocolShadowsocks:
		method := p.Method
		if method == "" {
			method = "aes-256-gcm"
		}
		out := map[string]any{
			"type":        "shadowsocks",
			"tag":         "proxy",
			"server":      p.Address,
			"server_port": p.Port,
			"method":      method,
			"password":    p.Password,
		}
		return out, nil

	case config.ProtocolHysteria2:
		if p.Password == "" {
			return nil, errors.New("Hysteria2 requires password")
		}
		out := map[string]any{
			"type":        "hysteria2",
			"tag":         "proxy",
			"server":      p.Address,
			"server_port": p.Port,
			"password":    p.Password,
		}
		if p.Hysteria2 != nil {
			if p.Hysteria2.UpMbps > 0 {
				out["up_mbps"] = p.Hysteria2.UpMbps
			}
			if p.Hysteria2.DownMbps > 0 {
				out["down_mbps"] = p.Hysteria2.DownMbps
			}
			if p.Hysteria2.ObfsType != "" {
				out["obfs"] = map[string]any{
					"type":     p.Hysteria2.ObfsType,
					"password": p.Hysteria2.ObfsPassword,
				}
			}
		}
		// Hysteria2 always uses TLS over QUIC.
		pCopy := p
		pCopy.TLS.Enabled = true
		attachTLS(out, pCopy)
		return out, nil

	case config.ProtocolWireGuard:
		if p.WireGuard == nil || p.WireGuard.PrivateKey == "" || p.WireGuard.PeerPubKey == "" {
			return nil, errors.New("WireGuard requires private_key and peer_public_key")
		}
		localAddrs := p.WireGuard.LocalAddress
		if len(localAddrs) == 0 {
			localAddrs = []string{"10.0.0.2/32"}
		}
		mtu := p.WireGuard.MTU
		if mtu <= 0 {
			mtu = 1420
		}
		out := map[string]any{
			"type":            "wireguard",
			"tag":             "proxy",
			"server":          p.Address,
			"server_port":     p.Port,
			"local_address":   localAddrs,
			"private_key":     p.WireGuard.PrivateKey,
			"peer_public_key": p.WireGuard.PeerPubKey,
			"mtu":             mtu,
		}
		if p.WireGuard.PresharedKey != "" {
			out["pre_shared_key"] = p.WireGuard.PresharedKey
		}
		if len(p.WireGuard.Reserved) == 3 {
			out["reserved"] = p.WireGuard.Reserved
		}
		return out, nil

	case config.ProtocolSOCKS:
		out := map[string]any{
			"type":        "socks",
			"tag":         "proxy",
			"server":      p.Address,
			"server_port": p.Port,
			"version":     "5",
		}
		if p.Username != "" {
			out["username"] = p.Username
			out["password"] = p.Password
		}
		return out, nil

	default:
		return nil, fmt.Errorf("unsupported sing-box outbound protocol: %s", p.Protocol)
	}
}

func attachTLS(out map[string]any, p config.Profile) {
	if !p.TLS.Enabled && p.TLS.RealityPubKey == "" {
		return
	}
	sni := p.TLS.ServerName
	if sni == "" {
		sni = p.Address
	}
	tlsMap := map[string]any{
		"enabled":     true,
		"server_name": sni,
		"insecure":    p.TLS.AllowInsecure,
	}
	if len(p.TLS.ALPN) > 0 {
		tlsMap["alpn"] = p.TLS.ALPN
	}
	fp := p.TLS.Fingerprint
	if fp == "" && p.TLS.RealityPubKey != "" {
		fp = "chrome"
	}
	if fp != "" {
		tlsMap["utls"] = map[string]any{
			"enabled":     true,
			"fingerprint": fp,
		}
	}
	if p.TLS.RealityPubKey != "" {
		tlsMap["reality"] = map[string]any{
			"enabled":    true,
			"public_key": p.TLS.RealityPubKey,
			"short_id":   p.TLS.RealityShortID,
		}
	}
	if p.TLS.Fragment.Enabled {
		tlsMap["fragment"] = true
	}
	out["tls"] = tlsMap
}

func attachTransport(out map[string]any, p config.Profile) {
	t := strings.ToLower(string(p.Transport.Type))
	if t == "" || t == "tcp" {
		return
	}
	switch t {
	case "ws":
		path := p.Transport.Path
		if path == "" {
			path = "/"
		}
		tr := map[string]any{
			"type": "ws",
			"path": path,
		}
		headers := map[string]string{}
		for k, v := range p.Transport.Headers {
			headers[k] = v
		}
		if p.Transport.Host != "" {
			headers["Host"] = p.Transport.Host
		} else if p.TLS.ServerName != "" {
			headers["Host"] = p.TLS.ServerName
		}
		if len(headers) > 0 {
			tr["headers"] = headers
		}
		out["transport"] = tr

	case "grpc":
		out["transport"] = map[string]any{
			"type":         "grpc",
			"service_name": p.Transport.ServiceName,
		}

	case "httpupgrade", "xhttp":
		path := p.Transport.Path
		if path == "" {
			path = "/"
		}
		tr := map[string]any{
			"type": "httpupgrade",
			"path": path,
		}
		if p.Transport.Host != "" {
			tr["host"] = p.Transport.Host
		}
		out["transport"] = tr
	}
}

// ParseHostPort splits "host:port" safely.
func ParseHostPort(addr string) (string, int, error) {
	h, ps, err := net.SplitHostPort(addr)
	if err != nil {
		return "", 0, err
	}
	p, err := strconv.Atoi(ps)
	if err != nil {
		return "", 0, err
	}
	return h, p, nil
}
