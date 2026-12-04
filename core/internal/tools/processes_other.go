//go:build !windows

package tools

// ListRunningProcesses returns an empty list on non-Windows hosts (Phase 5 expands Linux/Android).
func ListRunningProcesses() ([]string, error) {
	return []string{}, nil
}
