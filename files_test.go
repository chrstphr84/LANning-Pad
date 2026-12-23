package main

import (
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func newFileServer(t *testing.T, dir string, maxFile, maxTotal int64, password string) (*httptest.Server, *fileStore) {
	t.Helper()
	p, err := newPad(filepath.Join(t.TempDir(), "pad.txt"))
	if err != nil {
		t.Fatal(err)
	}
	fs, err := newFileStore(dir, maxFile, maxTotal, 0)
	if err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(newHandler(p, fs, nil, password, nil, nil, 0))
	t.Cleanup(srv.Close)
	return srv, fs
}

func upload(t *testing.T, base, name, body string) (int, sharedFile, string) {
	t.Helper()
	res, err := http.Post(base+"/files?name="+url.QueryEscape(name), "application/octet-stream", strings.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	b, _ := io.ReadAll(res.Body)
	var f sharedFile
	json.Unmarshal(b, &f)
	return res.StatusCode, f, string(b)
}

func listFiles(t *testing.T, base string) fileList {
	t.Helper()
	res, err := http.Get(base + "/files")
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	var l fileList
	json.NewDecoder(res.Body).Decode(&l)
	return l
}

func dirNames(t *testing.T, dir string) []string {
	t.Helper()
	es, _ := os.ReadDir(dir)
	var out []string
	for _, e := range es {
		out = append(out, e.Name())
	}
	return out
}

func TestFileRoundTrip(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "files")
	srv, _ := newFileServer(t, dir, 1<<20, 4<<20, "")

	code, f, _ := upload(t, srv.URL, "notes é.txt", "hello")
	if code != http.StatusCreated || f.Name != "notes é.txt" || f.Size != 5 || !idPattern.MatchString(f.ID) {
		t.Fatalf("upload: %d %+v", code, f)
	}
	l := listFiles(t, srv.URL)
	if len(l.Files) != 1 || l.Files[0].ID != f.ID || l.Available != 4<<20-5 || l.MaxFile != 1<<20 {
		t.Fatalf("list: %+v", l)
	}

	res, _ := http.Get(srv.URL + "/files?since=" + l.V)
	if res.StatusCode != http.StatusNoContent {
		t.Fatalf("unchanged list: want 204, got %d", res.StatusCode)
	}

	res, _ = http.Get(srv.URL + "/files/" + f.ID)
	body, _ := io.ReadAll(res.Body)
	res.Body.Close()
	cd := res.Header.Get("Content-Disposition")
	if string(body) != "hello" || !strings.HasPrefix(cd, "attachment;") || !strings.Contains(cd, "filename*=UTF-8''notes%20%C3%A9.txt") ||
		res.Header.Get("Content-Type") != "application/octet-stream" || res.Header.Get("X-Content-Type-Options") != "nosniff" {
		t.Fatalf("download: %q %v", body, res.Header)
	}

	req, _ := http.NewRequest(http.MethodDelete, srv.URL+"/files/"+f.ID, nil)
	res, _ = http.DefaultClient.Do(req)
	if res.StatusCode != http.StatusNoContent {
		t.Fatalf("delete: %d", res.StatusCode)
	}
	if res, _ = http.Get(srv.URL + "/files/" + f.ID); res.StatusCode != http.StatusNotFound {
		t.Fatalf("download after delete: %d", res.StatusCode)
	}
	if got := dirNames(t, dir); len(got) != 1 || got[0] != "index.json" {
		t.Fatalf("staging dir after delete: %v", got)
	}
	if l := listFiles(t, srv.URL); len(l.Files) != 0 || l.Available != 4<<20 {
		t.Fatalf("list after delete: %+v", l)
	}
}

func TestFileNamesNeverChoosePaths(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "files")
	srv, _ := newFileServer(t, dir, 1<<20, 4<<20, "")
	_, a, _ := upload(t, srv.URL, "same.txt", "one")
	_, b, _ := upload(t, srv.URL, "same.txt", "two")
	_, c, _ := upload(t, srv.URL, `..\..\evil/../../etc/passwd`, "x")
	_, d, _ := upload(t, srv.URL, "..", "y")
	_, e, _ := upload(t, srv.URL, "bad\x00\nname\".txt", "z")
	if a.ID == b.ID || a.Name != "same.txt" || b.Name != "same.txt" {
		t.Fatalf("duplicate names: %+v %+v", a, b)
	}
	if c.Name != "passwd" || d.Name != "file" || e.Name != `badname".txt` {
		t.Fatalf("cleaned names: %q %q %q", c.Name, d.Name, e.Name)
	}
	for _, n := range dirNames(t, dir) {
		if n != "index.json" && !idPattern.MatchString(n) {
			t.Fatalf("unexpected file in staging dir: %q", n)
		}
	}
	res, _ := http.Get(srv.URL + "/files/" + e.ID)
	res.Body.Close()
	if cd := res.Header.Get("Content-Disposition"); strings.ContainsAny(cd, "\n\x00") || strings.Count(cd, `"`) != 2 {
		t.Fatalf("header injection: %q", cd)
	}
	if res, _ := http.Get(srv.URL + "/files/..%2Findex.json"); res.StatusCode != http.StatusNotFound {
		t.Fatalf("traversal by id: %d", res.StatusCode)
	}
}

func TestFileLimits(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "files")
	srv, _ := newFileServer(t, dir, 10, 25, "")
	if code, _, body := upload(t, srv.URL, "big", strings.Repeat("x", 11)); code != http.StatusRequestEntityTooLarge || !strings.Contains(body, "per file") {
		t.Fatalf("oversized: %d %s", code, body)
	}
	upload(t, srv.URL, "a", strings.Repeat("x", 10))
	upload(t, srv.URL, "b", strings.Repeat("x", 10))
	if code, _, body := upload(t, srv.URL, "c", strings.Repeat("x", 10)); code != http.StatusInsufficientStorage || !strings.Contains(body, "in total") {
		t.Fatalf("over total: %d %s", code, body)
	}
	if code, _, _ := upload(t, srv.URL, "d", "12345"); code != http.StatusCreated {
		t.Fatalf("fits exactly: %d", code)
	}
	if n := len(dirNames(t, dir)); n != 4 {
		t.Fatalf("staging dir: want 3 files + index, got %d", n)
	}
}

func TestInterruptedUploadIsCleanedUp(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "files")
	srv, fs := newFileServer(t, dir, 1000, 1000, "")
	conn, err := net.Dial("tcp", strings.TrimPrefix(srv.URL, "http://"))
	if err != nil {
		t.Fatal(err)
	}
	fmt.Fprintf(conn, "POST /files?name=cut.bin HTTP/1.1\r\nHost: x\r\nContent-Length: 1000\r\n\r\n%s", strings.Repeat("x", 100))
	time.Sleep(100 * time.Millisecond)
	conn.Close()

	deadline := time.Now().Add(2 * time.Second)
	for {
		fs.mu.Lock()
		reserved := fs.reserved
		fs.mu.Unlock()
		if reserved == 0 || time.Now().After(deadline) {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if got := dirNames(t, dir); len(got) != 1 {
		t.Fatalf("partial upload left behind: %v", got)
	}
	if l := listFiles(t, srv.URL); len(l.Files) != 0 || l.Available != 1000 {
		t.Fatalf("after interrupted upload: %+v", l)
	}
	if code, _, _ := upload(t, srv.URL, "full", strings.Repeat("x", 1000)); code != http.StatusCreated {
		t.Fatalf("space not released: %d", code)
	}
}

func TestFilesSurviveRestartAndExpire(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "files")
	srv, _ := newFileServer(t, dir, 100, 100, "")
	_, f, _ := upload(t, srv.URL, "keep.txt", "kept")
	os.WriteFile(filepath.Join(dir, "deadbeef.part"), []byte("crash leftover"), 0o600)

	fs, err := newFileStore(dir, 100, 100, 0)
	if err != nil {
		t.Fatal(err)
	}
	if l := fs.list(); len(l.Files) != 1 || l.Files[0].ID != f.ID || l.Files[0].Name != "keep.txt" {
		t.Fatalf("after restart: %+v", l)
	}
	if _, err := os.Stat(filepath.Join(dir, "deadbeef.part")); !os.IsNotExist(err) {
		t.Fatal("leftover .part not removed at startup")
	}

	fs, _ = newFileStore(dir, 100, 100, time.Hour)
	fs.now = func() time.Time { return time.Now().Add(2 * time.Hour) }
	if l := fs.list(); len(l.Files) != 0 || l.Available != 100 {
		t.Fatalf("after expiry: %+v", l)
	}
	if _, err := os.Stat(filepath.Join(dir, f.ID)); !os.IsNotExist(err) {
		t.Fatal("expired file still on disk")
	}
}

func TestFilesRequirePassword(t *testing.T) {
	srv, _ := newFileServer(t, filepath.Join(t.TempDir(), "files"), 100, 100, "s3cret")
	for _, r := range []struct{ method, path string }{
		{"GET", "/files"}, {"POST", "/files?name=a"}, {"GET", "/files/" + strings.Repeat("a", 32)}, {"DELETE", "/files/" + strings.Repeat("a", 32)}, {"DELETE", "/files?all=1"},
	} {
		req, _ := http.NewRequest(r.method, srv.URL+r.path, strings.NewReader("x"))
		res, _ := http.DefaultClient.Do(req)
		if res.StatusCode != http.StatusUnauthorized {
			t.Errorf("%s %s without password: %d", r.method, r.path, res.StatusCode)
		}
	}
	req, _ := http.NewRequest("POST", srv.URL+"/files?name=a", strings.NewReader("x"))
	req.SetBasicAuth("", "s3cret")
	if res, _ := http.DefaultClient.Do(req); res.StatusCode != http.StatusCreated {
		t.Errorf("with password: %d", res.StatusCode)
	}
}

func TestDeleteManyFiles(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "files")
	srv, _ := newFileServer(t, dir, 1<<20, 4<<20, "")
	var ids []string
	for _, n := range []string{"a", "b", "c", "d"} {
		_, f, _ := upload(t, srv.URL, n+".txt", n+n)
		ids = append(ids, f.ID)
	}
	del := func(query string) int {
		req, _ := http.NewRequest(http.MethodDelete, srv.URL+"/files"+query, nil)
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		return res.StatusCode
	}

	if code := del(""); code != http.StatusBadRequest {
		t.Fatalf("no ids: want 400, got %d", code)
	}
	if l := listFiles(t, srv.URL); len(l.Files) != 4 {
		t.Fatalf("a bare DELETE must remove nothing: %+v", l)
	}
	if code := del("?id=" + ids[0] + "&id=" + ids[2] + "&id=" + strings.Repeat("f", 32)); code != http.StatusNoContent {
		t.Fatalf("selected: %d", code)
	}
	l := listFiles(t, srv.URL)
	if len(l.Files) != 2 || l.Files[0].ID != ids[1] || l.Files[1].ID != ids[3] || l.Available != 4<<20-4 {
		t.Fatalf("after removing selected: %+v", l)
	}
	if code := del("?all=1"); code != http.StatusNoContent {
		t.Fatalf("all: %d", code)
	}
	if l := listFiles(t, srv.URL); len(l.Files) != 0 || l.Available != 4<<20 {
		t.Fatalf("after removing all: %+v", l)
	}
	if got := dirNames(t, dir); len(got) != 1 || got[0] != "index.json" {
		t.Fatalf("staging dir after removing all: %v", got)
	}
}

func TestCleanNameStripsInvisibleFormatting(t *testing.T) {
	// U+202E flips the rest of the name, so "report\u202Etxt.exe" shows as "reportexe.txt".
	if got := cleanName("report\u202Etxt.exe"); got != "reporttxt.exe" {
		t.Fatalf("cleanName = %q", got)
	}
	if got := cleanName("a\u200Bb\uFEFF.txt"); got != "ab.txt" {
		t.Fatalf("cleanName = %q", got)
	}
}

func waitReleased(t *testing.T, fs *fileStore, within time.Duration) bool {
	t.Helper()
	deadline := time.Now().Add(within)
	for time.Now().Before(deadline) {
		fs.mu.Lock()
		reserved := fs.reserved
		fs.mu.Unlock()
		if reserved == 0 {
			return true
		}
		time.Sleep(10 * time.Millisecond)
	}
	return false
}

func TestStalledUploadTimesOut(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "files")
	srv, fs := newFileServer(t, dir, 1000, 1000, "")
	fs.uploadIdle = 200 * time.Millisecond
	conn, err := net.Dial("tcp", strings.TrimPrefix(srv.URL, "http://"))
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close() // stays open: the sender just stops sending
	fmt.Fprintf(conn, "POST /files?name=stall.bin HTTP/1.1\r\nHost: x\r\nContent-Length: 1000\r\n\r\n%s", strings.Repeat("x", 100))
	for start := time.Now(); ; time.Sleep(5 * time.Millisecond) {
		fs.mu.Lock()
		held := fs.reserved
		fs.mu.Unlock()
		if held == 1000 {
			break
		}
		if time.Since(start) > time.Second {
			t.Fatal("upload never started")
		}
	}

	if !waitReleased(t, fs, 2*time.Second) {
		t.Fatal("stalled upload still holds its space")
	}
	if got := dirNames(t, dir); len(got) != 1 {
		t.Fatalf("partial upload left behind: %v", got)
	}
	if code, _, _ := upload(t, srv.URL, "full", strings.Repeat("x", 1000)); code != http.StatusCreated {
		t.Fatalf("space not released: %d", code)
	}
}

func TestSlowSteadyUploadIsNotCutOff(t *testing.T) {
	srv, fs := newFileServer(t, filepath.Join(t.TempDir(), "files"), 1000, 1000, "")
	fs.uploadIdle = 150 * time.Millisecond
	pr, pw := io.Pipe()
	go func() {
		// 10 chunks 50ms apart: 500ms in all, well past the timeout, never idle for long.
		for range 10 {
			pw.Write([]byte(strings.Repeat("x", 10)))
			time.Sleep(50 * time.Millisecond)
		}
		pw.Close()
	}()
	req, _ := http.NewRequest("POST", srv.URL+"/files?name=slow.bin", pr)
	req.ContentLength = 100
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	if res.StatusCode != http.StatusCreated {
		t.Fatalf("slow upload: %d", res.StatusCode)
	}
	// The deadline must not carry over to the next request on the same connection.
	time.Sleep(200 * time.Millisecond)
	if l := listFiles(t, srv.URL); len(l.Files) != 1 {
		t.Fatalf("after slow upload: %+v", l)
	}
}
