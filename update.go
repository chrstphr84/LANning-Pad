package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"
)

const releasesAPI = "https://api.github.com/repos/chrstphr84/LANning-Pad/releases/latest"

// releaseKey checks SHA256SUMS.sig, which release/signsums writes with the private half.
// Changing it means existing copies refuse new releases until updated by hand.
var releaseKey = mustPublicKey("P+uebgzZ80DeRXM1mbFfuTsIsOyqwxaRW9qj/80p2vg=")

func mustPublicKey(b64 string) ed25519.PublicKey {
	b, err := base64.StdEncoding.DecodeString(b64)
	if err != nil || len(b) != ed25519.PublicKeySize {
		panic("bad release key")
	}
	return ed25519.PublicKey(b)
}

// signedChecksum verifies sig over sums with key, then returns the SHA-256 that sums lists for name.
func signedChecksum(key ed25519.PublicKey, sums, sig []byte, name string) ([]byte, error) {
	raw, err := base64.StdEncoding.DecodeString(strings.TrimSpace(string(sig)))
	if err != nil || !ed25519.Verify(key, sums, raw) {
		return nil, errors.New("the release's checksums aren't signed by LANning Pad's release key; nothing was installed")
	}
	for line := range strings.Lines(string(sums)) {
		f := strings.Fields(line)
		if len(f) == 2 && strings.TrimPrefix(f[1], "*") == name {
			sum, err := hex.DecodeString(f[0])
			if err != nil || len(sum) != sha256.Size {
				break
			}
			return sum, nil
		}
	}
	return nil, fmt.Errorf("the release's checksums don't list %s; nothing was installed", name)
}

type release struct {
	Tag     string `json:"tag_name"`
	HTMLURL string `json:"html_url"`
	Assets  []struct {
		Name string `json:"name"`
		URL  string `json:"browser_download_url"`
		Size int64  `json:"size"`
	} `json:"assets"`
}

// assetName is the release file holding the lanpad binary for this platform.
func assetName(goos, goarch string) string {
	switch goos {
	case "darwin":
		return "lanpad-macos" // universal: Apple silicon and Intel
	case "windows":
		return "lanpad-windows-" + goarch + ".exe"
	default:
		return "lanpad-" + goos + "-" + goarch
	}
}

// newerVersion reports whether release tag "v1.2.3" is newer than current "1.2.0".
// Anything unparsable counts as not newer, so a bad tag never triggers an update.
func newerVersion(tag, current string) bool {
	a, okA := parseVersion(tag)
	b, okB := parseVersion(current)
	if !okA || !okB {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return a[i] > b[i]
		}
	}
	return false
}

func parseVersion(v string) ([3]int, bool) {
	var out [3]int
	v = strings.TrimPrefix(strings.TrimSpace(v), "v")
	if i := strings.IndexAny(v, "-+"); i >= 0 {
		v = v[:i]
	}
	parts := strings.Split(v, ".")
	if len(parts) != 3 {
		return out, false
	}
	for i, p := range parts {
		n, err := strconv.Atoi(p)
		if err != nil || n < 0 {
			return out, false
		}
		out[i] = n
	}
	return out, true
}

// trustedDownload limits downloads to GitHub's own hosts, whatever the API response says.
func trustedDownload(raw string) bool {
	u, err := url.Parse(raw)
	if err != nil || u.Scheme != "https" {
		return false
	}
	h := u.Hostname()
	return h == "github.com" || strings.HasSuffix(h, ".githubusercontent.com")
}

type updater struct {
	api     string
	client  *http.Client
	current string
	exe     string // path of the binary to replace
	goos    string
	goarch  string
	out     io.Writer
	trusted func(string) bool
	key     ed25519.PublicKey
}

func newUpdater(out io.Writer) (*updater, error) {
	exe, err := os.Executable()
	if err != nil {
		return nil, err
	}
	if resolved, err := filepath.EvalSymlinks(exe); err == nil {
		exe = resolved
	}
	return &updater{
		api: releasesAPI, client: &http.Client{Timeout: 5 * time.Minute},
		current: version, exe: exe, goos: runtime.GOOS, goarch: runtime.GOARCH, out: out, trusted: trustedDownload,
		key: releaseKey,
	}, nil
}

func (u *updater) latest(ctx context.Context) (*release, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u.api, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("User-Agent", "lanpad/"+u.current)
	resp, err := u.client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("couldn't reach GitHub: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNotFound {
		return nil, errors.New("no releases have been published yet")
	}
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("GitHub answered %s", resp.Status)
	}
	var r release
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&r); err != nil {
		return nil, fmt.Errorf("couldn't read the release: %w", err)
	}
	return &r, nil
}

// run checks for a newer release and, unless checkOnly, replaces this binary with it.
func (u *updater) run(ctx context.Context, checkOnly bool) error {
	r, err := u.latest(ctx)
	if err != nil {
		return err
	}
	if !newerVersion(r.Tag, u.current) {
		fmt.Fprintf(u.out, "lanpad %s is up to date.\n", u.current)
		return nil
	}
	latest := strings.TrimPrefix(r.Tag, "v")
	if checkOnly {
		fmt.Fprintf(u.out, "lanpad %s is available (you have %s). Run lanpad -update to install it.\n%s\n", latest, u.current, r.HTMLURL)
		return nil
	}
	name := assetName(u.goos, u.goarch)
	assets := map[string]struct {
		url  string
		size int64
	}{}
	for _, a := range r.Assets {
		assets[a.Name] = struct {
			url  string
			size int64
		}{a.URL, a.Size}
	}
	bin, ok := assets[name]
	if !ok {
		return fmt.Errorf("release %s has no %s download; get it from %s", latest, name, r.HTMLURL)
	}
	sumsAsset, ok1 := assets["SHA256SUMS"]
	sigAsset, ok2 := assets["SHA256SUMS.sig"]
	if !ok1 || !ok2 {
		return fmt.Errorf("release %s isn't signed, so it can't be checked; nothing was installed. Get it from %s", latest, r.HTMLURL)
	}
	for _, src := range []string{bin.url, sumsAsset.url, sigAsset.url} {
		if !u.trusted(src) {
			return fmt.Errorf("refusing to download from %s", src)
		}
	}
	var sums, sig bytes.Buffer
	if err := u.download(ctx, sumsAsset.url, sumsAsset.size, &sums, 1<<20); err != nil {
		return err
	}
	if err := u.download(ctx, sigAsset.url, sigAsset.size, &sig, 4<<10); err != nil {
		return err
	}
	want, err := signedChecksum(u.key, sums.Bytes(), sig.Bytes(), name)
	if err != nil {
		return err
	}
	fmt.Fprintf(u.out, "Downloading lanpad %s…\n", latest)

	// Write next to the binary so the final rename stays on one filesystem.
	tmp, err := os.CreateTemp(filepath.Dir(u.exe), ".lanpad-update-*")
	if err != nil {
		return permissionHint(err, u.exe)
	}
	defer os.Remove(tmp.Name())
	h := sha256.New()
	if err := u.download(ctx, bin.url, bin.size, io.MultiWriter(tmp, h), 512<<20); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if !bytes.Equal(h.Sum(nil), want) {
		return fmt.Errorf("the download doesn't match the release's signed checksum; nothing was installed")
	}
	if err := os.Chmod(tmp.Name(), 0o755); err != nil {
		return err
	}
	if u.goos == "windows" {
		// A running .exe can't be replaced, but it can be renamed out of the way.
		old := u.exe + ".old"
		os.Remove(old)
		if err := os.Rename(u.exe, old); err != nil {
			return permissionHint(err, u.exe)
		}
	}
	if err := os.Rename(tmp.Name(), u.exe); err != nil {
		return permissionHint(err, u.exe)
	}
	fmt.Fprintf(u.out, "Updated %s from %s to %s.\n", u.exe, u.current, latest)
	return nil
}

func (u *updater) download(ctx context.Context, src string, size int64, dst io.Writer, limit int64) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, src, nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", "lanpad/"+u.current)
	resp, err := u.client.Do(req)
	if err != nil {
		return fmt.Errorf("download failed: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("download failed: %s", resp.Status)
	}
	n, err := io.Copy(dst, io.LimitReader(resp.Body, limit))
	if err != nil {
		return fmt.Errorf("download failed: %w", err)
	}
	if size > 0 && n != size {
		return fmt.Errorf("download was cut short (%d of %d bytes)", n, size)
	}
	return nil
}

func permissionHint(err error, exe string) error {
	if errors.Is(err, os.ErrPermission) {
		return fmt.Errorf("can't write to %s; run sudo lanpad -update", filepath.Dir(exe))
	}
	return err
}
