package uri

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"strconv"
	"strings"

	"github.com/imran/v2connect/core/internal/config"
)

// Parse converts a standard VPN/proxy share link (vless://, vmess://, trojan://,
// ss://, hy2://, hysteria2://, ssh://) into a unified config.Profile.
func Parse(raw string) (*config.Profile, error) {
	link := strings.TrimSpace(raw)
	if link == "" {
		return nil, errors.New("empty share link")
	}

	lower := strings.ToLower(link)
	switch {
	case strings.HasPrefix(lower, "vless://"):
		return parseVLESS(link)
	case strings.HasPrefix(lower, "vmess://"):
		return parseVMess(link)
	case strings.HasPrefix(lower, "trojan://"):
		return parseTrojan(link)
	case strings.HasPrefix(lower, "ss://"):
		return parseShadowsocks(link)
	case strings.HasPrefix(lower, "hy2://"), strings.HasPrefix(lower, "hysteria2://"):
		return parseHysteria2(link)
	case strings.HasPrefix(lower, "ssh://"):
		return parseSSH(link)
	default:
		return nil, errors.New("unsupported URI scheme (expected vless://, vmess://, trojan://, ss://, hy2://, or ssh://)")
	}
}

func parseVLESS(link string) (*config.Profile, error) {
	u, err := url.Parse(link)
	if err != nil {
		return nil, err
	}
	port, _ := strconv.Atoi(u.Port())
	if port <= 0 {
		port = 443
	}
	q := u.Query()
	name := decodeFragment(u.Fragment, fmt.Sprintf("VLESS %s", u.Hostname()))

	sec := strings.ToLower(q.Get("security"))
	tlsEnabled := sec == "tls" || sec == "reality"

	p := &config.Profile{
		ID:       fmt.Sprintf("vless-%s-%d", u.Hostname(), port),
		Name:     name,
		Protocol: config.ProtocolVLESS,
		Address:  u.Hostname(),
		Port:     port,
		UUID:     u.User.Username(),
		Flow:     q.Get("flow"),
		Transport: config.TransportConfig{
			Type:        config.TransportType(strings.ToLower(q.Get("type"))),
			Path:        q.Get("path"),
			Host:        q.Get("host"),
			ServiceName: q.Get("serviceName"),
		},
		TLS: config.TLSConfig{
			Enabled:        tlsEnabled,
			ServerName:     firstNonEmpty(q.Get("sni"), q.Get("host"), u.Hostname()),
			Fingerprint:    q.Get("fp"),
			AllowInsecure:  q.Get("allowInsecure") == "1" || q.Get("insecure") == "1",
			RealityPubKey:  q.Get("pbk"),
			RealityShortID: q.Get("sid"),
		},
	}
	if alpn := q.Get("alpn"); alpn != "" {
		p.TLS.ALPN = strings.Split(alpn, ",")
	}
	return p, nil
}

func parseVMess(link string) (*config.Profile, error) {
	b64 := strings.TrimSpace(link[len("vmess://"):])
	decoded, err := decodeFlexibleBase64(b64)
	if err != nil {
		return nil, fmt.Errorf("decode vmess base64: %w", err)
	}

	var obj map[string]any
	if err := json.Unmarshal(decoded, &obj); err != nil {
		return nil, fmt.Errorf("parse vmess json: %w", err)
	}

	str := func(k string) string {
		if v, ok := obj[k]; ok && v != nil {
			return fmt.Sprint(v)
		}
		return ""
	}
	port, _ := strconv.Atoi(str("port"))
	if port <= 0 {
		port = 443
	}
	aid, _ := strconv.Atoi(str("aid"))
	addr := str("add")
	name := firstNonEmpty(str("ps"), fmt.Sprintf("VMess %s", addr))
	tlsEnabled := strings.EqualFold(str("tls"), "tls")

	return &config.Profile{
		ID:       fmt.Sprintf("vmess-%s-%d", addr, port),
		Name:     name,
		Protocol: config.ProtocolVMess,
		Address:  addr,
		Port:     port,
		UUID:     str("id"),
		Method:   firstNonEmpty(str("scy"), "auto"),
		AlterID:  aid,
		Transport: config.TransportConfig{
			Type:        config.TransportType(strings.ToLower(str("net"))),
			Path:        str("path"),
			Host:        str("host"),
			ServiceName: str("path"),
		},
		TLS: config.TLSConfig{
			Enabled:       tlsEnabled,
			ServerName:    firstNonEmpty(str("sni"), str("host"), addr),
			Fingerprint:   str("fp"),
			AllowInsecure: true,
		},
	}, nil
}

func parseTrojan(link string) (*config.Profile, error) {
	u, err := url.Parse(link)
	if err != nil {
		return nil, err
	}
	port, _ := strconv.Atoi(u.Port())
	if port <= 0 {
		port = 443
	}
	q := u.Query()
	name := decodeFragment(u.Fragment, fmt.Sprintf("Trojan %s", u.Hostname()))

	sec := strings.ToLower(q.Get("security"))
	tlsEnabled := sec != "none"

	return &config.Profile{
		ID:       fmt.Sprintf("trojan-%s-%d", u.Hostname(), port),
		Name:     name,
		Protocol: config.ProtocolTrojan,
		Address:  u.Hostname(),
		Port:     port,
		Password: u.User.Username(),
		Transport: config.TransportConfig{
			Type:        config.TransportType(strings.ToLower(q.Get("type"))),
			Path:        q.Get("path"),
			Host:        q.Get("host"),
			ServiceName: q.Get("serviceName"),
		},
		TLS: config.TLSConfig{
			Enabled:       tlsEnabled,
			ServerName:    firstNonEmpty(q.Get("sni"), q.Get("peer"), u.Hostname()),
			Fingerprint:   q.Get("fp"),
			AllowInsecure: q.Get("allowInsecure") == "1" || q.Get("insecure") == "1",
		},
	}, nil
}

func parseShadowsocks(link string) (*config.Profile, error) {
	u, err := url.Parse(link)
	if err != nil {
		return nil, err
	}
	name := decodeFragment(u.Fragment, "Shadowsocks")

	var method, password, host string
	var port int

	if u.User != nil {
		userInfo := u.User.String()
		if decoded, err := decodeFlexibleBase64(userInfo); err == nil && strings.Contains(string(decoded), ":") {
			method, password, _ = strings.Cut(string(decoded), ":")
		} else {
			method = u.User.Username()
			password, _ = u.User.Password()
		}
		host = u.Hostname()
		port, _ = strconv.Atoi(u.Port())
	} else {
		// Legacy ss://base64(method:pass@host:port)
		raw := strings.TrimPrefix(link, "ss://")
		if idx := strings.Index(raw, "#"); idx >= 0 {
			raw = raw[:idx]
		}
		decoded, err := decodeFlexibleBase64(raw)
		if err != nil {
			return nil, fmt.Errorf("decode legacy ss:// URI: %w", err)
		}
		parsed, err := url.Parse("ss://" + string(decoded))
		if err != nil {
			return nil, err
		}
		method = parsed.User.Username()
		password, _ = parsed.User.Password()
		host = parsed.Hostname()
		port, _ = strconv.Atoi(parsed.Port())
	}

	if host == "" || port <= 0 {
		return nil, errors.New("invalid Shadowsocks host or port")
	}
	return &config.Profile{
		ID:       fmt.Sprintf("ss-%s-%d", host, port),
		Name:     name,
		Protocol: config.ProtocolShadowsocks,
		Address:  host,
		Port:     port,
		Method:   method,
		Password: password,
	}, nil
}

func parseHysteria2(link string) (*config.Profile, error) {
	u, err := url.Parse(link)
	if err != nil {
		return nil, err
	}
	port, _ := strconv.Atoi(u.Port())
	if port <= 0 {
		port = 443
	}
	q := u.Query()
	name := decodeFragment(u.Fragment, fmt.Sprintf("Hysteria2 %s", u.Hostname()))

	pass := u.User.Username()
	if p, ok := u.User.Password(); ok && p != "" {
		pass = pass + ":" + p
	}

	return &config.Profile{
		ID:       fmt.Sprintf("hy2-%s-%d", u.Hostname(), port),
		Name:     name,
		Protocol: config.ProtocolHysteria2,
		Address:  u.Hostname(),
		Port:     port,
		Password: pass,
		TLS: config.TLSConfig{
			Enabled:       true,
			ServerName:    firstNonEmpty(q.Get("sni"), u.Hostname()),
			AllowInsecure: q.Get("insecure") == "1",
		},
		Hysteria2: &config.Hysteria2Config{
			ObfsType:     q.Get("obfs"),
			ObfsPassword: q.Get("obfs-password"),
		},
	}, nil
}

func parseSSH(link string) (*config.Profile, error) {
	u, err := url.Parse(link)
	if err != nil {
		return nil, err
	}
	port, _ := strconv.Atoi(u.Port())
	if port <= 0 {
		port = 22
	}
	q := u.Query()
	pass, _ := u.User.Password()
	name := decodeFragment(u.Fragment, fmt.Sprintf("SSH %s", u.Hostname()))
	udpgw, _ := strconv.Atoi(q.Get("udpgw"))

	mode := strings.ToLower(q.Get("mode"))
	tlsEnabled := q.Get("tls") == "1" || mode == "ws_tls" || mode == "direct_sni" || mode == "payload_sni" || mode == "proxy_payload_sni" || (q.Get("sni") != "" && mode == "" && port == 443)

	return &config.Profile{
		ID:       fmt.Sprintf("ssh-%s-%d", u.Hostname(), port),
		Name:     name,
		Protocol: config.ProtocolSSH,
		Address:  u.Hostname(),
		Port:     port,
		Username: u.User.Username(),
		Password: pass,
		TLS: config.TLSConfig{
			Enabled:    tlsEnabled,
			ServerName: firstNonEmpty(q.Get("sni"), q.Get("host")),
		},
		Injection: config.InjectionConfig{
			Mode:    config.InjectionMode(mode),
			Payload: q.Get("payload"),
		},
		SSH: &config.SSHConfig{
			UDPGWPort: udpgw,
		},
	}, nil
}

func decodeFragment(frag, fallback string) string {
	if frag == "" {
		return fallback
	}
	if decoded, err := url.QueryUnescape(frag); err == nil && decoded != "" {
		return decoded
	}
	return frag
}

func firstNonEmpty(vals ...string) string {
	for _, v := range vals {
		if strings.TrimSpace(v) != "" {
			return strings.TrimSpace(v)
		}
	}
	return ""
}

func decodeFlexibleBase64(s string) ([]byte, error) {
	s = strings.TrimSpace(s)
	if b, err := base64.StdEncoding.DecodeString(s); err == nil {
		return b, nil
	}
	if b, err := base64.RawStdEncoding.DecodeString(s); err == nil {
		return b, nil
	}
	if b, err := base64.RawURLEncoding.DecodeString(s); err == nil {
		return b, nil
	}
	return base64.URLEncoding.DecodeString(s)
}
