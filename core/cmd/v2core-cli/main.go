package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/imran/v2connect/core/internal/config"
	"github.com/imran/v2connect/core/internal/engine"
	"github.com/imran/v2connect/core/internal/singbox"
	"github.com/imran/v2connect/core/internal/tools"
	"github.com/imran/v2connect/core/internal/uri"
	"github.com/imran/v2connect/core/internal/vcconfig"
)

func main() {
	mode := flag.String("mode", "proxy_only", "tunnel mode: system_proxy | proxy_only | tun")
	httpPort := flag.Int("http-port", 10809, "local HTTP proxy port")
	socksPort := flag.Int("socks-port", 10808, "local SOCKS5 proxy port")
	showHWID := flag.Bool("hwid", false, "print device HWID and exit")
	vcPath := flag.String("vc", "", "optional path to a .vc config file to start")
	vcPass := flag.String("pass", "", "optional password for locked .vc file")
	uriLink := flag.String("uri", "", "optional share URI (vless://, vmess://, trojan://, ss://, hy2://, ssh://)")
	dnsttNS := flag.String("dnstt-ns", "", "DNSTT nameserver domain")
	dnsttKey := flag.String("dnstt-key", "", "DNSTT server hex public key")
	dnsttRes := flag.String("dnstt-res", "8.8.8.8:53", "DNSTT DNS resolver (UDP/DoH/DoT)")
	dnsttHost := flag.String("dnstt-host", "127.0.0.1", "DNSTT SSH host")
	dnsttUser := flag.String("dnstt-user", "", "DNSTT SSH username")
	dnsttPass := flag.String("dnstt-pass", "", "DNSTT SSH password")
	smoke := flag.Bool("smoke", false, "run startup + real HTTP 204 ping + tunneled IP Geo check and exit")
	printConfig := flag.Bool("print-config", false, "print generated sing-box JSON before starting")
	flag.Parse()

	if *showHWID {
		fmt.Println(vcconfig.DeviceHWID())
		return
	}

	eng := engine.New()
	settings := config.DefaultRuntimeSettings()
	settings.Mode = config.TunnelMode(*mode)
	settings.HTTPPort = *httpPort
	settings.SOCKSPort = *socksPort

	if *vcPath != "" {
		raw, err := os.ReadFile(*vcPath)
		if err != nil {
			fmt.Fprintf(os.Stderr, "read .vc file failed: %v\n", err)
			os.Exit(1)
		}
		hdr, err := eng.StartFromVC(raw, vcconfig.OpenOptions{Password: *vcPass}, settings)
		if err != nil {
			fmt.Fprintf(os.Stderr, "start .vc failed: %v\n", err)
			os.Exit(1)
		}
		fmt.Printf("Loaded .vc profile: %s (author: %s)\n", hdr.Name, hdr.Author)
	} else if *uriLink != "" {
		prof, err := uri.Parse(*uriLink)
		if err != nil {
			fmt.Fprintf(os.Stderr, "parse URI failed: %v\n", err)
			os.Exit(1)
		}
		pJSON, _ := json.MarshalIndent(prof, "", "  ")
		fmt.Printf("=== Parsed Profile ===\n%s\n", string(pJSON))
		if *printConfig && singbox.SupportsProtocol(prof.Protocol) {
			sbRaw, err := singbox.BuildConfigJSON(*prof, settings)
			if err == nil {
				fmt.Printf("=== Generated sing-box JSON ===\n%s\n", string(sbRaw))
			}
		}
		if err := eng.Start(*prof, settings); err != nil {
			fmt.Fprintf(os.Stderr, "start URI profile failed: %v\n", err)
			os.Exit(1)
		}
	} else if *dnsttNS != "" {
		prof := config.Profile{
			ID:       "dnstt-cli",
			Name:     "DNSTT Live Test",
			Protocol: config.ProtocolDNSTT,
			Address:  *dnsttHost,
			Port:     22,
			Username: *dnsttUser,
			Password: *dnsttPass,
			DNSTT: &config.DNSTTConfig{
				Nameserver:   *dnsttNS,
				PublicKey:    *dnsttKey,
				Resolver:     *dnsttRes,
				ResolverType: "udp",
			},
		}
		if err := eng.Start(prof, settings); err != nil {
			fmt.Fprintf(os.Stderr, "start DNSTT profile failed: %v\n", err)
			os.Exit(1)
		}
		if *smoke {
			fmt.Println("Waiting 8s for SlowDNS Noise_NK + SSH handshake...")
			time.Sleep(8 * time.Second)
		}
	} else {
		prof := config.Profile{
			ID:       "direct-smoke",
			Name:     "Direct Fast Smoke Test",
			Protocol: config.ProtocolDirect,
		}
		if err := eng.Start(prof, settings); err != nil {
			fmt.Fprintf(os.Stderr, "start engine failed: %v\n", err)
			os.Exit(1)
		}
	}

	st := eng.Status()
	statusBytes, _ := json.MarshalIndent(st, "", "  ")
	fmt.Printf("=== Engine Status ===\n%s\n", string(statusBytes))

	if *smoke {
		defer eng.Stop()
		ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
		defer cancel()

		fmt.Println("=== Running Real Tunnel HTTP 204 Ping (cp.cloudflare.com) ===")
		ms, err := eng.MeasurePing(ctx, "https://cp.cloudflare.com/generate_204")
		if err != nil {
			fmt.Printf("PING FAILED: %v\n", err)
		} else {
			fmt.Printf("PING OK: %d ms\n", ms)
		}

		fmt.Println("=== Checking Tunneled Public IP & Geo ===")
		geo, err := tools.LookupIPGeo(ctx, "", st.HTTPListen)
		if err != nil {
			fmt.Printf("IP GEO FAILED: %v\n", err)
		} else {
			gBytes, _ := json.MarshalIndent(geo, "", "  ")
			fmt.Printf("TUNNELED IP GEO:\n%s\n", string(gBytes))
		}

		fmt.Println("=== Core Logs ===")
		for _, entry := range eng.Logger().PollAfter(0) {
			fmt.Printf("[%s] [%s] [%s] %s\n", entry.Timestamp, entry.Level, entry.Tag, entry.Message)
		}
		return
	}

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, os.Interrupt, syscall.SIGTERM)

	go func() {
		var seq uint64
		for {
			for _, entry := range eng.Logger().PollAfter(seq) {
				fmt.Printf("[%s] [%s] [%s] %s\n", entry.Timestamp, entry.Level, entry.Tag, entry.Message)
				seq = entry.Seq
			}
			time.Sleep(200 * time.Millisecond)
		}
	}()

	<-sigCh
	eng.Stop()
}
