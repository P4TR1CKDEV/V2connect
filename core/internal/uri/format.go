package uri

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/url"
	"strconv"

	"github.com/imran/v2connect/core/internal/config"
)

// Format serializes an unlocked config.Profile into a standard share URI
// (vless://, vmess://, trojan://, ss://, hy2://, or ssh://).
func Format(p config.Profile) (string, error) {
	if p.Address == "" || p.Port <= 0 {
		return "", errors.New("profile address and port are required to generate a share link")
	}
	hostPort := net.JoinHostPort(p.Address, strconv.Itoa(p.Port))
	frag := url.PathEscape(p.Name)

	switch p.Protocol {
	case config.ProtocolVLESS:
		q := url.Values{}
		q.Set("encryption", "none")
		if p.Flow != "" {
			q.Set("flow", p.Flow)
		}
		tr := string(p.Transport.Type)
		if tr == "" {
			tr = "tcp"
		}
		q.Set("type", tr)
		if p.Transport.Path != "" {
			q.Set("path", p.Transport.Path)
		}
		if p.Transport.Host != "" {
			q.Set("host", p.Transport.Host)
		}
		if p.Transport.ServiceName != "" {
			q.Set("serviceName", p.Transport.ServiceName)
		}
		if p.TLS.RealityPubKey != "" {
			q.Set("security", "reality")
			q.Set("pbk", p.TLS.RealityPubKey)
			if p.TLS.RealityShortID != "" {
				q.Set("sid", p.TLS.RealityShortID)
			}
		} else if p.TLS.Enabled {
			q.Set("security", "tls")
		} else {
			q.Set("security", "none")
		}
		if p.TLS.ServerName != "" {
			q.Set("sni", p.TLS.ServerName)
		}
		if p.TLS.Fingerprint != "" {
			q.Set("fp", p.TLS.Fingerprint)
		}
		if p.TLS.AllowInsecure {
			q.Set("allowInsecure", "1")
		}
		return fmt.Sprintf("vless://%s@%s?%s#%s", url.User(p.UUID).String(), hostPort, q.Encode(), frag), nil

	case config.ProtocolVMess:
		tr := string(p.Transport.Type)
		if tr == "" {
			tr = "tcp"
		}
		obj := map[string]any{
			"v":    "2",
			"ps":   p.Name,
			"add":  p.Address,
			"port": strconv.Itoa(p.Port),
			"id":   p.UUID,
			"aid":  strconv.Itoa(p.AlterID),
			"scy":  firstNonEmpty(p.Method, "auto"),
			"net":  tr,
			"type": "none",
			"host": p.Transport.Host,
			"path": p.Transport.Path,
			"tls":  func() string { if p.TLS.Enabled { return "tls" }; return "" }(),
			"sni":  p.TLS.ServerName,
			"fp":   p.TLS.Fingerprint,
		}
		raw, _ := json.Marshal(obj)
		return "vmess://" + base64.StdEncoding.EncodeToString(raw), nil

	case config.ProtocolTrojan:
		q := url.Values{}
		tr := string(p.Transport.Type)
		if tr == "" {
			tr = "tcp"
		}
		q.Set("type", tr)
		if p.TLS.Enabled {
			q.Set("security", "tls")
		} else {
			q.Set("security", "none")
		}
		if p.Transport.Path != "" {
			q.Set("path", p.Transport.Path)
		}
		if p.Transport.Host != "" {
			q.Set("host", p.Transport.Host)
		}
		if p.Transport.ServiceName != "" {
			q.Set("serviceName", p.Transport.ServiceName)
		}
		if p.TLS.ServerName != "" {
			q.Set("sni", p.TLS.ServerName)
		}
		if p.TLS.Fingerprint != "" {
			q.Set("fp", p.TLS.Fingerprint)
		}
		if p.TLS.AllowInsecure {
			q.Set("allowInsecure", "1")
		}
		return fmt.Sprintf("trojan://%s@%s?%s#%s", url.PathEscape(p.Password), hostPort, q.Encode(), frag), nil

	case config.ProtocolShadowsocks:
		method := firstNonEmpty(p.Method, "aes-256-gcm")
		userInfo := base64.RawURLEncoding.EncodeToString([]byte(method + ":" + p.Password))
		return fmt.Sprintf("ss://%s@%s#%s", userInfo, hostPort, frag), nil

	case config.ProtocolHysteria2:
		q := url.Values{}
		if p.TLS.ServerName != "" {
			q.Set("sni", p.TLS.ServerName)
		}
		if p.TLS.AllowInsecure {
			q.Set("insecure", "1")
		}
		if p.Hysteria2 != nil && p.Hysteria2.ObfsType != "" {
			q.Set("obfs", p.Hysteria2.ObfsType)
			q.Set("obfs-password", p.Hysteria2.ObfsPassword)
		}
		qs := ""
		if enc := q.Encode(); enc != "" {
			qs = "?" + enc
		}
		return fmt.Sprintf("hy2://%s@%s%s#%s", url.PathEscape(p.Password), hostPort, qs, frag), nil

	case config.ProtocolSSH:
		q := url.Values{}
		if p.Injection.Mode != "" {
			q.Set("mode", string(p.Injection.Mode))
		} else if p.Injection.ProxyType != "" && p.Injection.ProxyType != "none" {
			q.Set("mode", p.Injection.ProxyType)
		}
		if p.TLS.ServerName != "" {
			q.Set("sni", p.TLS.ServerName)
		}
		if p.Injection.Payload != "" {
			q.Set("payload", p.Injection.Payload)
		}
		if p.Injection.ProxyHost != "" && p.Injection.ProxyPort > 0 {
			q.Set("proxy", net.JoinHostPort(p.Injection.ProxyHost, strconv.Itoa(p.Injection.ProxyPort)))
		}
		qs := ""
		if enc := q.Encode(); enc != "" {
			qs = "?" + enc
		}
		user := url.UserPassword(p.Username, p.Password).String()
		return fmt.Sprintf("ssh://%s@%s%s#%s", user, hostPort, qs, frag), nil

	default:
		return "", fmt.Errorf("standard share link export is not defined for %s (use .vc export instead)", p.Protocol)
	}
}
