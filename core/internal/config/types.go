package config

import "time"

// Protocol identifies the outbound tunneling protocol.
type Protocol string

const (
	ProtocolVLESS       Protocol = "vless"
	ProtocolVMess       Protocol = "vmess"
	ProtocolTrojan      Protocol = "trojan"
	ProtocolShadowsocks Protocol = "shadowsocks"
	ProtocolHysteria2   Protocol = "hysteria2"
	ProtocolWireGuard   Protocol = "wireguard"
	ProtocolSSH         Protocol = "ssh"
	ProtocolDNSTT       Protocol = "dnstt"
	ProtocolUDPCustom   Protocol = "udpcustom"
	ProtocolSOCKS       Protocol = "socks"
	ProtocolHTTP        Protocol = "http"
	ProtocolRawJSON     Protocol = "raw_json"
	ProtocolDirect      Protocol = "direct"
)

// TunnelMode controls how OS traffic is captured.
type TunnelMode string

const (
	ModeSystemProxy TunnelMode = "system_proxy"
	ModeTUN         TunnelMode = "tun"
	ModeProxyOnly   TunnelMode = "proxy_only"
)

// TransportType defines the transport layer for Xray/SSH protocols.
type TransportType string

const (
	TransportTCP         TransportType = "tcp"
	TransportWebSocket   TransportType = "ws"
	TransportGRPC        TransportType = "grpc"
	TransportHTTPUpgrade TransportType = "httpupgrade"
	TransportXHTTP       TransportType = "xhttp"
	TransportQUIC        TransportType = "quic"
)

// InjectionMode mirrors NetMod / DarkTunnel SSH & proxy injection chains.
type InjectionMode string

const (
	InjectDirect          InjectionMode = "direct"
	InjectDirectSNI       InjectionMode = "direct_sni"
	InjectPayload         InjectionMode = "payload"
	InjectPayloadSNI      InjectionMode = "payload_sni"
	InjectProxyPayload    InjectionMode = "proxy_payload"
	InjectProxyPayloadSNI InjectionMode = "proxy_payload_sni"
	InjectWebSocket       InjectionMode = "ws"
	InjectWebSocketTLS    InjectionMode = "ws_tls"
	InjectDNSTT           InjectionMode = "dnstt"
)

// Profile represents a complete, serializable connection configuration.
type Profile struct {
	ID       string   `json:"id"`
	Name     string   `json:"name"`
	Protocol Protocol `json:"protocol"`

	// Server endpoint
	Address string `json:"address"`
	Port    int    `json:"port"`

	// Auth credentials (varies by protocol)
	UUID     string `json:"uuid,omitempty"`
	Username string `json:"username,omitempty"`
	Password string `json:"password,omitempty"`
	Method   string `json:"method,omitempty"` // Shadowsocks cipher or VMess security
	Flow     string `json:"flow,omitempty"`   // e.g. xtls-rprx-vision
	AlterID  int    `json:"alter_id,omitempty"`

	// Transport & TLS / REALITY
	Transport TransportConfig `json:"transport,omitempty"`
	TLS       TLSConfig       `json:"tls,omitempty"`

	// NetMod / HTTP Custom injection settings
	Injection InjectionConfig `json:"injection,omitempty"`

	// Protocol-specific extensions
	SSH       *SSHConfig       `json:"ssh,omitempty"`
	DNSTT     *DNSTTConfig     `json:"dnstt,omitempty"`
	UDPCustom *UDPCustomConfig `json:"udp_custom,omitempty"`
	WireGuard *WireGuardConfig `json:"wireguard,omitempty"`
	Hysteria2 *Hysteria2Config `json:"hysteria2,omitempty"`
	RawJSON   string           `json:"raw_json,omitempty"`
}

type TransportConfig struct {
	Type        TransportType     `json:"type,omitempty"`
	Path        string            `json:"path,omitempty"`
	Host        string            `json:"host,omitempty"`
	ServiceName string            `json:"service_name,omitempty"` // gRPC
	Headers     map[string]string `json:"headers,omitempty"`
}

type TLSConfig struct {
	Enabled        bool           `json:"enabled"`
	ServerName     string         `json:"sni,omitempty"`
	ALPN           []string       `json:"alpn,omitempty"`
	Fingerprint    string         `json:"fingerprint,omitempty"` // uTLS: chrome, firefox, ios, random
	AllowInsecure  bool           `json:"allow_insecure,omitempty"`
	RealityPubKey  string         `json:"reality_public_key,omitempty"`
	RealityShortID string         `json:"reality_short_id,omitempty"`
	Fragment       FragmentConfig `json:"fragment,omitempty"`
}

type FragmentConfig struct {
	Enabled   bool   `json:"enabled"`
	Length    string `json:"length,omitempty"`   // e.g. "10-50"
	Interval  string `json:"interval,omitempty"` // e.g. "5-20" ms
	MaxSplits int    `json:"max_splits,omitempty"`
}

type InjectionConfig struct {
	Mode             InjectionMode  `json:"mode,omitempty"`
	Payload          string         `json:"payload,omitempty"` // NetMod/HC template string
	ProxyType        string         `json:"proxy_type,omitempty"` // none, http, socks, ws
	ProxyHost        string         `json:"proxy_host,omitempty"`
	ProxyPort        int            `json:"proxy_port,omitempty"`
	ResponseStatus   string         `json:"response_status,omitempty"`   // e.g. "200 Connection established"
	ResponsePosition string         `json:"response_position,omitempty"` // "pre_request" | "post_request"
	ResponseReplace  []ResponseRule `json:"response_replace,omitempty"`
}

type ResponseRule struct {
	Match       string `json:"match"`       // Prefix or exact HTTP status line to replace
	Replacement string `json:"replacement"` // e.g. "HTTP/1.1 200 Connection established"
}

type SSHConfig struct {
	PrivateKey    string `json:"private_key,omitempty"`
	UDPGWPort     int    `json:"udpgw_port,omitempty"` // e.g. 7300 for badvpn-udpgw
	KeepAliveSecs int    `json:"keep_alive_secs,omitempty"`
	Compression   bool   `json:"compression,omitempty"`
}

type DNSTTConfig struct {
	Nameserver   string `json:"nameserver"`
	PublicKey    string `json:"public_key"`
	Resolver     string `json:"resolver"`      // e.g. "8.8.8.8:53" or "https://dns.google/dns-query"
	ResolverType string `json:"resolver_type"` // "udp", "doh", "dot"
	MTU          int    `json:"mtu,omitempty"`
}

type UDPCustomConfig struct {
	PortRange  string `json:"port_range,omitempty"` // e.g. "1-65535"
	Obfs       string `json:"obfs,omitempty"`
	UpMbps     int    `json:"up_mbps,omitempty"`
	DownMbps   int    `json:"down_mbps,omitempty"`
}

type WireGuardConfig struct {
	PrivateKey   string   `json:"private_key"`
	PeerPubKey   string   `json:"peer_public_key"`
	PresharedKey string   `json:"preshared_key,omitempty"`
	LocalAddress []string `json:"local_address"`
	Reserved     []uint8  `json:"reserved,omitempty"`
	MTU          int      `json:"mtu,omitempty"`
}

type Hysteria2Config struct {
	ObfsType     string `json:"obfs_type,omitempty"`
	ObfsPassword string `json:"obfs_password,omitempty"`
	UpMbps       int    `json:"up_mbps,omitempty"`
	DownMbps     int    `json:"down_mbps,omitempty"`
}

// RuntimeSettings controls local proxy ports, TUN adapter, DNS, and fast-connect behavior.
type RuntimeSettings struct {
	Mode              TunnelMode `json:"mode"`
	ListenAddr        string     `json:"listen_addr"`        // "127.0.0.1" or "0.0.0.0" for LAN share
	HTTPPort          int        `json:"http_port"`          // default 10809
	SOCKSPort         int        `json:"socks_port"`         // default 10808
	TUNName           string     `json:"tun_name"`           // default "V2connect-TUN"
	TUNMTU            int        `json:"tun_mtu"`            // default 1420
	EnableIPv6        bool       `json:"enable_ipv6"`        // false by default to avoid AAAA stalls
	RemoteDNS         string     `json:"remote_dns"`         // default "1.1.1.1"
	DirectDNS         string     `json:"direct_dns"`         // default "local"
	AsyncPingURL      string     `json:"async_ping_url"`     // default "https://cp.cloudflare.com/generate_204"
	BypassApps        []string   `json:"bypass_apps,omitempty"`
	ProxyApps         []string   `json:"proxy_apps,omitempty"`
	BypassLAN         bool       `json:"bypass_lan"`
	AutoReconnect     bool       `json:"auto_reconnect"`
	KillSwitch        bool       `json:"kill_switch"`
	ConnectTimeoutSec int        `json:"connect_timeout_sec"`
}

// DefaultRuntimeSettings returns NPV/DarkTunnel-style fast-connect defaults.
func DefaultRuntimeSettings() RuntimeSettings {
	return RuntimeSettings{
		Mode:              ModeSystemProxy,
		ListenAddr:        "127.0.0.1",
		HTTPPort:          10809,
		SOCKSPort:         10808,
		TUNName:           "V2connect-TUN",
		TUNMTU:            1420,
		EnableIPv6:        false, // Avoid local AAAA stall on IPv4-only links
		RemoteDNS:         "1.1.1.1",
		DirectDNS:         "local",
		AsyncPingURL:      "https://cp.cloudflare.com/generate_204",
		BypassLAN:         true,
		AutoReconnect:     true,
		KillSwitch:        false,
		ConnectTimeoutSec: 8,
	}
}

// EngineStatus describes the current runtime state returned to the native UI.
type EngineStatus struct {
	State          string     `json:"state"` // "disconnected", "connecting", "connected", "error"
	ActiveProfile  string     `json:"active_profile,omitempty"`
	Protocol       Protocol   `json:"protocol,omitempty"`
	Mode           TunnelMode `json:"mode,omitempty"`
	StartupMs      int64      `json:"startup_ms"`
	LastPingMs     int64      `json:"last_ping_ms"` // -1 = pending/failed, >=0 = verified ms
	ConnectedSince time.Time  `json:"connected_since,omitempty"`
	ErrorMessage   string     `json:"error_message,omitempty"`
	HTTPListen     string     `json:"http_listen,omitempty"`
	SOCKSListen    string     `json:"socks_listen,omitempty"`
	ReconnectCount int        `json:"reconnect_count"`
}

// TrafficStats tracks real-time throughput and cumulative volume.
type TrafficStats struct {
	UploadBytes     uint64 `json:"upload_bytes"`
	DownloadBytes   uint64 `json:"download_bytes"`
	UploadSpeedBps  uint64 `json:"upload_speed_bps"`
	DownloadSpeedBps uint64 `json:"download_speed_bps"`
	ActiveConns     int64  `json:"active_conns"`
}
