package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func newTestServer(t *testing.T, initial, password string) (*httptest.Server, string) {
	t.Helper()
	store := filepath.Join(t.TempDir(), "pad.txt")
	if initial != "" {
		if err := os.WriteFile(store, []byte(initial), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	p, err := newPad(store)
	if err != nil {
		t.Fatal(err)
	}
	fs, err := newFileStore(filepath.Join(t.TempDir(), "files"), 1<<20, 4<<20, 0)
	if err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(newHandler(p, fs, nil, password, nil, nil, 0))
	t.Cleanup(srv.Close)
	return srv, store
}

func do(t *testing.T, method, url, body string, hdr map[string]string) (*http.Response, map[string]string) {
	t.Helper()
	req, _ := http.NewRequest(method, url, strings.NewReader(body))
	for k, v := range hdr {
		req.Header.Set(k, v)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	out := map[string]string{}
	json.NewDecoder(res.Body).Decode(&out)
	return res, out
}

func TestGetAndConditionalGet(t *testing.T) {
	srv, _ := newTestServer(t, "hello", "")
	res, body := do(t, "GET", srv.URL+"/text", "", nil)
	if res.StatusCode != 200 || body["text"] != "hello" || body["v"] != revision("hello") {
		t.Fatalf("GET = %d %v", res.StatusCode, body)
	}
	if got := res.Header.Get("ETag"); got != `"`+revision("hello")+`"` {
		t.Fatalf("ETag = %q", got)
	}
	res, _ = do(t, "GET", srv.URL+"/text?since="+revision("hello"), "", nil)
	if res.StatusCode != http.StatusNoContent {
		t.Fatalf("unchanged since = %d, want 204", res.StatusCode)
	}
	res, _ = do(t, "GET", srv.URL+"/text?since=stale", "", nil)
	if res.StatusCode != 200 {
		t.Fatalf("stale since = %d, want 200", res.StatusCode)
	}
}

func TestSavePreconditions(t *testing.T) {
	srv, store := newTestServer(t, "base", "")
	base := revision("base")

	res, body := do(t, "POST", srv.URL+"/text", "first", map[string]string{"If-Match": `"` + base + `"`})
	if res.StatusCode != 200 || body["v"] != revision("first") {
		t.Fatalf("matching If-Match = %d %v", res.StatusCode, body)
	}

	// A second writer still on the old revision is rejected and gets the host copy.
	res, body = do(t, "POST", srv.URL+"/text", "second", map[string]string{"If-Match": `"` + base + `"`})
	if res.StatusCode != http.StatusPreconditionFailed || body["text"] != "first" || body["v"] != revision("first") {
		t.Fatalf("stale If-Match = %d %v", res.StatusCode, body)
	}

	// No If-Match keeps simple clients like curl working.
	res, _ = do(t, "POST", srv.URL+"/text", "from curl", nil)
	if res.StatusCode != 200 {
		t.Fatalf("unconditional POST = %d", res.StatusCode)
	}
	b, _ := os.ReadFile(store)
	if string(b) != "from curl" {
		t.Fatalf("store = %q", b)
	}
	if fi, _ := os.Stat(store); fi.Mode().Perm() != 0o600 {
		t.Fatalf("store mode = %v", fi.Mode().Perm())
	}
}

func TestRevisionStableAcrossRestart(t *testing.T) {
	store := filepath.Join(t.TempDir(), "pad.txt")
	p1, _ := newPad(store)
	s, _, _ := p1.save("kept", "")
	p2, _ := newPad(store)
	if p2.snapshot().V != s.V {
		t.Fatalf("revision changed across restart: %s vs %s", p2.snapshot().V, s.V)
	}
}

func TestLimitsRoutingAndAuth(t *testing.T) {
	srv, _ := newTestServer(t, "", "")
	res, _ := do(t, "POST", srv.URL+"/text", strings.Repeat("x", maxBody+1), nil)
	if res.StatusCode != http.StatusRequestEntityTooLarge {
		t.Fatalf("oversized = %d", res.StatusCode)
	}
	for path, want := range map[string]int{"/": 200, "/pad.js": 200, "/nope": 404} {
		if res, _ := do(t, "GET", srv.URL+path, "", nil); res.StatusCode != want {
			t.Errorf("GET %s = %d, want %d", path, res.StatusCode, want)
		}
	}
	if res, _ := do(t, "PUT", srv.URL+"/text", "", nil); res.StatusCode != http.StatusMethodNotAllowed {
		t.Errorf("PUT = %d", res.StatusCode)
	}

	auth, _ := newTestServer(t, "secret text", "pw")
	if res, _ := do(t, "GET", auth.URL+"/pad.js", "", nil); res.StatusCode != 401 {
		t.Errorf("no password = %d", res.StatusCode)
	}
	req, _ := http.NewRequest("GET", auth.URL+"/text", nil)
	req.SetBasicAuth("anyone", "pw")
	res, err := http.DefaultClient.Do(req)
	if err != nil || res.StatusCode != 200 {
		t.Errorf("right password = %v %v", res.StatusCode, err)
	}
}

func TestFavicon(t *testing.T) {
	srv, _ := newTestServer(t, "", "")
	for _, path := range []string{"/favicon.png", "/favicon.ico", "/apple-touch-icon.png"} {
		resp, err := http.Get(srv.URL + path)
		if err != nil {
			t.Fatal(err)
		}
		b, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		if resp.StatusCode != 200 || resp.Header.Get("Content-Type") != "image/png" || !bytes.HasPrefix(b, []byte("\x89PNG")) {
			t.Errorf("%s: %d %q", path, resp.StatusCode, resp.Header.Get("Content-Type"))
		}
	}
	resp, err := http.Get(srv.URL + "/")
	if err != nil {
		t.Fatal(err)
	}
	b, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if !strings.Contains(string(b), `rel="icon"`) {
		t.Error("page doesn't link the icon")
	}
}

func TestConfigReportsAutoRefresh(t *testing.T) {
	p, err := newPad(filepath.Join(t.TempDir(), "pad.txt"))
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		every time.Duration
		want  string
	}{{0, `"autoRefresh":0`}, {30 * time.Minute, `"autoRefresh":1800`}} {
		srv := httptest.NewServer(newHandler(p, nil, nil, "", nil, nil, c.every))
		res, err := http.Get(srv.URL + "/config")
		if err != nil {
			t.Fatal(err)
		}
		b, _ := io.ReadAll(res.Body)
		res.Body.Close()
		if !strings.Contains(string(b), c.want) {
			t.Errorf("config with %v: %s", c.every, b)
		}
		js, err := http.Get(srv.URL + "/refresh.js")
		if err != nil || js.StatusCode != http.StatusOK {
			t.Errorf("refresh.js: %v %v", err, js.StatusCode)
		}
		js.Body.Close()
		srv.Close()
	}
}
