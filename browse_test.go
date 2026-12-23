package main

import (
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// browseFixture builds:
//
//	shared/a.txt, shared/x:y.txt, shared/<img src=x onerror=alert(1)>.txt, shared/.secret
//	shared/sub/b.txt, shared/sub/.hidden
//	shared/link-in      -> sub/b.txt          (inside: allowed)
//	shared/link-out     -> ../outside.txt     (escapes: refused)
//	shared/dirlink-out  -> ..                 (escapes: refused)
func browseFixture(t *testing.T) string {
	t.Helper()
	base := t.TempDir()
	dir := filepath.Join(base, "shared")
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	must(os.MkdirAll(filepath.Join(dir, "sub"), 0o755))
	for name, body := range map[string]string{
		"a.txt": "alpha", "x:y.txt": "colon", "<img src=x onerror=alert(1)>.txt": "tag", ".secret": "hidden",
		"sub/b.txt": "beta", "sub/.hidden": "hidden too", "../outside.txt": "OUTSIDE",
	} {
		must(os.WriteFile(filepath.Join(dir, name), []byte(body), 0o644))
	}
	must(os.Symlink("sub/b.txt", filepath.Join(dir, "link-in")))
	must(os.Symlink("../outside.txt", filepath.Join(dir, "link-out")))
	must(os.Symlink("..", filepath.Join(dir, "dirlink-out")))
	return dir
}

func newBrowseServer(t *testing.T, dir string, showHidden bool, password string) *httptest.Server {
	t.Helper()
	p, _ := newPad(filepath.Join(t.TempDir(), "pad.txt"))
	fs, _ := newFileStore(filepath.Join(t.TempDir(), "files"), 100, 100, 0)
	var br *browser
	if dir != "" {
		var err error
		if br, err = newBrowser(dir, showHidden); err != nil {
			t.Fatal(err)
		}
	}
	srv := httptest.NewServer(newHandler(p, fs, br, password, nil, nil, 0))
	t.Cleanup(srv.Close)
	return srv
}

// get fetches without following redirects.
func get(t *testing.T, url string) (int, string, http.Header) {
	t.Helper()
	c := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	res, err := c.Get(url)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	b, _ := io.ReadAll(res.Body)
	return res.StatusCode, string(b), res.Header
}

func TestBrowseListing(t *testing.T) {
	srv := newBrowseServer(t, browseFixture(t), false, "")
	code, body, _ := get(t, srv.URL+"/browse/")
	if code != 200 {
		t.Fatalf("listing: %d", code)
	}
	for _, want := range []string{`href="./a.txt"`, `href="./sub/"`, `href="./link-in"`, `href="./x:y.txt"`,
		"&lt;img src=x onerror=alert(1)&gt;.txt", "1 hidden item not shown", "Back to pad"} {
		if !strings.Contains(body, want) {
			t.Errorf("listing missing %q", want)
		}
	}
	for _, bad := range []string{".secret", "link-out", "dirlink-out", "<img src", "OUTSIDE"} {
		if strings.Contains(body, bad) {
			t.Errorf("listing shows %q", bad)
		}
	}
	if strings.Index(body, "sub/") > strings.Index(body, "a.txt") {
		t.Error("folders should be listed first")
	}

	code, body, _ = get(t, srv.URL+"/browse/sub/")
	if code != 200 || !strings.Contains(body, `href="./b.txt"`) || strings.Contains(body, ".hidden") ||
		!strings.Contains(body, `<a href="/browse/sub/">sub</a>`) {
		t.Fatalf("sub listing: %d %s", code, body)
	}
	if code, _, h := get(t, srv.URL+"/browse/sub"); code != http.StatusMovedPermanently || h.Get("Location") != "/browse/sub/" {
		t.Fatalf("folder without slash: %d %q", code, h.Get("Location"))
	}
}

func TestBrowseDownloads(t *testing.T) {
	srv := newBrowseServer(t, browseFixture(t), false, "")
	code, body, h := get(t, srv.URL+"/browse/sub/b.txt")
	if code != 200 || body != "beta" || !strings.HasPrefix(h.Get("Content-Disposition"), "attachment;") ||
		h.Get("Content-Type") != "application/octet-stream" {
		t.Fatalf("download: %d %q %v", code, body, h)
	}
	if code, body, _ := get(t, srv.URL+"/browse/link-in"); code != 200 || body != "beta" {
		t.Fatalf("symlink inside the folder: %d %q", code, body)
	}
}

func TestBrowseStaysInsideTheFolder(t *testing.T) {
	srv := newBrowseServer(t, browseFixture(t), false, "")
	for _, p := range []string{
		"/browse/.secret", "/browse/sub/.hidden", // hidden: same rule as the listing
		"/browse/link-out", "/browse/dirlink-out/", "/browse/dirlink-out/outside.txt", // symlinks out
		"/browse/sub/..%2F..%2Foutside.txt", "/browse/%2E%2E/outside.txt", "/browse/sub%5C..%5C..%5Coutside.txt",
		"/browse/missing.txt",
	} {
		code, body, _ := get(t, srv.URL+p)
		if code == 200 || strings.Contains(body, "OUTSIDE") || strings.Contains(body, "hidden") {
			t.Errorf("%s: %d %q", p, code, body)
		}
	}
}

func TestBrowseIsReadOnly(t *testing.T) {
	dir := browseFixture(t)
	srv := newBrowseServer(t, dir, false, "")
	for _, m := range []string{"POST", "PUT", "DELETE", "PATCH"} {
		req, _ := http.NewRequest(m, srv.URL+"/browse/a.txt", strings.NewReader("overwritten"))
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		if res.StatusCode != http.StatusMethodNotAllowed {
			t.Errorf("%s: %d", m, res.StatusCode)
		}
	}
	if b, _ := os.ReadFile(filepath.Join(dir, "a.txt")); string(b) != "alpha" {
		t.Fatalf("file changed: %q", b)
	}
}

func TestBrowseHiddenOption(t *testing.T) {
	srv := newBrowseServer(t, browseFixture(t), true, "")
	if code, body, _ := get(t, srv.URL+"/browse/.secret"); code != 200 || body != "hidden" {
		t.Fatalf("hidden file with -browse-hidden: %d %q", code, body)
	}
	if code, _, _ := get(t, srv.URL+"/browse/link-out"); code == 200 {
		t.Fatal("showing hidden files must not loosen containment")
	}
}

func TestBrowseOffMeansGone(t *testing.T) {
	dir := browseFixture(t)
	srv := newBrowseServer(t, "", false, "")
	for _, p := range []string{"/browse/", "/browse/a.txt", "/browse/sub/b.txt"} {
		if code, _, _ := get(t, srv.URL+p); code != http.StatusNotFound {
			t.Errorf("%s with browsing off: %d", p, code)
		}
	}
	if _, body, _ := get(t, srv.URL+"/config"); !strings.Contains(body, `"browse":null`) {
		t.Errorf("config: %s", body)
	}
	on := newBrowseServer(t, dir, false, "")
	if _, body, _ := get(t, on.URL+"/config"); !strings.Contains(body, `"browse":"shared"`) {
		t.Errorf("config: %s", body)
	}
}

func TestBrowseRequiresPassword(t *testing.T) {
	srv := newBrowseServer(t, browseFixture(t), false, "pw")
	for _, p := range []string{"/browse/", "/browse/a.txt", "/config"} {
		if code, _, _ := get(t, srv.URL+p); code != http.StatusUnauthorized {
			t.Errorf("%s without password: %d", p, code)
		}
	}
}

func TestBrowseNeedsAFolder(t *testing.T) {
	f := filepath.Join(t.TempDir(), "file.txt")
	os.WriteFile(f, []byte("x"), 0o644)
	if _, err := newBrowser(f, false); err == nil {
		t.Error("a file was accepted as the browse folder")
	}
	if _, err := newBrowser(filepath.Join(t.TempDir(), "missing"), false); err == nil {
		t.Error("a missing folder was accepted")
	}
}
