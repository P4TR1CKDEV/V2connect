//go:build windows

package fileassoc

import (
	"fmt"
	"path/filepath"
	"syscall"

	"golang.org/x/sys/windows/registry"
)

const (
	progID          = "V2connect.ConfigFile"
	shcneAssocChg   = 0x08000000
	shcnfIDList     = 0x0000
)

var (
	shell32              = syscall.NewLazyDLL("shell32.dll")
	procSHChangeNotify   = shell32.NewProc("SHChangeNotify")
)

// RegisterVC associates .vc files with v2connect.exe in HKCU (no Administrator UAC needed)
// so double-clicking any .vc config file in Windows Explorer opens and imports it in V2connect.
func RegisterVC(exePath string) error {
	absExe, err := filepath.Abs(exePath)
	if err != nil {
		return err
	}

	// HKCU\Software\Classes\.vc -> V2connect.ConfigFile
	extKey, _, err := registry.CreateKey(registry.CURRENT_USER, `Software\Classes\.vc`, registry.SET_VALUE)
	if err != nil {
		return fmt.Errorf("register .vc extension: %w", err)
	}
	_ = extKey.SetStringValue("", progID)
	_ = extKey.Close()

	// HKCU\Software\Classes\V2connect.ConfigFile
	progKey, _, err := registry.CreateKey(registry.CURRENT_USER, `Software\Classes\`+progID, registry.SET_VALUE)
	if err != nil {
		return fmt.Errorf("register ProgID: %w", err)
	}
	_ = progKey.SetStringValue("", "V2connect Config File")
	_ = progKey.Close()

	// DefaultIcon
	iconKey, _, err := registry.CreateKey(registry.CURRENT_USER, `Software\Classes\`+progID+`\DefaultIcon`, registry.SET_VALUE)
	if err == nil {
		_ = iconKey.SetStringValue("", fmt.Sprintf(`"%s",0`, absExe))
		_ = iconKey.Close()
	}

	// shell\open\command -> "<v2connect.exe>" "%1"
	cmdKey, _, err := registry.CreateKey(registry.CURRENT_USER, `Software\Classes\`+progID+`\shell\open\command`, registry.SET_VALUE)
	if err != nil {
		return fmt.Errorf("register open command: %w", err)
	}
	_ = cmdKey.SetStringValue("", fmt.Sprintf(`"%s" "%%1"`, absExe))
	_ = cmdKey.Close()

	// Notify Windows Explorer to refresh .vc icons & file handlers immediately.
	_, _, _ = procSHChangeNotify.Call(shcneAssocChg, shcnfIDList, 0, 0)
	return nil
}
