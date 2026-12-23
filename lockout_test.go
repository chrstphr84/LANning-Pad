package main

import (
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func lockedServer(t *testing.T, tries int) (http.Handler, *lockout) {
	t.Helper()
	store := filepath.Join(t.TempDir(), "pad.txt")
	os.WriteFile(store, []byte("secret text"), 0o600)
	p, err := newPad(store)
	if err != nil {
		t.Fatal(err)
	}
	lk := newLockout(tries)
	return newHandler(p, nil, nil, "right", nil, lk, 0), lk
}

// try sends GET /text from addr with the given password ("" = none).
func try(h http.Handler, addr, password string) int {
	req := httptest.NewRequest("GET", "/text", nil)
	req.RemoteAddr = addr
	if password != "" {
		req.SetBasicAuth("", password)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec.Code
}

func TestLockoutAfterDistinctWrongPasswords(t *testing.T) {
	h, lk := lockedServer(t, 3)
	var locked []string
	lk.onLock = func(ip string) { locked = append(locked, ip) }
	phone := "192.168.1.20:5000"

	if c := try(h, phone, ""); c != 401 {
		t.Fatalf("no password = %d, want the 401 prompt", c)
	}
	// The same wrong password over and over (a tab polling with an old password) is one guess.
	for range 20 {
		if c := try(h, phone, "old"); c != 401 {
			t.Fatalf("repeated old password = %d", c)
		}
	}
	if c := try(h, phone, "guess2"); c != 401 {
		t.Fatalf("second guess = %d", c)
	}
	if c := try(h, phone, "guess3"); c != 403 {
		t.Fatalf("third different guess = %d, want 403", c)
	}
	if len(locked) != 1 || locked[0] != "192.168.1.20" {
		t.Fatalf("onLock calls = %v", locked)
	}
	// Locked means locked, even with the right password.
	if c := try(h, phone, "right"); c != 403 {
		t.Fatalf("right password while locked = %d", c)
	}
	// Other devices aren't affected, and this Mac is never locked.
	if c := try(h, "192.168.1.30:5000", "right"); c != 200 {
		t.Fatalf("other device = %d", c)
	}
	for _, pw := range []string{"a", "b", "c", "d"} {
		try(h, "127.0.0.1:6000", pw)
	}
	if c := try(h, "127.0.0.1:6000", "right"); c != 200 {
		t.Fatalf("loopback = %d", c)
	}
	if got := lk.list(); len(got) != 1 {
		t.Fatalf("list = %v", got)
	}

	if got := lk.unlock("192.168.1.20"); len(got) != 1 {
		t.Fatalf("unlock = %v", got)
	}
	if c := try(h, phone, "right"); c != 200 {
		t.Fatalf("after unlock = %d", c)
	}
}

func TestLockoutSuccessResetsCount(t *testing.T) {
	h, lk := lockedServer(t, 2)
	ip := "10.0.0.5:1"
	try(h, ip, "typo")
	try(h, ip, "right")
	if c := try(h, ip, "typo2"); c != 401 {
		t.Fatalf("one wrong after a success = %d, want 401", c)
	}
	if len(lk.list()) != 0 {
		t.Fatal("locked too early")
	}
}

func TestLockoutOffAndUnlockAll(t *testing.T) {
	store := filepath.Join(t.TempDir(), "pad.txt")
	p, _ := newPad(store)
	h := newHandler(p, nil, nil, "right", nil, nil, 0)
	for i := range 50 {
		try(h, "10.0.0.9:1", strings.Repeat("x", i+1))
	}
	if c := try(h, "10.0.0.9:1", "right"); c != 200 {
		t.Fatalf("no limit set = %d", c)
	}

	h2, lk := lockedServer(t, 1)
	try(h2, "10.0.0.1:1", "a")
	try(h2, "[fe80::1%en0]:1", "a")
	if got := lk.unlock("all"); len(got) != 2 {
		t.Fatalf("unlock all = %v", got)
	}
}

func TestUnlockPrompt(t *testing.T) {
	_, lk := lockedServer(t, 1)
	lk.failed(mustIP("10.0.0.1"), "x")
	unlockPrompt(lk, strings.NewReader("locked\nunlock\n"))
	if len(lk.list()) != 0 {
		t.Fatal("plain unlock should unlock the only locked device")
	}
}

func mustIP(s string) netip.Addr {
	a, _ := remoteIP(s)
	return a
}
