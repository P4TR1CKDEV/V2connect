//go:build windows

package sysproxy

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"syscall"

	"golang.org/x/sys/windows/registry"
)

const (
	internetSettingsKey       = `Software\Microsoft\Windows\CurrentVersion\Internet Settings`
	internetOptionSettingsChg = 39
	internetOptionRefresh     = 37
	defaultBypassList         = "localhost;127.*;10.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;192.168.*;<local>"
)

type proxyBackupSnapshot struct {
	Enable          uint64 `json:"enable"`
	Server          string `json:"server"`
	Override        string `json:"override"`
	ServerExisted   bool   `json:"server_existed"`
	OverrideExisted bool   `json:"override_existed"`
	SetByV2Connect  string `json:"set_by_v2connect"`
}

var (
	wininet                = syscall.NewLazyDLL("wininet.dll")
	procInternetSetOptionW = wininet.NewProc("InternetSetOptionW")
	mu                     sync.Mutex
	hasBackup              bool
	backupSnap             proxyBackupSnapshot
)

func backupFilePath() string {
	appData := os.Getenv("APPDATA")
	if appData == "" {
		appData = os.TempDir()
	}
	return filepath.Join(appData, "V2connect", "sysproxy_backup.json")
}

// RecoverStaleProxy checks if a previous V2connect session terminated unexpectedly
// (power loss, crash, or Task Manager kill) while Windows System Proxy was active,
// and cleanly restores the user's pre-connection proxy settings.
func RecoverStaleProxy() (bool, error) {
	mu.Lock()
	defer mu.Unlock()

	path := backupFilePath()
	raw, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			return false, nil
		}
		return false, err
	}

	var snap proxyBackupSnapshot
	if err := json.Unmarshal(raw, &snap); err != nil {
		_ = os.Remove(path)
		return false, nil
	}

	k, err := registry.OpenKey(registry.CURRENT_USER, internetSettingsKey, registry.QUERY_VALUE|registry.SET_VALUE)
	if err != nil {
		return false, err
	}
	defer k.Close()

	// Only restore if Windows proxy still points to what V2connect previously configured.
	curEnable, _, _ := k.GetIntegerValue("ProxyEnable")
	curServer, _, _ := k.GetStringValue("ProxyServer")
	if curEnable == 1 && (snap.SetByV2Connect == "" || curServer == snap.SetByV2Connect) {
		restoreSnapshot(k, snap)
		notifyWinINET()
		_ = os.Remove(path)
		return true, nil
	}

	_ = os.Remove(path)
	return false, nil
}

// Enable configures the Windows user WinINET system proxy (zero UAC required)
// and broadcasts a settings refresh so browsers pick it up immediately.
func Enable(httpAddr string, bypassLAN bool) error {
	mu.Lock()
	defer mu.Unlock()

	k, err := registry.OpenKey(registry.CURRENT_USER, internetSettingsKey, registry.QUERY_VALUE|registry.SET_VALUE)
	if err != nil {
		return fmt.Errorf("open Windows Internet Settings registry key: %w", err)
	}
	defer k.Close()

	if !hasBackup {
		snap := proxyBackupSnapshot{
			SetByV2Connect: httpAddr,
		}
		snap.Enable, _, _ = k.GetIntegerValue("ProxyEnable")
		if s, _, err := k.GetStringValue("ProxyServer"); err == nil {
			snap.Server = s
			snap.ServerExisted = true
		}
		if o, _, err := k.GetStringValue("ProxyOverride"); err == nil {
			snap.Override = o
			snap.OverrideExisted = true
		}
		backupSnap = snap
		hasBackup = true
		persistBackup(snap)
	} else {
		backupSnap.SetByV2Connect = httpAddr
		persistBackup(backupSnap)
	}

	if err := k.SetDWordValue("ProxyEnable", 1); err != nil {
		return fmt.Errorf("set ProxyEnable: %w", err)
	}
	if err := k.SetStringValue("ProxyServer", httpAddr); err != nil {
		return fmt.Errorf("set ProxyServer: %w", err)
	}
	if bypassLAN {
		_ = k.SetStringValue("ProxyOverride", defaultBypassList)
	}

	notifyWinINET()
	return nil
}

// Disable restores the Windows system proxy to the exact state captured before Enable.
func Disable() error {
	mu.Lock()
	defer mu.Unlock()

	k, err := registry.OpenKey(registry.CURRENT_USER, internetSettingsKey, registry.SET_VALUE)
	if err != nil {
		return fmt.Errorf("open Windows Internet Settings registry key: %w", err)
	}
	defer k.Close()

	if hasBackup {
		restoreSnapshot(k, backupSnap)
		hasBackup = false
	} else {
		_ = k.SetDWordValue("ProxyEnable", 0)
	}

	_ = os.Remove(backupFilePath())
	notifyWinINET()
	return nil
}

func restoreSnapshot(k registry.Key, snap proxyBackupSnapshot) {
	_ = k.SetDWordValue("ProxyEnable", uint32(snap.Enable))
	if snap.ServerExisted {
		_ = k.SetStringValue("ProxyServer", snap.Server)
	} else {
		_ = k.DeleteValue("ProxyServer")
	}
	if snap.OverrideExisted {
		_ = k.SetStringValue("ProxyOverride", snap.Override)
	} else {
		_ = k.DeleteValue("ProxyOverride")
	}
}

func persistBackup(snap proxyBackupSnapshot) {
	path := backupFilePath()
	_ = os.MkdirAll(filepath.Dir(path), 0o755)
	if raw, err := json.Marshal(snap); err == nil {
		_ = os.WriteFile(path, raw, 0o600)
	}
}

func notifyWinINET() {
	_, _, _ = procInternetSetOptionW.Call(0, internetOptionSettingsChg, 0, 0)
	_, _, _ = procInternetSetOptionW.Call(0, internetOptionRefresh, 0, 0)
}
