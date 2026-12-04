//go:build windows

package tools

import (
	"sort"
	"strings"
	"unsafe"

	"golang.org/x/sys/windows"
)

// ListRunningProcesses returns unique active Windows .exe process names
// for Per-App Split Tunneling selection.
func ListRunningProcesses() ([]string, error) {
	snap, err := windows.CreateToolhelp32Snapshot(windows.TH32CS_SNAPPROCESS, 0)
	if err != nil {
		return nil, err
	}
	defer windows.CloseHandle(snap)

	var entry windows.ProcessEntry32
	entry.Size = uint32(unsafe.Sizeof(entry))

	seen := make(map[string]struct{})
	if err := windows.Process32First(snap, &entry); err != nil {
		return nil, err
	}

	for {
		name := windows.UTF16ToString(entry.ExeFile[:])
		if name != "" && strings.HasSuffix(strings.ToLower(name), ".exe") {
			seen[name] = struct{}{}
		}
		if err := windows.Process32Next(snap, &entry); err != nil {
			break
		}
	}

	out := make([]string, 0, len(seen))
	for name := range seen {
		out = append(out, name)
	}
	sort.Slice(out, func(i, j int) bool {
		return strings.ToLower(out[i]) < strings.ToLower(out[j])
	})
	return out, nil
}
