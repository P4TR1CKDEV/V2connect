//go:build windows

package hotspot

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os/exec"
	"strings"
	"syscall"
	"time"
)

// Status describes the native Windows Mobile Hotspot state plus integrated proxy details.
type Status struct {
	Supported   bool   `json:"supported"`
	Active      bool   `json:"active"`
	State       string `json:"state"` // "On", "Off", "InTransition", "Unavailable"
	SSID        string `json:"ssid"`
	Passphrase  string `json:"passphrase"`
	Clients     int    `json:"clients"`
	MaxClients  int    `json:"max_clients"`
	GatewayIP   string `json:"gateway_ip"`
	HTTPPort    int    `json:"http_port"`
	SOCKSPort   int    `json:"socks_port"`
	ProxyShared bool   `json:"proxy_shared"`
}

type psHotspotResp struct {
	State      string `json:"state"`
	SSID       string `json:"ssid"`
	Passphrase string `json:"passphrase"`
	Clients    int    `json:"clients"`
	MaxClients int    `json:"max_clients"`
	Error      string `json:"error"`
}

const psWinRTHeader = `
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType=WindowsRuntime]
$null = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType=WindowsRuntime]
$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation` + "`" + `1'
})[0]
$asTaskAction = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction'
})[0]
function Await-Op($op, $resultType) {
  $t = $asTaskGeneric.MakeGenericMethod($resultType).Invoke($null, @($op))
  $t.Wait() | Out-Null
  return $t.Result
}
function Await-Action($act) {
  $t = $asTaskAction.Invoke($null, @($act))
  $t.Wait() | Out-Null
}
$profile = [Windows.Networking.Connectivity.NetworkInformation]::GetInternetConnectionProfile()
if ($null -eq $profile) {
  $profiles = [Windows.Networking.Connectivity.NetworkInformation]::GetConnectionProfiles()
  if ($profiles -and $profiles.Count -gt 0) { $profile = $profiles[0] }
}
if ($null -eq $profile) {
  [PSCustomObject]@{ error = 'No active Windows network adapter found to share' } | ConvertTo-Json -Compress
  exit 0
}
$mgr = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($profile)
`

func runHiddenPowerShell(ctx context.Context, script string) (psHotspotResp, error) {
	cmd := exec.CommandContext(ctx, "powershell.exe", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", script)
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr

	if err := cmd.Run(); err != nil {
		msg := strings.TrimSpace(stderr.String())
		if msg == "" {
			msg = strings.TrimSpace(stdout.String())
		}
		if msg == "" {
			msg = err.Error()
		}
		return psHotspotResp{}, fmt.Errorf("windows hotspot: %s", msg)
	}

	raw := strings.TrimSpace(stdout.String())
	// Find JSON object in output (in case PowerShell emitted warnings before it)
	if idx := strings.LastIndex(raw, "{"); idx >= 0 {
		raw = raw[idx:]
	}
	var resp psHotspotResp
	if err := json.Unmarshal([]byte(raw), &resp); err != nil {
		return psHotspotResp{}, fmt.Errorf("parse windows hotspot status: %w (%s)", err, raw)
	}
	if resp.Error != "" {
		return resp, errors.New(resp.Error)
	}
	return resp, nil
}

func psSingleQuote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", "''") + "'"
}

// GetStatus queries the native Windows 10/11 Mobile Hotspot state without requiring admin/UAC.
func GetStatus(ctx context.Context, httpPort, socksPort int, proxyShared bool) (Status, error) {
	script := psWinRTHeader + `
$cfg = $mgr.GetCurrentAccessPointConfiguration()
[PSCustomObject]@{
  state = $mgr.TetheringOperationalState.ToString()
  ssid = $cfg.Ssid
  passphrase = $cfg.Passphrase
  clients = [int]$mgr.ClientCount
  max_clients = [int]$mgr.MaxClientCount
} | ConvertTo-Json -Compress
`
	r, err := runHiddenPowerShell(ctx, script)
	if err != nil {
		return Status{
			Supported:   true,
			State:       "Unavailable",
			HTTPPort:    httpPort,
			SOCKSPort:   socksPort,
			ProxyShared: proxyShared,
		}, err
	}
	return buildStatus(r, httpPort, socksPort, proxyShared), nil
}

// Start configures SSID/passphrase (if given) and enables the native Windows Mobile Hotspot.
func Start(ctx context.Context, ssid, passphrase string, httpPort, socksPort int) (Status, error) {
	ssid = strings.TrimSpace(ssid)
	passphrase = strings.TrimSpace(passphrase)
	if passphrase != "" && len(passphrase) < 8 {
		return Status{Supported: true}, errors.New("hotspot password must be at least 8 characters")
	}

	var b strings.Builder
	b.WriteString(psWinRTHeader)
	if ssid != "" || passphrase != "" {
		b.WriteString("$cfg = $mgr.GetCurrentAccessPointConfiguration()\n")
		if ssid != "" {
			b.WriteString(fmt.Sprintf("$cfg.Ssid = %s\n", psSingleQuote(ssid)))
		}
		if passphrase != "" {
			b.WriteString(fmt.Sprintf("$cfg.Passphrase = %s\n", psSingleQuote(passphrase)))
		}
		b.WriteString("Await-Action ($mgr.ConfigureAccessPointAsync($cfg))\n")
	}
	b.WriteString(`
$res = Await-Op ($mgr.StartTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult])
if ($res.Status.ToString() -ne 'Success') {
  [PSCustomObject]@{ error = "Hotspot failed to start: $($res.Status) $($res.AdditionalErrorMessage)" } | ConvertTo-Json -Compress
  exit 0
}
$cfg = $mgr.GetCurrentAccessPointConfiguration()
[PSCustomObject]@{
  state = $mgr.TetheringOperationalState.ToString()
  ssid = $cfg.Ssid
  passphrase = $cfg.Passphrase
  clients = [int]$mgr.ClientCount
  max_clients = [int]$mgr.MaxClientCount
} | ConvertTo-Json -Compress
`)

	r, err := runHiddenPowerShell(ctx, b.String())
	if err != nil {
		return Status{
			Supported: true,
			State:     "Off",
			HTTPPort:  httpPort,
			SOCKSPort: socksPort,
		}, err
	}

	// Give Windows ICS ~350ms to bind 192.168.137.1 if it just turned on
	time.Sleep(350 * time.Millisecond)
	return buildStatus(r, httpPort, socksPort, true), nil
}

// Stop disables the native Windows Mobile Hotspot cleanly.
func Stop(ctx context.Context, httpPort, socksPort int, proxyShared bool) (Status, error) {
	script := psWinRTHeader + `
$res = Await-Op ($mgr.StopTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult])
if ($res.Status.ToString() -ne 'Success') {
  [PSCustomObject]@{ error = "Hotspot failed to stop: $($res.Status) $($res.AdditionalErrorMessage)" } | ConvertTo-Json -Compress
  exit 0
}
$cfg = $mgr.GetCurrentAccessPointConfiguration()
[PSCustomObject]@{
  state = $mgr.TetheringOperationalState.ToString()
  ssid = $cfg.Ssid
  passphrase = $cfg.Passphrase
  clients = [int]$mgr.ClientCount
  max_clients = [int]$mgr.MaxClientCount
} | ConvertTo-Json -Compress
`
	r, err := runHiddenPowerShell(ctx, script)
	if err != nil {
		return Status{
			Supported:   true,
			HTTPPort:    httpPort,
			SOCKSPort:   socksPort,
			ProxyShared: proxyShared,
		}, err
	}
	return buildStatus(r, httpPort, socksPort, proxyShared), nil
}

func buildStatus(r psHotspotResp, httpPort, socksPort int, proxyShared bool) Status {
	active := strings.EqualFold(r.State, "On")
	gw := detectHotspotGatewayIP(active)
	return Status{
		Supported:   true,
		Active:      active,
		State:       r.State,
		SSID:        r.SSID,
		Passphrase:  r.Passphrase,
		Clients:     r.Clients,
		MaxClients:  r.MaxClients,
		GatewayIP:   gw,
		HTTPPort:    httpPort,
		SOCKSPort:   socksPort,
		ProxyShared: proxyShared,
	}
}

func detectHotspotGatewayIP(active bool) string {
	ifaces, err := net.Interfaces()
	if err == nil {
		var fallback string
		for _, iface := range ifaces {
			if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
				continue
			}
			addrs, err := iface.Addrs()
			if err != nil {
				continue
			}
			for _, a := range addrs {
				ipNet, ok := a.(*net.IPNet)
				if !ok || ipNet.IP == nil {
					continue
				}
				v4 := ipNet.IP.To4()
				if v4 == nil || v4.IsLoopback() {
					continue
				}
				s := v4.String()
				// Windows Mobile Hotspot / ICS always assigns 192.168.137.1 on the virtual AP adapter.
				if strings.HasPrefix(s, "192.168.137.") {
					return s
				}
				if fallback == "" && !strings.HasPrefix(s, "169.254.") {
					fallback = s
				}
			}
		}
		if active {
			return "192.168.137.1"
		}
		if fallback != "" {
			return fallback
		}
	}
	return "192.168.137.1"
}
