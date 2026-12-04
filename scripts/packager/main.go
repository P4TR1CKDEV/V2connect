//go:build windows

package main

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	_ "embed"
	"encoding/hex"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"unsafe"
)

//go:embed payload.zip
var embeddedBundle []byte

func main() {
	sum := sha256.Sum256(embeddedBundle)
	tag := hex.EncodeToString(sum[:6])

	base := os.Getenv("LOCALAPPDATA")
	if base == "" {
		base = os.TempDir()
	}
	runtimeDir := filepath.Join(base, "V2connect", "runtime", tag)
	marker := filepath.Join(runtimeDir, ".ready")
	targetExe := filepath.Join(runtimeDir, "v2connect.exe")

	if _, err := os.Stat(marker); err != nil {
		// Remove any partial/failed previous extraction cleanly before unpacking.
		_ = os.RemoveAll(runtimeDir)
		if err := extractBundle(embeddedBundle, runtimeDir); err != nil {
			_ = os.RemoveAll(runtimeDir)
			showError("Failed to unpack V2connect runtime: " + err.Error())
			os.Exit(1)
		}
		_ = os.WriteFile(marker, []byte(tag), 0o644)
	}

	cmd := exec.Command(targetExe, os.Args[1:]...)
	cmd.Dir = runtimeDir
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: false}
	if err := cmd.Start(); err != nil {
		showError("Failed to launch V2connect: " + err.Error())
		os.Exit(1)
	}
}

func extractBundle(data []byte, destDir string) error {
	zr, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil {
		return err
	}
	if err := os.MkdirAll(destDir, 0o755); err != nil {
		return err
	}
	cleanDest := filepath.Clean(destDir) + string(os.PathSeparator)
	for _, f := range zr.File {
		// Normalize Windows backslash ZIP entries (e.g. from Compress-Archive) to forward slashes.
		norm := strings.ReplaceAll(f.Name, "\\", "/")
		isDir := f.FileInfo().IsDir() || strings.HasSuffix(norm, "/")
		rel := filepath.Clean(filepath.FromSlash(strings.TrimSuffix(norm, "/")))
		if rel == "." || rel == "" {
			continue
		}
		outPath := filepath.Join(destDir, rel)
		if !strings.HasPrefix(outPath, cleanDest) && outPath != filepath.Clean(destDir) {
			return fmt.Errorf("unsafe path in bundle: %s", f.Name)
		}
		if isDir {
			if err := os.MkdirAll(outPath, 0o755); err != nil {
				return err
			}
			continue
		}
		if err := os.MkdirAll(filepath.Dir(outPath), 0o755); err != nil {
			return err
		}
		rc, err := f.Open()
		if err != nil {
			return err
		}
		out, err := os.OpenFile(outPath, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o755)
		if err != nil {
			_ = rc.Close()
			return err
		}
		_, copyErr := io.Copy(out, rc)
		_ = out.Close()
		_ = rc.Close()
		if copyErr != nil {
			return copyErr
		}
	}
	return nil
}

func showError(msg string) {
	user32 := syscall.NewLazyDLL("user32.dll")
	msgBox := user32.NewProc("MessageBoxW")
	t, _ := syscall.UTF16PtrFromString("V2connect")
	b, _ := syscall.UTF16PtrFromString(msg)
	_, _, _ = msgBox.Call(0, uintptr(unsafe.Pointer(b)), uintptr(unsafe.Pointer(t)), 0x10)
}
