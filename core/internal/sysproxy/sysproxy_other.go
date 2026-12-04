//go:build !windows && !linux

package sysproxy

// RecoverStaleProxy is a no-op on Android / macOS.
func RecoverStaleProxy() (bool, error) {
	return false, nil
}

// Enable is a no-op on Android (VpnService handles system traffic).
func Enable(_ string, _ bool) error {
	return nil
}

// Disable is a no-op on Android.
func Disable() error {
	return nil
}
