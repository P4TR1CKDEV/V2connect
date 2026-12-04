package vcconfig

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"runtime"
	"strings"
	"time"

	"golang.org/x/crypto/argon2"
	"golang.org/x/crypto/chacha20poly1305"

	"github.com/imran/v2connect/core/internal/config"
)

// MagicHeader identifies a V2connect (.vc) v1 binary configuration envelope.
var MagicHeader = [4]byte{'V', '2', 'C', 0x01}

// appMasterSecret mixes with per-file salt and optional user password / HWID.
// For production releases, inject a build-time key via -ldflags.
var appMasterSecret = []byte("v2connect-core-vault-v1-dev-secret-change-in-release")

// LockPolicy defines provider-controlled restrictions on a .vc config file.
type LockPolicy struct {
	IsLocked        bool     `json:"is_locked"`
	RequirePassword bool     `json:"require_password,omitempty"`
	AllowedHWIDs    []string `json:"allowed_hwids,omitempty"`
	AllowedOS       []string `json:"allowed_os,omitempty"` // e.g. ["windows","linux","android"]
	ExpiresAtUnix   int64    `json:"expires_at_unix,omitempty"`
	AllowEditAuth   bool     `json:"allow_edit_auth,omitempty"`   // Open SSH/V2Ray credentials
	AllowEditSNI    bool     `json:"allow_edit_sni,omitempty"`    // Open SNI / bug host
	BlockRooted     bool     `json:"block_rooted,omitempty"`      // Android anti-sniffing flag
}

// PublicHeader is stored unencrypted in the .vc envelope so the UI can show
// metadata and banner notices without exposing server or payload secrets.
type PublicHeader struct {
	FormatVersion int             `json:"format_version"`
	Name          string          `json:"name"`
	Author        string          `json:"author,omitempty"`
	BannerNote    string          `json:"banner_note,omitempty"`
	Protocol      config.Protocol `json:"protocol"`
	CreatedAtUnix int64           `json:"created_at_unix"`
	Lock          LockPolicy      `json:"lock"`
}

// Envelope wraps the parsed components of a .vc file.
type Envelope struct {
	Header     PublicHeader
	Salt       []byte
	Nonce      []byte
	Ciphertext []byte
	PublicKey  ed25519.PublicKey
	Signature  []byte
}

// ExportOptions configures how a Profile is sealed into a .vc file.
type ExportOptions struct {
	Author     string
	BannerNote string
	Password   string
	Lock       LockPolicy
}

// OpenOptions provides runtime unlock inputs when opening a .vc file.
type OpenOptions struct {
	Password     string
	OverrideUser string
	OverridePass string
	OverrideUUID string
	OverrideSNI  string
	Now          time.Time // Optional verified timestamp; defaults to time.Now()
}

// Export seals a Profile into the binary .vc format.
func Export(profile config.Profile, opts ExportOptions) ([]byte, error) {
	if profile.Name == "" {
		return nil, errors.New("profile name is required")
	}

	header := PublicHeader{
		FormatVersion: 1,
		Name:          profile.Name,
		Author:        opts.Author,
		BannerNote:    opts.BannerNote,
		Protocol:      profile.Protocol,
		CreatedAtUnix: time.Now().UTC().Unix(),
		Lock:          opts.Lock,
	}
	if opts.Password != "" {
		header.Lock.RequirePassword = true
	}

	headerBytes, err := json.Marshal(header)
	if err != nil {
		return nil, fmt.Errorf("marshal header: %w", err)
	}

	plainPayload, err := json.Marshal(profile)
	if err != nil {
		return nil, fmt.Errorf("marshal profile: %w", err)
	}

	salt := make([]byte, 16)
	if _, err := rand.Read(salt); err != nil {
		return nil, err
	}

	key := deriveKey(salt, opts.Password)
	aead, err := chacha20poly1305.NewX(key)
	if err != nil {
		return nil, err
	}

	nonce := make([]byte, aead.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return nil, err
	}

	// Bind the unencrypted header as AAD so tampering with expiry/HWID locks breaks AEAD auth.
	ciphertext := aead.Seal(nil, nonce, plainPayload, headerBytes)

	// Sign header + ciphertext with an ephemeral or embedded Ed25519 key for envelope integrity.
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return nil, err
	}
	signedBlob := buildSignBlob(headerBytes, salt, nonce, ciphertext)
	sig := ed25519.Sign(priv, signedBlob)

	var buf bytes.Buffer
	buf.Write(MagicHeader[:])
	_ = binary.Write(&buf, binary.BigEndian, uint32(len(headerBytes)))
	buf.Write(headerBytes)
	buf.Write(salt)                                                      // 16 bytes
	buf.Write(nonce)                                                     // 24 bytes (XChaCha20-Poly1305)
	_ = binary.Write(&buf, binary.BigEndian, uint32(len(ciphertext)))
	buf.Write(ciphertext)
	buf.Write(pub) // 32 bytes
	buf.Write(sig) // 64 bytes

	return buf.Bytes(), nil
}

// Inspect reads only the PublicHeader from a .vc file without decrypting secrets.
func Inspect(raw []byte) (*PublicHeader, error) {
	env, err := parseEnvelope(raw)
	if err != nil {
		return nil, err
	}
	return &env.Header, nil
}

// Open validates lock policy (OS, expiry, HWID, integrity) and decrypts a .vc file
// into a runnable Profile inside native Go memory.
func Open(raw []byte, opts OpenOptions) (*PublicHeader, *config.Profile, error) {
	env, err := parseEnvelope(raw)
	if err != nil {
		return nil, nil, err
	}

	now := opts.Now
	if now.IsZero() {
		now = time.Now().UTC()
	}

	// 1. Validate OS lock
	if len(env.Header.Lock.AllowedOS) > 0 {
		allowed := false
		for _, osName := range env.Header.Lock.AllowedOS {
			if strings.EqualFold(osName, runtime.GOOS) {
				allowed = true
				break
			}
		}
		if !allowed {
			return &env.Header, nil, fmt.Errorf("config is locked to %v and cannot run on %s", env.Header.Lock.AllowedOS, runtime.GOOS)
		}
	}

	// 2. Validate expiration
	if env.Header.Lock.ExpiresAtUnix > 0 && now.Unix() > env.Header.Lock.ExpiresAtUnix {
		exp := time.Unix(env.Header.Lock.ExpiresAtUnix, 0).UTC().Format("2006-01-02 15:04 UTC")
		return &env.Header, nil, fmt.Errorf("config expired on %s", exp)
	}

	// 3. Validate HWID binding
	if len(env.Header.Lock.AllowedHWIDs) > 0 {
		localHWID := DeviceHWID()
		matched := false
		for _, id := range env.Header.Lock.AllowedHWIDs {
			if strings.EqualFold(strings.TrimSpace(id), localHWID) {
				matched = true
				break
			}
		}
		if !matched {
			return &env.Header, nil, fmt.Errorf("config is HWID-locked (your HWID: %s)", localHWID)
		}
	}

	// 4. Require password if enabled
	if env.Header.Lock.RequirePassword && opts.Password == "" {
		return &env.Header, nil, errors.New("password required to unlock this .vc config")
	}

	// 5. Decrypt with AAD verification
	headerBytes, _ := extractRawHeaderBytes(raw)
	key := deriveKey(env.Salt, opts.Password)
	aead, err := chacha20poly1305.NewX(key)
	if err != nil {
		return &env.Header, nil, err
	}

	plain, err := aead.Open(nil, env.Nonce, env.Ciphertext, headerBytes)
	if err != nil {
		return &env.Header, nil, errors.New("failed to decrypt .vc config (wrong password or corrupted/tampered file)")
	}

	var profile config.Profile
	if err := json.Unmarshal(plain, &profile); err != nil {
		return &env.Header, nil, fmt.Errorf("decode decrypted profile: %w", err)
	}

	// 6. Apply permitted partial-lock overrides (e.g. open account or open SNI)
	if !env.Header.Lock.IsLocked || env.Header.Lock.AllowEditAuth {
		if opts.OverrideUser != "" {
			profile.Username = opts.OverrideUser
		}
		if opts.OverridePass != "" {
			profile.Password = opts.OverridePass
		}
		if opts.OverrideUUID != "" {
			profile.UUID = opts.OverrideUUID
		}
	}
	if !env.Header.Lock.IsLocked || env.Header.Lock.AllowEditSNI {
		if opts.OverrideSNI != "" {
			profile.TLS.ServerName = opts.OverrideSNI
		}
	}

	return &env.Header, &profile, nil
}

// EncodeURI encodes raw .vc bytes into a shareable vc:// URI string.
func EncodeURI(raw []byte) string {
	return "vc://" + base64.RawURLEncoding.EncodeToString(raw)
}

// DecodeURI decodes a vc:// URI back into raw .vc bytes.
func DecodeURI(uri string) ([]byte, error) {
	trimmed := strings.TrimSpace(uri)
	if !strings.HasPrefix(trimmed, "vc://") {
		return nil, errors.New("invalid vc:// URI prefix")
	}
	return base64.RawURLEncoding.DecodeString(strings.TrimPrefix(trimmed, "vc://"))
}

// DeviceHWID computes a stable, cross-platform hardware fingerprint for .vc HWID locks.
func DeviceHWID() string {
	h := sha256.New()
	_, _ = h.Write([]byte("v2connect-hwid-v1:"))
	_, _ = h.Write([]byte(runtime.GOOS + ":" + runtime.GOARCH + ":"))

	if host, err := os.Hostname(); err == nil {
		_, _ = h.Write([]byte(host + ":"))
	}

	if ifaces, err := net.Interfaces(); err == nil {
		for _, iface := range ifaces {
			if len(iface.HardwareAddr) > 0 && (iface.Flags&net.FlagLoopback) == 0 {
				_, _ = h.Write([]byte(iface.HardwareAddr.String()))
				break
			}
		}
	}

	sum := h.Sum(nil)
	rawHex := strings.ToUpper(hex.EncodeToString(sum[:8]))
	return fmt.Sprintf("V2C-%s-%s-%s-%s", rawHex[0:4], rawHex[4:8], rawHex[8:12], rawHex[12:16])
}

func deriveKey(salt []byte, password string) []byte {
	secret := append([]byte{}, appMasterSecret...)
	if password != "" {
		secret = append(secret, ':')
		secret = append(secret, []byte(password)...)
	}
	return argon2.IDKey(secret, salt, 2, 32*1024, 2, chacha20poly1305.KeySize)
}

func buildSignBlob(headerBytes, salt, nonce, ciphertext []byte) []byte {
	var b bytes.Buffer
	b.Write(MagicHeader[:])
	b.Write(headerBytes)
	b.Write(salt)
	b.Write(nonce)
	b.Write(ciphertext)
	return b.Bytes()
}

func extractRawHeaderBytes(raw []byte) ([]byte, error) {
	if len(raw) < 8 {
		return nil, errors.New("vc file too short")
	}
	hLen := binary.BigEndian.Uint32(raw[4:8])
	if int(8+hLen) > len(raw) {
		return nil, errors.New("invalid vc header length")
	}
	return raw[8 : 8+hLen], nil
}

func parseEnvelope(raw []byte) (*Envelope, error) {
	if len(raw) < 4+4+16+24+4+32+64 {
		return nil, errors.New("vc file truncated or invalid")
	}
	if !bytes.Equal(raw[:4], MagicHeader[:]) {
		return nil, errors.New("not a valid .vc file (bad magic header)")
	}

	offset := 4
	hLen := int(binary.BigEndian.Uint32(raw[offset : offset+4]))
	offset += 4
	if offset+hLen+16+24+4+32+64 > len(raw) {
		return nil, errors.New("vc header length exceeds file bounds")
	}
	headerBytes := raw[offset : offset+hLen]
	offset += hLen

	var header PublicHeader
	if err := json.Unmarshal(headerBytes, &header); err != nil {
		return nil, fmt.Errorf("invalid vc header json: %w", err)
	}

	salt := raw[offset : offset+16]
	offset += 16
	nonce := raw[offset : offset+24]
	offset += 24

	cLen := int(binary.BigEndian.Uint32(raw[offset : offset+4]))
	offset += 4
	if offset+cLen+32+64 != len(raw) {
		return nil, errors.New("vc ciphertext length mismatch")
	}
	ciphertext := raw[offset : offset+cLen]
	offset += cLen

	pub := ed25519.PublicKey(raw[offset : offset+32])
	offset += 32
	sig := raw[offset : offset+64]

	signedBlob := buildSignBlob(headerBytes, salt, nonce, ciphertext)
	if !ed25519.Verify(pub, signedBlob, sig) {
		return nil, errors.New("vc signature verification failed (file tampered)")
	}

	return &Envelope{
		Header:     header,
		Salt:       salt,
		Nonce:      nonce,
		Ciphertext: ciphertext,
		PublicKey:  pub,
		Signature:  sig,
	}, nil
}
