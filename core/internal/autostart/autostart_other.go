//go:build !windows

package autostart

// IsEnabled returns false on non-Windows targets (handled via systemd/autostart .desktop on Linux).
func IsEnabled() bool {
	return false
}

// SetEnabled is a no-op on non-Windows targets.
func SetEnabled(_ string, _ bool) error {
	return nil
}
