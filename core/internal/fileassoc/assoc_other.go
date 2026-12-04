//go:build !windows

package fileassoc

func RegisterVC(exePath string) error {
	return nil
}
