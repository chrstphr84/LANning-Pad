package main

import (
	"bufio"
	"bytes"
	"fmt"
	"os"
	"regexp"
	"strings"
	"sync"
	"time"
)

// history keeps earlier versions of the pad in a plain text file, newest at the bottom,
// so text that was overwritten or cleared can be found again. Edits are recorded once
// they settle, not on every keystroke; the file is trimmed to maxLines, oldest first.
type history struct {
	path     string
	maxLines int
	settle   time.Duration
	now      func() time.Time

	mu      sync.Mutex
	pending *string
	last    string // most recent text written, so an unchanged pad isn't recorded twice
	timer   *time.Timer
}

// entryHeader starts each entry: "--- 2026-12-14 10:32:05 ---".
var entryHeader = regexp.MustCompile(`^--- \d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} ---$`)

const historyTimeFormat = "2006-01-02 15:04:05"

// newHistory returns nil when maxLines is 0 or less: history is off.
func newHistory(path string, maxLines int, settle time.Duration) (*history, error) {
	if maxLines <= 0 {
		return nil, nil
	}
	h := &history{path: path, maxLines: maxLines, settle: settle, now: time.Now}
	b, err := os.ReadFile(path)
	if err != nil && !os.IsNotExist(err) {
		return nil, err
	}
	if entries := splitEntries(b); len(entries) > 0 {
		h.last = entryText(entries[len(entries)-1])
	}
	return h, nil
}

// record notes the pad's new text; it's written after settle with no further changes.
func (h *history) record(text string) {
	if h == nil {
		return
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	h.pending = &text
	if h.timer != nil {
		h.timer.Stop()
	}
	h.timer = time.AfterFunc(h.settle, func() { h.flush() })
}

// flush writes any pending text now, e.g. when the server stops.
func (h *history) flush() error {
	if h == nil {
		return nil
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.timer != nil {
		h.timer.Stop()
		h.timer = nil
	}
	if h.pending == nil {
		return nil
	}
	text := *h.pending
	h.pending = nil
	return h.write(text)
}

func (h *history) write(text string) error {
	body := strings.TrimRight(text, "\n")
	if strings.TrimSpace(body) == "" || body == h.last {
		return nil
	}
	old, err := os.ReadFile(h.path)
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	entries := splitEntries(old)
	entries = append(entries, fmt.Sprintf("--- %s ---\n%s\n", h.now().Format(historyTimeFormat), body))
	out := trimEntries(entries, h.maxLines)
	tmp := h.path + ".tmp"
	if err := os.WriteFile(tmp, []byte(out), 0o600); err != nil {
		return err
	}
	if err := os.Rename(tmp, h.path); err != nil {
		return err
	}
	h.last = body
	return nil
}

// splitEntries splits the file at header lines. Text before the first header (a file
// someone edited by hand) is kept as its own entry so trimming doesn't lose track of it.
func splitEntries(b []byte) []string {
	var entries []string
	var cur strings.Builder
	sc := bufio.NewScanner(bytes.NewReader(b))
	sc.Buffer(make([]byte, 64*1024), maxBody+1024)
	for sc.Scan() {
		line := sc.Text()
		if entryHeader.MatchString(line) && cur.Len() > 0 {
			entries = append(entries, cur.String())
			cur.Reset()
		}
		cur.WriteString(line)
		cur.WriteByte('\n')
	}
	if cur.Len() > 0 {
		entries = append(entries, cur.String())
	}
	return entries
}

// entryText is an entry without its header line or trailing newline.
func entryText(entry string) string {
	first, rest, ok := strings.Cut(entry, "\n")
	if !ok || !entryHeader.MatchString(first) {
		return strings.TrimRight(entry, "\n")
	}
	return strings.TrimRight(rest, "\n")
}

// trimEntries drops whole entries from the top until the total fits in maxLines.
// A newest entry that alone is longer than maxLines keeps its header and first lines.
func trimEntries(entries []string, maxLines int) string {
	lines := func(s string) int { return strings.Count(s, "\n") }
	total := 0
	for _, e := range entries {
		total += lines(e)
	}
	for len(entries) > 1 && total > maxLines {
		total -= lines(entries[0])
		entries = entries[1:]
	}
	out := strings.Join(entries, "")
	if lines(out) > maxLines {
		parts := strings.SplitAfter(out, "\n")
		out = strings.Join(parts[:maxLines], "")
	}
	return out
}
