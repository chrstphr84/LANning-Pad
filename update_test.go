package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestNewerVersion(t *testing.T) {
	for _, c := range []struct {
		tag, cur string
		want     bool
	}{
		{"v0.10.0", "0.9.0", true},
		{"v0.9.1", "0.9.0", true},
		{"v1.0.0", "0.99.99", true},
		{"v0.9.0", "0.9.0", false},
		{"v0.8.9", "0.9.0", false},
		{"v0.10.0-beta", "0.9.0", true},
		{"nightly", "0.9.0", false},
		{"v0.10", "0.9.0", false},
		{"v0.10.0", "dev", false},
	} {
		if got := newerVersion(c.tag, c.cur); got != c.want {
			t.Errorf("newerVersion(%q, %q) = %v, want %v", c.tag, c.cur, got, c.want)
		}
	}
}

func TestAssetName(t *testing.T) {
	for goos, want := range map[string]string{
		"darwin": "lanpad-macos", "linux": "lanpad-linux-arm64", "windows": "lanpad-windows-arm64.exe",
	} {
		if got := assetName(goos, "arm64"); got != want {
			t.Errorf("assetName(%s) = %s, want %s", goos, got, want)
		}
	}
}

func TestTrustedDownload(t *testing.T) {
	for raw, want := range map[string]bool{
		"https://github.com/chrstphr84/LANning-Pad/releases/download/v1.0.0/lanpad-macos": true,
		"https://objects.githubusercontent.com/x":                                         true,
		"http://github.com/x":               false,
		"https://github.com.evil.example/x": false,
		"https://example.com/lanpad":        false,
	} {
		if got := trustedDownload(raw); got != want {
			t.Errorf("trustedDownload(%q) = %v, want %v", raw, got, want)
		}
	}
}

// fakeRelease serves a release API answer whose asset points at assetURL.
func fakeRelease(t *testing.T, tag, assetURL string, size int) *httptest.Server {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		json.NewEncoder(w).Encode(map[string]any{
			"tag_name": tag, "html_url": "https://github.com/chrstphr84/LANning-Pad/releases/tag/" + tag,
			"assets": []map[string]any{{"name": "lanpad-linux-amd64", "browser_download_url": assetURL, "size": size}},
		})
	}))
	t.Cleanup(srv.Close)
	return srv
}

var testKeyPub, testKey, _ = ed25519.GenerateKey(nil)

// signedRelease serves a release whose files (lanpad-linux-amd64, SHA256SUMS, SHA256SUMS.sig)
// come from a TLS server; edit changes them before they're served.
func signedRelease(t *testing.T, binary string, edit func(files map[string][]byte)) (api *httptest.Server, files *httptest.Server) {
	t.Helper()
	sum := sha256.Sum256([]byte(binary))
	sums := fmt.Sprintf("%s  lanpad-macos\n%s  lanpad-linux-amd64\n", strings.Repeat("0", 64), hex.EncodeToString(sum[:]))
	content := map[string][]byte{
		"lanpad-linux-amd64": []byte(binary),
		"SHA256SUMS":         []byte(sums),
		"SHA256SUMS.sig":     []byte(base64.StdEncoding.EncodeToString(ed25519.Sign(testKey, []byte(sums))) + "\n"),
	}
	if edit != nil {
		edit(content)
	}
	files = httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, ok := content[strings.TrimPrefix(r.URL.Path, "/")]
		if !ok {
			http.NotFound(w, r)
			return
		}
		w.Write(b)
	}))
	t.Cleanup(files.Close)
	var assets []map[string]any
	for name, b := range content {
		assets = append(assets, map[string]any{"name": name, "browser_download_url": files.URL + "/" + name, "size": len(b)})
	}
	api = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		json.NewEncoder(w).Encode(map[string]any{"tag_name": "v0.10.0", "html_url": "https://github.com/x", "assets": assets})
	}))
	t.Cleanup(api.Close)
	return api, files
}

func runSigned(t *testing.T, binary string, edit func(map[string][]byte)) (*updater, *bytes.Buffer, error) {
	t.Helper()
	api, files := signedRelease(t, binary, edit)
	u, out := testUpdater(t, api.URL)
	u.client = files.Client()
	u.trusted = func(string) bool { return true } // the test server isn't a GitHub host
	return u, out, u.run(context.Background(), false)
}

func testUpdater(t *testing.T, api string) (*updater, *bytes.Buffer) {
	exe := filepath.Join(t.TempDir(), "lanpad")
	os.WriteFile(exe, []byte("old binary"), 0o755)
	var out bytes.Buffer
	return &updater{api: api, client: http.DefaultClient, current: "0.9.0", exe: exe,
		goos: "linux", goarch: "amd64", out: &out, trusted: trustedDownload, key: testKeyPub}, &out
}

func TestUpdateUpToDate(t *testing.T) {
	api := fakeRelease(t, "v0.9.0", "https://github.com/x", 3)
	u, out := testUpdater(t, api.URL)
	if err := u.run(context.Background(), false); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(out.String(), "up to date") {
		t.Errorf("output %q", out)
	}
}

func TestUpdateCheckOnlyLeavesBinary(t *testing.T) {
	api := fakeRelease(t, "v0.10.0", "https://github.com/x", 3)
	u, out := testUpdater(t, api.URL)
	if err := u.run(context.Background(), true); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(out.String(), "0.10.0 is available") {
		t.Errorf("output %q", out)
	}
	if b, _ := os.ReadFile(u.exe); string(b) != "old binary" {
		t.Error("check-only changed the binary")
	}
}

func TestUpdateRefusesUntrustedHost(t *testing.T) {
	api, files := signedRelease(t, "evil", nil)
	u, _ := testUpdater(t, api.URL)
	u.client = files.Client() // trusted stays the real check: the test server isn't GitHub
	err := u.run(context.Background(), false)
	if err == nil || !strings.Contains(err.Error(), "refusing") {
		t.Fatalf("err = %v, want refusal", err)
	}
	if b, _ := os.ReadFile(u.exe); string(b) != "old binary" {
		t.Error("binary changed after a refused download")
	}
}

func TestUpdateReplacesBinary(t *testing.T) {
	u, out, err := runSigned(t, "new binary", nil)
	if err != nil {
		t.Fatal(err)
	}
	b, _ := os.ReadFile(u.exe)
	if string(b) != "new binary" {
		t.Errorf("binary = %q", b)
	}
	if fi, _ := os.Stat(u.exe); fi.Mode().Perm()&0o100 == 0 {
		t.Error("new binary isn't executable")
	}
	if !strings.Contains(out.String(), "from 0.9.0 to 0.10.0") {
		t.Errorf("output %q", out)
	}
	leftovers, _ := filepath.Glob(filepath.Join(filepath.Dir(u.exe), ".lanpad-update-*"))
	if len(leftovers) > 0 {
		t.Errorf("temp files left: %v", leftovers)
	}
}

func TestUpdateRefusesUnverifiedRelease(t *testing.T) {
	_, otherKey, _ := ed25519.GenerateKey(nil)
	cases := map[string]struct {
		edit func(map[string][]byte)
		want string
	}{
		"no signature": {func(f map[string][]byte) { delete(f, "SHA256SUMS.sig") }, "isn't signed"},
		"no checksums": {func(f map[string][]byte) { delete(f, "SHA256SUMS") }, "isn't signed"},
		"garbage sig":  {func(f map[string][]byte) { f["SHA256SUMS.sig"] = []byte("not base64!") }, "aren't signed"},
		"other key": {func(f map[string][]byte) {
			f["SHA256SUMS.sig"] = []byte(base64.StdEncoding.EncodeToString(ed25519.Sign(otherKey, f["SHA256SUMS"])))
		}, "aren't signed"},
		"sums edited after signing": {func(f map[string][]byte) {
			f["SHA256SUMS"] = bytes.Replace(f["SHA256SUMS"], []byte("0000"), []byte("1111"), 1)
		}, "aren't signed"},
		"binary swapped": {func(f map[string][]byte) { f["lanpad-linux-amd64"] = []byte("evil binary") }, "doesn't match"},
		"not listed": {func(f map[string][]byte) {
			sums := []byte(strings.Repeat("0", 64) + "  lanpad-macos\n")
			f["SHA256SUMS"] = sums
			f["SHA256SUMS.sig"] = []byte(base64.StdEncoding.EncodeToString(ed25519.Sign(testKey, sums)))
		}, "don't list"},
	}
	for name, c := range cases {
		t.Run(name, func(t *testing.T) {
			u, _, err := runSigned(t, "new binary", c.edit)
			if err == nil || !strings.Contains(err.Error(), c.want) {
				t.Fatalf("err = %v, want %q", err, c.want)
			}
			if b, _ := os.ReadFile(u.exe); string(b) != "old binary" {
				t.Error("binary replaced by an unverified download")
			}
			leftovers, _ := filepath.Glob(filepath.Join(filepath.Dir(u.exe), ".lanpad-update-*"))
			if len(leftovers) > 0 {
				t.Errorf("temp files left: %v", leftovers)
			}
		})
	}
}

func TestReleaseKeyIsValid(t *testing.T) {
	if len(releaseKey) != ed25519.PublicKeySize {
		t.Fatal("bad release key")
	}
}

func TestUpdateRejectsShortDownload(t *testing.T) {
	u, _, err := runSigned(t, "new binary", func(f map[string][]byte) { f["lanpad-linux-amd64"] = []byte("new") })
	// The size the API lists comes from the edited file, so this is caught by the checksum.
	if err == nil || !strings.Contains(err.Error(), "doesn't match") {
		t.Fatalf("err = %v", err)
	}
	if b, _ := os.ReadFile(u.exe); string(b) != "old binary" {
		t.Error("binary replaced by a partial download")
	}
}
