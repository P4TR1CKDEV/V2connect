//go:build linux

package sysproxy

import (
	"fmt"
	"net"
	"os/exec"
)

// RecoverStaleProxy is a no-op on Linux.
func RecoverStaleProxy() (bool, error) {
	return false, nil
}

// Enable sets the GNOME/Desktop system proxy via gsettings when available.
func Enable(httpAddr string, _ bool) error {
	host, port, err := net.SplitHostPort(httpAddr)
	if err != nil {
		return fmt.Errorf("invalid proxy addr %q: %w", httpAddr, err)
	}
	if _, err := exec.LookPath("gsettings"); err != nil {
		return nil // Non-GNOME headless/WM environment: keep local HTTP/SOCKS active without error.
	}
	cmds := [][]string{
		{"set", "org.gnome.system.proxy", "mode", "manual"},
		{"set", "org.gnome.system.proxy.http", "host", host},
		{"set", "org.gnome.system.proxy.http", "port", port},
		{"set", "org.gnome.system.proxy.https", "host", host},
		{"set", "org.gnome.system.proxy.https", "port", port},
	}
	for _, args := range cmds {
		_ = exec.Command("gsettings", args...).Run()
	}
	return nil
}

// Disable restores GNOME desktop proxy mode to none.
func Disable() error {
	if _, err := exec.LookPath("gsettings"); err != nil {
		return nil
	}
	_ = exec.Command("gsettings", "set", "org.gnome.system.proxy", "mode", "none").Run()
	return nil
}
