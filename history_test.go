package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func testHistory(t *testing.T, maxLines int) *history {
	t.Helper()
	h, err := newHistory(filepath.Join(t.TempDir(), "history.txt"), maxLines, time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	clock := time.Date(2026, 12, 14, 10, 0, 0, 0, time.Local)
	h.now = func() time.Time { clock = clock.Add(time.Second); return clock }
	return h
}

func readHistory(t *testing.T, h *history) string {
	t.Helper()
	b, err := os.ReadFile(h.path)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func TestHistoryOffWhenZeroLines(t *testing.T) {
	h, err := newHistory(filepath.Join(t.TempDir(), "h.txt"), 0, time.Second)
	if err != nil || h != nil {
		t.Fatalf("got %v, %v; want nil, nil", h, err)
	}
	h.record("x") // nil history is a no-op
	if err := h.flush(); err != nil {
		t.Fatal(err)
	}
}

func TestHistoryRecordsSettledTextOnly(t *testing.T) {
	h := testHistory(t, 100)
	h.record("draft")
	h.record("final text\n")
	if err := h.flush(); err != nil {
		t.Fatal(err)
	}
	got := readHistory(t, h)
	want := "--- 2026-12-14 10:00:01 ---\nfinal text\n"
	if got != want {
		t.Fatalf("history = %q, want %q", got, want)
	}
	info, _ := os.Stat(h.path)
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("mode = %v, want 0600", info.Mode().Perm())
	}
}

func TestHistorySkipsUnchangedAndEmpty(t *testing.T) {
	h := testHistory(t, 100)
	for _, text := range []string{"one", "one\n", "   \n", "", "two", "two"} {
		h.record(text)
		h.flush()
	}
	got := readHistory(t, h)
	if strings.Count(got, "---\n") != 2 || !strings.Contains(got, "\none\n") || !strings.Contains(got, "\ntwo\n") {
		t.Fatalf("want exactly entries one and two, got:\n%s", got)
	}
}

func TestHistoryTrimsOldestWholeEntries(t *testing.T) {
	h := testHistory(t, 6)
	for _, text := range []string{"a1\na2", "b1\nb2", "c1\nc2"} {
		h.record(text)
		h.flush()
	}
	got := readHistory(t, h)
	if strings.Contains(got, "a1") || !strings.HasPrefix(got, "--- ") {
		t.Fatalf("oldest entry should be dropped whole, got:\n%s", got)
	}
	if n := strings.Count(got, "\n"); n != 6 {
		t.Fatalf("%d lines, want 6:\n%s", n, got)
	}
}

func TestHistoryCutsAnOversizedNewestEntry(t *testing.T) {
	h := testHistory(t, 3)
	h.record("1\n2\n3\n4\n5")
	h.flush()
	got := readHistory(t, h)
	if want := "--- 2026-12-14 10:00:01 ---\n1\n2\n"; got != want {
		t.Fatalf("history = %q, want %q", got, want)
	}
}

func TestHistoryRemembersLastEntryAcrossRestarts(t *testing.T) {
	h := testHistory(t, 100)
	h.record("kept")
	h.flush()
	again, err := newHistory(h.path, 100, time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	again.record("kept")
	again.flush()
	if n := strings.Count(readHistory(t, again), "kept"); n != 1 {
		t.Fatalf("same text recorded %d times after a restart, want 1", n)
	}
}

func TestHistoryKeepsHandEditedPreamble(t *testing.T) {
	h := testHistory(t, 100)
	os.WriteFile(h.path, []byte("my own notes\n"), 0o600)
	h.record("new")
	h.flush()
	got := readHistory(t, h)
	if !strings.HasPrefix(got, "my own notes\n--- ") {
		t.Fatalf("hand-written text before the first entry was lost:\n%s", got)
	}
}

func TestHistoryWritesAfterSettling(t *testing.T) {
	h, err := newHistory(filepath.Join(t.TempDir(), "h.txt"), 100, 20*time.Millisecond)
	if err != nil {
		t.Fatal(err)
	}
	h.record("settled")
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if b, _ := os.ReadFile(h.path); strings.Contains(string(b), "settled") {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("text was never written after the settle time")
}

func TestPadSaveCallsOnChangeOnlyForChanges(t *testing.T) {
	p, err := newPad(filepath.Join(t.TempDir(), "pad.txt"))
	if err != nil {
		t.Fatal(err)
	}
	var calls []string
	p.onChange = func(text string) { calls = append(calls, text) }
	p.save("a", "")
	p.save("a", "")
	p.save("b", "")
	if strings.Join(calls, ",") != "a,b" {
		t.Fatalf("onChange calls = %q, want [a b]", calls)
	}
}
