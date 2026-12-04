//go:build windows

package autostart

import (
	"fmt"

	"golang.org/x/sys/windows/registry"
)

const (
	runKeyPath = `Software\Microsoft\Windows\CurrentVersion\Run`
	valueName  = "V2connect"
)

// IsEnabled checks whether V2connect is registered to launch on Windows sign-in.
func IsEnabled() bool {
	k, err := registry.OpenKey(registry.CURRENT_USER, runKeyPath, registry.QUERY_VALUE)
	if err != nil {
		return false
	}
	defer k.Close()
	val, _, err := k.GetStringValue(valueName)
	return err == nil && val != ""
}

// SetEnabled enables or disables zero-UAC Windows sign-in autostart (minimized to tray).
func SetEnabled(exePath string, enabled bool) error {
	k, err := registry.OpenKey(registry.CURRENT_USER, runKeyPath, registry.SET_VALUE)
	if err != nil {
		return fmt.Errorf("open Windows Run registry key: %w", err)
	}
	defer k.Close()

	if !enabled {
		err := k.DeleteValue(valueName)
		if err == registry.ErrNotExist {
			return nil
		}
		return err
	}
	if exePath == "" {
		return fmt.Errorf("executable path is required")
	}
	return k.SetStringValue(valueName, fmt.Sprintf(`"%s" --minimized`, exePath))
}
