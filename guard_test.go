package main

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestHostListAllows(t *testing.T) {
	h, err := newHostList([]string{"mymac.tail1234.ts.net", "*.corp.example"})
	if err != nil {
		t.Fatal(err)
	}
	h.addMachineName("Studio.local")
	for host, want := range map[string]bool{
		"127.0.0.1:8001":              true,
		"192.168.1.20:8001":           true,
		"100.101.102.103:8001":        true, // Tailscale IP
		"[::1]:8001":                  true,
		"[fe80::1]:8001":              true,
		"localhost:8001":              true,
		"LOCALHOST":                   true,
		"app.localhost:8001":          true,
		"studio:8001":                 true,
		"studio.local:8001":           true,
		"studio.local.:8001":          true,
		"mymac.tail1234.ts.net:8001":  true,
		"MyMac.Tail1234.ts.net":       true,
		"pc.corp.example:8001":        true,
		"corp.example:8001":           false, // the wildcard covers names under it only
		"evil.example:8001":           false,
		"127.0.0.1.nip.io:8001":       false,
		"localhost.evil.example:8001": false,
		"other.tail1234.ts.net:8001":  false,
		"":                            false,
	} {
		if got := h.allows(host); got != want {
			t.Errorf("allows(%q) = %v, want %v", host, got, want)
		}
	}
}

func TestHostListEntries(t *testing.T) {
	for _, bad := range []string{"http://mymac", "my mac", "mymac:8001", "*.", "a..b", "*"} {
		_, err := newHostList([]string{bad})
		if bad == "*" {
			if err != nil {
				t.Errorf("%q: %v", bad, err)
			}
			continue
		}
		if err == nil {
			t.Errorf("%q was accepted", bad)
		}
	}
	h, _ := newHostList([]string{"*"})
	if !h.allows("anything.example") {
		t.Error(`"*" should allow every name`)
	}
	var f hostFlag
	f.Set("a.ts.net, b.ts.net")
	f.Set("c")
	if strings.Join(f, "|") != "a.ts.net|b.ts.net|c" {
		t.Errorf("hostFlag = %v", f)
	}
}

func newGuardedServer(t *testing.T) (*httptest.Server, string) {
	t.Helper()
	store := filepath.Join(t.TempDir(), "pad.txt")
	os.WriteFile(store, []byte("safe"), 0o600)
	p, err := newPad(store)
	if err != nil {
		t.Fatal(err)
	}
	fs, err := newFileStore(filepath.Join(t.TempDir(), "files"), 1<<20, 4<<20, 0)
	if err != nil {
		t.Fatal(err)
	}
	hosts, _ := newHostList(nil)
	srv := httptest.NewServer(guard(hosts, newHandler(p, fs, nil, "", nil, nil, 0)))
	t.Cleanup(srv.Close)
	return srv, store
}

func send(t *testing.T, method, url, host, body string, hdr map[string]string) int {
	t.Helper()
	req, _ := http.NewRequest(method, url, strings.NewReader(body))
	if host != "" {
		req.Host = host
	}
	for k, v := range hdr {
		req.Header.Set(k, v)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	return res.StatusCode
}

func TestGuardBlocksRebinding(t *testing.T) {
	srv, _ := newGuardedServer(t)
	if c := send(t, "GET", srv.URL+"/text", "attacker.example:8001", "", nil); c != http.StatusMisdirectedRequest {
		t.Fatalf("GET with a foreign Host = %d, want 421", c)
	}
	if c := send(t, "GET", srv.URL+"/text", "", "", nil); c != 200 {
		t.Fatalf("GET by IP = %d", c)
	}
	if c := send(t, "GET", srv.URL+"/", "localhost", "", nil); c != 200 {
		t.Fatalf("GET via localhost = %d", c)
	}
}

func TestGuardBlocksCrossSiteWrites(t *testing.T) {
	srv, store := newGuardedServer(t)
	cases := []struct {
		name   string
		method string
		path   string
		hdr    map[string]string
		want   int
	}{
		{"form post from another site", "POST", "/text", map[string]string{"Sec-Fetch-Site": "cross-site", "Content-Type": "text/plain"}, 403},
		{"no-cors fetch from another port", "POST", "/text", map[string]string{"Sec-Fetch-Site": "same-site"}, 403},
		{"old browser, other origin", "POST", "/text", map[string]string{"Origin": "http://attacker.example"}, 403},
		{"upload from another site", "POST", "/files?name=x", map[string]string{"Sec-Fetch-Site": "cross-site"}, 403},
		{"delete from another site", "DELETE", "/files", map[string]string{"Sec-Fetch-Site": "cross-site"}, 403},
		{"read from another site is still a read", "GET", "/text", map[string]string{"Sec-Fetch-Site": "cross-site"}, 200},
	}
	for _, c := range cases {
		if got := send(t, c.method, srv.URL+c.path, "", "pwned", c.hdr); got != c.want {
			t.Errorf("%s: %d, want %d", c.name, got, c.want)
		}
	}
	if b, _ := os.ReadFile(store); string(b) != "safe" {
		t.Fatalf("pad was changed to %q", b)
	}

	// The pad's own page (including one opened before this release) and curl still save.
	if c := send(t, "POST", srv.URL+"/text", "", "from page", map[string]string{"Sec-Fetch-Site": "same-origin"}); c != 200 {
		t.Fatalf("same-origin save = %d", c)
	}
	if c := send(t, "POST", srv.URL+"/text", "", "from curl", nil); c != 200 {
		t.Fatalf("curl save = %d", c)
	}
	if b, _ := os.ReadFile(store); string(b) != "from curl" {
		t.Fatalf("pad = %q", b)
	}
}
