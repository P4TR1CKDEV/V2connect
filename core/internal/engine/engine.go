package engine

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/imran/v2connect/core/internal/config"
	"github.com/imran/v2connect/core/internal/dnstt"
	"github.com/imran/v2connect/core/internal/payload"
	"github.com/imran/v2connect/core/internal/singbox"
	"github.com/imran/v2connect/core/internal/sshclient"
	"github.com/imran/v2connect/core/internal/sysproxy"
	"github.com/imran/v2connect/core/internal/tools"
	"github.com/imran/v2connect/core/internal/udpcustom"
	"github.com/imran/v2connect/core/internal/vcconfig"
)

// Engine orchestrates V2connect's unified in-memory multi-protocol core.
type Engine struct {
	mu            sync.RWMutex
	status        config.EngineStatus
	settings      config.RuntimeSettings
	logger        *RingLogger
	counter       *TrafficCounter
	localProxy    *LocalProxy
	sbInstance    *singbox.Instance
	cleanupFn     func()
	runCancel     context.CancelFunc
	sessionGen    uint64
	lastUpBytes   uint64
	lastDownBytes uint64
	upSpeedBps    atomic.Uint64
	downSpeedBps  atomic.Uint64
}

func New() *Engine {
	logger := NewRingLogger(1000)
	info := tools.GetSystemInfo()
	logger.Info("APP", "V2connect Core 0.6.0 | sing-box 1.14.7 | Native SSH + DNSTT + UDP Custom")
	logger.Info("SYS", "Running on %s (%s/%s)", info.Hostname, info.OS, info.Arch)
	if len(info.LocalIPs) > 0 {
		logger.Info("NET", "Active local IPv4: %v", info.LocalIPs)
	}
	if recovered, err := sysproxy.RecoverStaleProxy(); err != nil {
		logger.Warn("SYSPROXY", "Stale proxy check error: %v", err)
	} else if recovered {
		logger.Warn("SYSPROXY", "Recovered Windows System Proxy left active by an unexpected previous shutdown")
	}
	return &Engine{
		status: config.EngineStatus{
			State:      "disconnected",
			LastPingMs: -1,
		},
		settings: config.DefaultRuntimeSettings(),
		logger:   logger,
		counter:  &TrafficCounter{},
	}
}

func (e *Engine) singboxHooks() singbox.Hooks {
	return singbox.Hooks{
		// Keep sing-box internal per-connection logs silent; only track live byte counters.
		OnUpload: func(n int64) {
			if n > 0 {
				e.counter.UploadBytes.Add(uint64(n))
			}
		},
		OnDownload: func(n int64) {
			if n > 0 {
				e.counter.DownloadBytes.Add(uint64(n))
			}
		},
	}
}

func (e *Engine) Logger() *RingLogger { return e.logger }

// Start brings up the full multi-protocol tunnel optimistically (<200ms) and runs
// asynchronous connectivity verification in the background.
func (e *Engine) Start(profile config.Profile, settings config.RuntimeSettings) error {
	startTime := time.Now()

	e.mu.Lock()
	if e.status.State == "connected" || e.status.State == "connecting" {
		e.mu.Unlock()
		e.Stop()
		e.mu.Lock()
	}

	if settings.ListenAddr == "" {
		settings = config.DefaultRuntimeSettings()
	}
	if settings.HTTPPort == 0 {
		settings.HTTPPort = 10809
	}
	if settings.SOCKSPort == 0 {
		settings.SOCKSPort = 10808
	}
	if settings.ConnectTimeoutSec <= 0 {
		settings.ConnectTimeoutSec = 8
	}

	e.settings = settings
	e.status = config.EngineStatus{
		State:         "connecting",
		ActiveProfile: profile.Name,
		Protocol:      profile.Protocol,
		Mode:          settings.Mode,
		LastPingMs:    -1,
	}
	e.counter.UploadBytes.Store(0)
	e.counter.DownloadBytes.Store(0)
	e.lastUpBytes = 0
	e.lastDownBytes = 0
	e.upSpeedBps.Store(0)
	e.downSpeedBps.Store(0)
	e.logger.SetQuiet(false)

	e.logger.Info("CORE", "Connecting %q [%s]...", profile.Name, profile.Protocol)

	ctx, cancel := context.WithCancel(context.Background())
	httpListen := net.JoinHostPort(settings.ListenAddr, strconv.Itoa(settings.HTTPPort))
	socksListen := net.JoinHostPort(settings.ListenAddr, strconv.Itoa(settings.SOCKSPort))

	var lp *LocalProxy
	var sbInst *singbox.Instance
	var cleanupFn func()

	if singbox.SupportsProtocol(profile.Protocol) {
		// Path A: Native in-memory sing-box (VLESS/VMess/Trojan/SS/Hysteria2/WireGuard/SOCKS)
		rawJSON, err := singbox.BuildConfigJSON(profile, settings)
		if err != nil {
			cancel()
			e.failLocked(err)
			return err
		}
		sbInst, err = singbox.StartWithHooks(rawJSON, e.singboxHooks())
		if err != nil {
			cancel()
			e.failLocked(err)
			return err
		}
		if settings.Mode == config.ModeTUN && runtime.GOOS != "android" {
			e.logger.Info("TUN", "Native Wintun adapter %q active (MTU %d)", settings.TUNName, settings.TUNMTU)
		}
	} else {
		// Path B: Pure-Go NetMod / Bypass Protocols (Direct, HTTP Payload, SSH, DNSTT, UDP Custom)
		dialer, closer, err := e.buildCustomDialer(ctx, profile, settings)
		if err != nil {
			cancel()
			e.failLocked(err)
			return err
		}
		cleanupFn = closer

		lp, err = StartLocalProxy(ctx, httpListen, socksListen, dialer, e.counter, e.logger)
		if err != nil {
			if cleanupFn != nil {
				cleanupFn()
			}
			cancel()
			e.failLocked(err)
			return err
		}
		httpListen = lp.HTTPAddr()
		socksListen = lp.SOCKSAddr()

		// Bridge full Windows/Linux TUN directly to our in-memory local SOCKS5 listener.
		// On Android, V2ConnectVpnService handles device routing without root /dev/net/tun.
		if settings.Mode == config.ModeTUN && runtime.GOOS != "android" {
			sh, sp, err := singbox.ParseHostPort(socksListen)
			if err == nil {
				if sh == "0.0.0.0" {
					sh = "127.0.0.1"
				}
				tunJSON, bErr := singbox.BuildTUNBridgeJSON(sh, sp, settings)
				if bErr == nil {
					inst, sErr := singbox.StartWithHooks(tunJSON, singbox.Hooks{})
					if sErr != nil {
						e.logger.Warn("TUN", "Wintun TUN startup failed (run as Administrator for TUN): %v", sErr)
					} else {
						sbInst = inst
						e.logger.Info("TUN", "Native Wintun bridge %q active -> %s", settings.TUNName, socksListen)
					}
				}
			}
		}
	}

	// Activate OS System Proxy if requested (Windows WinINET / Linux gsettings; no-op on Android).
	if settings.Mode == config.ModeSystemProxy {
		if err := sysproxy.Enable(httpListen, settings.BypassLAN); err != nil {
			if sbInst != nil {
				_ = sbInst.Close()
			}
			if lp != nil {
				lp.Close()
			}
			if cleanupFn != nil {
				cleanupFn()
			}
			cancel()
			e.failLocked(err)
			return err
		}
		if runtime.GOOS == "windows" {
			displayAddr := httpListen
			if strings.HasPrefix(displayAddr, "0.0.0.0:") {
				ips := tools.LocalIPv4Addresses()
				if len(ips) > 0 {
					displayAddr = ips[0] + displayAddr[len("0.0.0.0"):]
				}
			}
			e.logger.Info("SYSPROXY", "Windows System Proxy enabled -> %s", displayAddr)
		} else if runtime.GOOS == "android" {
			e.logger.Info("VPN", "Android VPN active (port %d)", settings.HTTPPort)
		}
	}

	startupMs := time.Since(startTime).Milliseconds()
	e.sessionGen++
	gen := e.sessionGen
	e.localProxy = lp
	e.sbInstance = sbInst
	e.cleanupFn = cleanupFn
	e.runCancel = cancel
	e.status = config.EngineStatus{
		State:          "connected",
		ActiveProfile:  profile.Name,
		Protocol:       profile.Protocol,
		Mode:           settings.Mode,
		StartupMs:      startupMs,
		LastPingMs:     -1,
		ConnectedSince: time.Now().UTC(),
		HTTPListen:     httpListen,
		SOCKSListen:    socksListen,
	}
	e.mu.Unlock()

	go e.runSpeedTicker(ctx)
	go e.runAsyncPing(ctx, httpListen, settings.AsyncPingURL)
	if settings.AutoReconnect && profile.Protocol != config.ProtocolDirect {
		go e.runWatchdog(ctx, gen, profile, settings)
	}

	return nil
}

func (e *Engine) failLocked(err error) {
	e.status.State = "error"
	e.status.ErrorMessage = err.Error()
	e.logger.Error("CORE", "Startup failed: %v", err)
	e.mu.Unlock()
}

// StartFromVC decrypts a .vc file strictly inside native Go memory and starts it.
func (e *Engine) StartFromVC(rawVC []byte, openOpts vcconfig.OpenOptions, settings config.RuntimeSettings) (*vcconfig.PublicHeader, error) {
	header, profile, err := vcconfig.Open(rawVC, openOpts)
	if err != nil {
		e.logger.Error("VCCONFIG", "Cannot open .vc config: %v", err)
		return header, err
	}
	if header.BannerNote != "" {
		e.logger.Info("BANNER", "%s", header.BannerNote)
	}
	if err := e.Start(*profile, settings); err != nil {
		return header, err
	}
	return header, nil
}

// Stop tears down all active tunnels cleanly and restores Windows System Proxy settings.
func (e *Engine) Stop() {
	e.mu.Lock()
	e.sessionGen++
	mode := e.settings.Mode
	cancel := e.runCancel
	lp := e.localProxy
	sb := e.sbInstance
	cleanup := e.cleanupFn

	e.runCancel = nil
	e.localProxy = nil
	e.sbInstance = nil
	e.cleanupFn = nil
	e.status = config.EngineStatus{
		State:      "disconnected",
		LastPingMs: -1,
	}
	e.upSpeedBps.Store(0)
	e.downSpeedBps.Store(0)
	e.logger.SetQuiet(false)
	e.mu.Unlock()

	if mode == config.ModeSystemProxy {
		if err := sysproxy.Disable(); err != nil {
			e.logger.Warn("SYSPROXY", "Failed to restore system proxy: %v", err)
		}
	}
	if cancel != nil {
		cancel()
	}
	if sb != nil {
		_ = sb.Close()
	}
	if lp != nil {
		lp.Close()
	}
	if cleanup != nil {
		cleanup()
	}
	e.logger.ForceLog("INFO", "CORE", "Disconnected cleanly")
}

func (e *Engine) Status() config.EngineStatus {
	e.mu.RLock()
	defer e.mu.RUnlock()
	return e.status
}

func (e *Engine) Stats() config.TrafficStats {
	return config.TrafficStats{
		UploadBytes:      e.counter.UploadBytes.Load(),
		DownloadBytes:    e.counter.DownloadBytes.Load(),
		UploadSpeedBps:   e.upSpeedBps.Load(),
		DownloadSpeedBps: e.downSpeedBps.Load(),
		ActiveConns:      e.counter.ActiveConns.Load(),
	}
}

// MeasurePing sends a real HTTP 204 request through the active local proxy and returns latency in ms.
func (e *Engine) MeasurePing(ctx context.Context, probeURL string) (int64, error) {
	e.mu.RLock()
	httpAddr := e.status.HTTPListen
	state := e.status.State
	e.mu.RUnlock()

	if state != "connected" || httpAddr == "" {
		return -1, errors.New("engine is not connected")
	}
	if probeURL == "" {
		probeURL = "https://cp.cloudflare.com/generate_204"
	}

	proxyURL, _ := url.Parse("http://" + httpAddr)
	client := &http.Client{
		Transport: &http.Transport{
			Proxy: http.ProxyURL(proxyURL),
			DialContext: (&net.Dialer{
				Timeout: 5 * time.Second,
			}).DialContext,
		},
		Timeout: 6 * time.Second,
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, probeURL, nil)
	if err != nil {
		return -1, err
	}

	t0 := time.Now()
	resp, err := client.Do(req)
	if err != nil {
		return -1, err
	}
	_ = resp.Body.Close()
	ms := time.Since(t0).Milliseconds()

	e.mu.Lock()
	if e.status.State == "connected" {
		e.status.LastPingMs = ms
	}
	e.mu.Unlock()
	return ms, nil
}

func (e *Engine) runSpeedTicker(ctx context.Context) {
	ticker := time.NewTicker(time.Second)
	defer ticker.Stop()

	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			up := e.counter.UploadBytes.Load()
			down := e.counter.DownloadBytes.Load()

			e.mu.Lock()
			e.upSpeedBps.Store(up - e.lastUpBytes)
			e.downSpeedBps.Store(down - e.lastDownBytes)
			e.lastUpBytes = up
			e.lastDownBytes = down
			e.mu.Unlock()
		}
	}
}

func (e *Engine) runAsyncPing(ctx context.Context, _ string, probeURL string) {
	pingCtx, cancel := context.WithTimeout(ctx, 6*time.Second)
	defer cancel()

	ms, err := e.MeasurePing(pingCtx, probeURL)
	if err != nil {
		if ctx.Err() == nil {
			e.logger.Warn("CORE", "Server handshake/ping failed: %v", err)
		}
		return
	}
	e.logger.ForceLog("CONNECTED", "STATUS", "Config Connected (%d ms)", ms)
	// Stop emitting routine logs until disconnect or network cut.
	e.logger.SetQuiet(true)
}

func ipSnapshotKey() string {
	ips := tools.LocalIPv4Addresses()
	sort.Strings(ips)
	return strings.Join(ips, ",")
}

// runWatchdog monitors Windows network interface changes (Wi-Fi <-> Hotspot, sleep/wake)
// and dead tunnel sockets, refreshing sing-box or automatically reconnecting custom tunnels.
func (e *Engine) runWatchdog(ctx context.Context, gen uint64, profile config.Profile, settings config.RuntimeSettings) {
	netTicker := time.NewTicker(3 * time.Second)
	defer netTicker.Stop()

	lastIPs := ipSnapshotKey()
	ticksSinceHealth := 0
	consecutiveFails := 0
	backoff := 2 * time.Second

	for {
		select {
		case <-ctx.Done():
			return
		case <-netTicker.C:
			e.mu.RLock()
			stillActive := e.sessionGen == gen && e.status.State == "connected"
			sb := e.sbInstance
			e.mu.RUnlock()
			if !stillActive {
				return
			}

			// 1. Detect network interface / IPv4 change (Wi-Fi <-> Hotspot or wake from sleep)
			curIPs := ipSnapshotKey()
			if curIPs != "" && curIPs != lastIPs {
				lastIPs = curIPs
				e.logger.SetQuiet(false)
				e.logger.ForceLog("WARN", "WATCHDOG", "Network change detected — reconnecting...")
				if sb != nil && singbox.SupportsProtocol(profile.Protocol) {
					sb.ResetNetwork()
					go e.runAsyncPing(ctx, "", settings.AsyncPingURL)
				} else {
					e.triggerAutoReconnect(ctx, gen, profile, settings)
					return
				}
			}

			// 2. Periodic tunnel liveness probe for long-lived custom tunnels (every 24s)
			ticksSinceHealth++
			if ticksSinceHealth < 8 {
				continue
			}
			ticksSinceHealth = 0

			// Only probe if there is an active network interface
			if curIPs == "" {
				continue
			}
			// If traffic is actively flowing in the last tick, tunnel is alive — skip probe!
			if e.downSpeedBps.Load() > 0 || e.upSpeedBps.Load() > 0 {
				consecutiveFails = 0
				backoff = 2 * time.Second
				continue
			}

			pCtx, pCancel := context.WithTimeout(ctx, 5*time.Second)
			_, err := e.MeasurePing(pCtx, settings.AsyncPingURL)
			pCancel()
			if ctx.Err() != nil {
				return
			}
			if err == nil {
				consecutiveFails = 0
				backoff = 2 * time.Second
				continue
			}

			consecutiveFails++
			if consecutiveFails >= 2 {
				e.logger.SetQuiet(false)
				e.logger.ForceLog("WARN", "WATCHDOG", "Network cut / tunnel dropped — reconnecting in %s...", backoff)
				select {
				case <-ctx.Done():
					return
				case <-time.After(backoff):
				}
				if backoff < 15*time.Second {
					backoff *= 2
				}
				e.triggerAutoReconnect(ctx, gen, profile, settings)
				return
			}
		}
	}
}

func (e *Engine) triggerAutoReconnect(ctx context.Context, gen uint64, profile config.Profile, settings config.RuntimeSettings) {
	e.mu.Lock()
	if e.sessionGen != gen || ctx.Err() != nil {
		e.mu.Unlock()
		return
	}
	prevReconnects := e.status.ReconnectCount
	e.status.State = "reconnecting"
	e.mu.Unlock()

	if err := e.Start(profile, settings); err != nil {
		e.logger.Error("WATCHDOG", "Auto-reconnect failed: %v", err)
		return
	}
	e.mu.Lock()
	e.status.ReconnectCount = prevReconnects + 1
	e.logger.Info("WATCHDOG", "Auto-reconnected cleanly (count=%d)", e.status.ReconnectCount)
	e.mu.Unlock()
}

func (e *Engine) buildCustomDialer(
	ctx context.Context,
	profile config.Profile,
	settings config.RuntimeSettings,
) (DialFunc, func(), error) {
	network := "tcp4"
	if settings.EnableIPv6 {
		network = "tcp"
	}
	timeout := time.Duration(settings.ConnectTimeoutSec) * time.Second
	baseDialer := &net.Dialer{
		Timeout:   timeout,
		KeepAlive: 30 * time.Second,
	}

	switch profile.Protocol {
	case config.ProtocolDirect, "":
		return func(dctx context.Context, _, addr string) (net.Conn, error) {
			return baseDialer.DialContext(dctx, network, addr)
		}, nil, nil

	case config.ProtocolHTTP:
		if profile.Address == "" || profile.Port <= 0 {
			return nil, nil, errors.New("HTTP proxy address and port are required")
		}
		proxyAddr := net.JoinHostPort(profile.Address, strconv.Itoa(profile.Port))
		tmpl := profile.Injection.Payload
		if tmpl == "" {
			tmpl = "CONNECT [host_port] HTTP/1.1[crlf]Host: [host_port][crlf][crlf]"
		}
		rules := profile.Injection.ResponseReplace

		return func(dctx context.Context, _, addr string) (net.Conn, error) {
			rawConn, err := baseDialer.DialContext(dctx, network, proxyAddr)
			if err != nil {
				return nil, err
			}
			host, portStr, err := net.SplitHostPort(addr)
			if err != nil {
				_ = rawConn.Close()
				return nil, err
			}
			port, _ := strconv.Atoi(portStr)
			conn, res, err := payload.Inject(dctx, rawConn, tmpl, payload.Vars{
				TargetHost: host,
				TargetPort: port,
				SNI:        profile.TLS.ServerName,
			}, rules)
			if err != nil {
				_ = rawConn.Close()
				return nil, err
			}
			if res.StatusCode < 200 || res.StatusCode >= 300 {
				_ = conn.Close()
				return nil, fmt.Errorf("upstream proxy rejected payload: %s", res.RewrittenStatus)
			}
			return conn, nil
		}, nil, nil

	case config.ProtocolSSH:
		tun := sshclient.NewTunnel(profile, timeout, settings.EnableIPv6, e.logger.Log)
		// Kick off handshake asynchronously at t=0ms for instant optimistic startup.
		go func() {
			hCtx, cancel := context.WithTimeout(ctx, timeout)
			defer cancel()
			if err := tun.Connect(hCtx); err != nil && ctx.Err() == nil {
				e.logger.Error("SSH", "Initial SSH connect failed: %v", err)
			}
		}()
		return tun.DialContext, func() { _ = tun.Close() }, nil

	case config.ProtocolDNSTT:
		if profile.DNSTT == nil {
			return nil, nil, errors.New("DNSTT configuration (nameserver, public_key, resolver) is required")
		}
		dnsCli, err := dnstt.NewClient(*profile.DNSTT, e.logger.Log)
		if err != nil {
			return nil, nil, err
		}
		var sshTun *sshclient.Tunnel
		if profile.Username != "" {
			sshTun = sshclient.NewTunnel(profile, timeout*3, settings.EnableIPv6, e.logger.Log)
		}

		readyCh := make(chan struct{})
		var readyErr error

		go func() {
			defer close(readyCh)
			e.logger.Info("DNSTT", "Opening SlowDNS tunnel via %s (NS=%s)...", profile.DNSTT.Resolver, profile.DNSTT.Nameserver)
			hCtx, hCancel := context.WithTimeout(ctx, 20*time.Second)
			defer hCancel()
			if err := dnsCli.Connect(hCtx); err != nil {
				readyErr = err
				if ctx.Err() == nil {
					e.logger.Error("DNSTT", "SlowDNS handshake failed: %v", err)
				}
				return
			}
			e.logger.Info("DNSTT", "SlowDNS Noise_NK + SMUX session established!")
			if sshTun != nil {
				stream, err := dnsCli.OpenStream()
				if err != nil {
					readyErr = err
					e.logger.Error("DNSTT", "Failed to open stream for SSH: %v", err)
					return
				}
				if err := sshTun.ConnectOverConn(hCtx, stream); err != nil {
					readyErr = err
					if ctx.Err() == nil {
						e.logger.Error("SSH", "SSH over SlowDNS failed: %v", err)
					}
					return
				}
			}
		}()

		dial := func(dctx context.Context, netw, addr string) (net.Conn, error) {
			select {
			case <-readyCh:
				if readyErr != nil {
					return nil, readyErr
				}
			case <-dctx.Done():
				return nil, dctx.Err()
			}
			if sshTun != nil {
				return sshTun.DialContext(dctx, netw, addr)
			}
			return dnsCli.OpenStream()
		}
		closer := func() {
			if sshTun != nil {
				_ = sshTun.Close()
			}
			_ = dnsCli.Close()
		}
		return dial, closer, nil

	case config.ProtocolUDPCustom:
		cli, err := udpcustom.NewClient(profile)
		if err != nil {
			return nil, nil, err
		}
		go func() {
			e.logger.Info("UDPCUSTOM", "Dialing UDP Custom %s (port range %s)...", profile.Address, func() string {
				if profile.UDPCustom != nil && profile.UDPCustom.PortRange != "" {
					return profile.UDPCustom.PortRange
				}
				return strconv.Itoa(profile.Port)
			}())
			if err := cli.Connect(ctx); err != nil && ctx.Err() == nil {
				e.logger.Error("UDPCUSTOM", "UDP Custom connect failed: %v", err)
			} else if ctx.Err() == nil {
				e.logger.Info("UDPCUSTOM", "UDP Custom QUIC session established")
			}
		}()
		return cli.DialContext, func() { _ = cli.Close() }, nil

	default:
		return nil, nil, fmt.Errorf("unsupported protocol: %s", profile.Protocol)
	}
}
