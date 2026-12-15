package main

import (
	"bytes"
	"context"
	"encoding/json"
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

func testUpdater(t *testing.T, api string) (*updater, *bytes.Buffer) {
	exe := filepath.Join(t.TempDir(), "lanpad")
	os.WriteFile(exe, []byte("old binary"), 0o755)
	var out bytes.Buffer
	return &updater{api: api, client: http.DefaultClient, current: "0.9.0", exe: exe,
		goos: "linux", goarch: "amd64", out: &out, trusted: trustedDownload}, &out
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
	bin := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.Write([]byte("evil")) }))
	defer bin.Close()
	api := fakeRelease(t, "v0.10.0", bin.URL+"/lanpad-linux-amd64", 4)
	u, _ := testUpdater(t, api.URL)
	err := u.run(context.Background(), false)
	if err == nil || !strings.Contains(err.Error(), "refusing") {
		t.Fatalf("err = %v, want refusal", err)
	}
	if b, _ := os.ReadFile(u.exe); string(b) != "old binary" {
		t.Error("binary changed after a refused download")
	}
}

func TestUpdateReplacesBinary(t *testing.T) {
	bin := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.Write([]byte("new binary")) }))
	defer bin.Close()
	api := fakeRelease(t, "v0.10.0", bin.URL+"/lanpad-linux-amd64", len("new binary"))
	u, out := testUpdater(t, api.URL)
	u.client = bin.Client()
	u.trusted = func(string) bool { return true } // the test server isn't a GitHub host
	if err := u.run(context.Background(), false); err != nil {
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

func TestUpdateRejectsShortDownload(t *testing.T) {
	bin := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.Write([]byte("partial")) }))
	defer bin.Close()
	api := fakeRelease(t, "v0.10.0", bin.URL+"/lanpad-linux-amd64", 1000)
	u, _ := testUpdater(t, api.URL)
	u.client = bin.Client()
	u.trusted = func(string) bool { return true }
	if err := u.run(context.Background(), false); err == nil || !strings.Contains(err.Error(), "cut short") {
		t.Fatalf("err = %v", err)
	}
	if b, _ := os.ReadFile(u.exe); string(b) != "old binary" {
		t.Error("binary replaced by a partial download")
	}
}
