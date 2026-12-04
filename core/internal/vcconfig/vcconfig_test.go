package vcconfig

import (
	"runtime"
	"testing"
	"time"

	"github.com/imran/v2connect/core/internal/config"
)

func TestExportInspectAndOpenVC(t *testing.T) {
	prof := config.Profile{
		ID:       "p-1",
		Name:     "SG-VLESS-Fast",
		Protocol: config.ProtocolVLESS,
		Address:  "sg1.example.com",
		Port:     443,
		UUID:     "11111111-2222-3333-4444-555555555555",
		TLS: config.TLSConfig{
			Enabled:    true,
			ServerName: "bug.cdn.test",
		},
	}

	raw, err := Export(prof, ExportOptions{
		Author:     "Imran",
		BannerNote: "Welcome to V2connect!",
		Password:   "s3cr3t!",
		Lock: LockPolicy{
			IsLocked:      true,
			AllowedOS:     []string{runtime.GOOS},
			AllowedHWIDs:  []string{DeviceHWID()},
			ExpiresAtUnix: time.Now().Add(24 * time.Hour).Unix(),
			AllowEditSNI:  true,
		},
	})
	if err != nil {
		t.Fatalf("Export failed: %v", err)
	}

	// Inspect without decrypting
	hdr, err := Inspect(raw)
	if err != nil {
		t.Fatalf("Inspect failed: %v", err)
	}
	if hdr.Name != "SG-VLESS-Fast" || hdr.Author != "Imran" || !hdr.Lock.RequirePassword {
		t.Fatalf("unexpected header: %+v", hdr)
	}

	// Wrong password must fail
	if _, _, err := Open(raw, OpenOptions{Password: "wrong"}); err == nil {
		t.Fatal("expected error with wrong password")
	}

	// Valid unlock + permitted SNI override + disallowed UUID override
	_, opened, err := Open(raw, OpenOptions{
		Password:     "s3cr3t!",
		OverrideSNI:  "custom.bug.host",
		OverrideUUID: "should-be-ignored",
	})
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}
	if opened.TLS.ServerName != "custom.bug.host" {
		t.Fatalf("expected SNI override to apply, got %q", opened.TLS.ServerName)
	}
	if opened.UUID != prof.UUID {
		t.Fatalf("locked UUID should not be overridden, got %q", opened.UUID)
	}

	// Expired config must fail
	if _, _, err := Open(raw, OpenOptions{
		Password: "s3cr3t!",
		Now:      time.Now().Add(48 * time.Hour),
	}); err == nil {
		t.Fatal("expected expired config error")
	}

	// URI round-trip
	uri := EncodeURI(raw)
	decoded, err := DecodeURI(uri)
	if err != nil || len(decoded) != len(raw) {
		t.Fatalf("URI round-trip failed: err=%v", err)
	}

	// Tampered header byte must break signature/AAD
	tampered := append([]byte{}, raw...)
	tampered[12] ^= 0xFF
	if _, _, err := Open(tampered, OpenOptions{Password: "s3cr3t!"}); err == nil {
		t.Fatal("expected error on tampered .vc file")
	}
}
