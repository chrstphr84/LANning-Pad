package main

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"
)

// Shared files live in their own staging directory under server-generated IDs.
// The uploaded name is display metadata only, so it can never pick a path on disk.

type sharedFile struct {
	ID    string    `json:"id"`
	Name  string    `json:"name"`
	Size  int64     `json:"size"`
	Added time.Time `json:"added"`
}

type fileStore struct {
	mu       sync.Mutex
	dir      string
	files    []sharedFile // oldest first
	used     int64
	reserved int64 // bytes promised to uploads still in progress
	rev      string
	maxFile  int64
	maxTotal int64
	keep     time.Duration // 0 = until removed
	now      func() time.Time
	// uploadIdle drops an upload that sends nothing for this long (0 = never), so a
	// stalled sender can't hold reserved space forever.
	uploadIdle time.Duration
}

var idPattern = regexp.MustCompile(`^[0-9a-f]{32}$`)

func newFileStore(dir string, maxFile, maxTotal int64, keep time.Duration) (*fileStore, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	s := &fileStore{dir: dir, maxFile: maxFile, maxTotal: maxTotal, keep: keep, now: time.Now}
	var saved []sharedFile
	if b, err := os.ReadFile(s.indexPath()); err == nil {
		if err := json.Unmarshal(b, &saved); err != nil {
			log.Printf("ignoring unreadable %s: %v", s.indexPath(), err)
		}
	} else if !os.IsNotExist(err) {
		return nil, err
	}
	// Keep index entries whose data survived; drop leftovers from interrupted uploads
	// and anything else the index doesn't account for.
	known := map[string]bool{}
	for _, f := range saved {
		if !idPattern.MatchString(f.ID) {
			continue
		}
		if st, err := os.Stat(s.blobPath(f.ID)); err == nil && st.Mode().IsRegular() {
			f.Size = st.Size()
			s.files = append(s.files, f)
			s.used += f.Size
			known[f.ID] = true
		}
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		return nil, err
	}
	for _, e := range entries {
		if e.Name() == "index.json" || known[e.Name()] {
			continue
		}
		os.Remove(filepath.Join(dir, e.Name()))
	}
	s.mu.Lock()
	s.expireLocked()
	s.touchLocked()
	s.mu.Unlock()
	return s, nil
}

func (s *fileStore) indexPath() string         { return filepath.Join(s.dir, "index.json") }
func (s *fileStore) blobPath(id string) string { return filepath.Join(s.dir, id) }

// touchLocked recomputes the list revision and saves the index.
func (s *fileStore) touchLocked() {
	h := sha256.New()
	for _, f := range s.files {
		fmt.Fprintf(h, "%s\n", f.ID)
	}
	s.rev = hex.EncodeToString(h.Sum(nil)[:8])
	b, _ := json.Marshal(s.files)
	tmp := s.indexPath() + ".tmp"
	if err := os.WriteFile(tmp, b, 0o600); err == nil {
		err = os.Rename(tmp, s.indexPath())
		if err != nil {
			log.Printf("save file index: %v", err)
		}
	} else {
		log.Printf("save file index: %v", err)
	}
}

// expireLocked removes files older than the keep period. Reports whether any went.
func (s *fileStore) expireLocked() bool {
	if s.keep <= 0 {
		return false
	}
	cutoff := s.now().Add(-s.keep)
	kept := s.files[:0]
	removed := false
	for _, f := range s.files {
		if f.Added.Before(cutoff) {
			os.Remove(s.blobPath(f.ID))
			s.used -= f.Size
			removed = true
			continue
		}
		kept = append(kept, f)
	}
	s.files = kept
	return removed
}

func (s *fileStore) expire() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.expireLocked() {
		s.touchLocked()
	}
}

type fileList struct {
	Files     []sharedFile `json:"files"`
	V         string       `json:"v"`
	MaxFile   int64        `json:"maxFile"`
	Available int64        `json:"available"`
}

func (s *fileStore) list() fileList {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.expireLocked() {
		s.touchLocked()
	}
	return fileList{
		Files:     slices.Clone(s.files),
		V:         s.rev,
		MaxFile:   s.maxFile,
		Available: max(0, s.maxTotal-s.used-s.reserved),
	}
}

// cleanName turns an untrusted upload name into something safe to display and
// to offer back as a download name. It is never used as a path.
func cleanName(name string) string {
	name = strings.ReplaceAll(name, `\`, "/")
	if i := strings.LastIndex(name, "/"); i >= 0 {
		name = name[i+1:]
	}
	name = strings.Map(func(r rune) rune {
		// Cf covers invisible formatting characters, including the right-to-left
		// override that can make "exe.txt" display as "txt.exe".
		if unicode.IsControl(r) || unicode.Is(unicode.Cf, r) || r == unicode.ReplacementChar {
			return -1
		}
		return r
	}, name)
	name = strings.TrimSpace(name)
	for len(name) > 255 {
		_, size := utf8.DecodeLastRuneInString(name)
		name = name[:len(name)-size]
	}
	if name == "" || name == "." || name == ".." {
		return "file"
	}
	return name
}

func newID() string {
	b := make([]byte, 16)
	rand.Read(b)
	return hex.EncodeToString(b)
}

var errTooBig = errors.New("too big")
var errNoSpace = errors.New("no space")

func (s *fileStore) reserve(n int64) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if n > s.maxFile {
		return errTooBig
	}
	if s.expireLocked() {
		s.touchLocked()
	}
	if s.used+s.reserved+n > s.maxTotal {
		return errNoSpace
	}
	s.reserved += n
	return nil
}

func (s *fileStore) release(n int64) {
	s.mu.Lock()
	s.reserved -= n
	s.mu.Unlock()
}

func (s *fileStore) handleList(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	l := s.list()
	if since := r.URL.Query().Get("since"); since != "" && since == l.V {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	writeJSON(w, http.StatusOK, l)
}

// humanSize matches formatSize in web/files.js (decimal units, like Finder).
func humanSize(n int64) string {
	if n < 1000 {
		return fmt.Sprintf("%d bytes", n)
	}
	v, units := float64(n), []string{"KB", "MB", "GB", "TB"}
	i := -1
	for {
		v /= 1000
		i++
		if v < 1000 || i == len(units)-1 {
			break
		}
	}
	s := fmt.Sprintf("%.1f", v)
	if v >= 100 {
		s = fmt.Sprintf("%.0f", v)
	}
	return strings.TrimSuffix(s, ".0") + " " + units[i]
}

// handleUpload takes the file as the raw request body (name in ?name=), which lets
// browsers report progress and tells us the size before we accept anything.
func (s *fileStore) handleUpload(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	size := r.ContentLength
	if size < 0 {
		writeJSON(w, http.StatusLengthRequired, map[string]string{"error": "The upload didn't say how big it is."})
		return
	}
	switch err := s.reserve(size); err {
	case errTooBig:
		writeJSON(w, http.StatusRequestEntityTooLarge, map[string]string{"error": "Too big: the limit is " + humanSize(s.maxFile) + " per file."})
		return
	case errNoSpace:
		writeJSON(w, http.StatusInsufficientStorage, map[string]string{"error": "Not enough room: shared files are limited to " + humanSize(s.maxTotal) + " in total. Remove some first."})
		return
	}
	defer s.release(size)

	id := newID()
	part := s.blobPath(id) + ".part"
	f, err := os.OpenFile(part, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		log.Printf("upload: %v", err)
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "The host couldn't store the file."})
		return
	}
	// Read one byte past the declared size so a body that lies about its length is caught.
	var body io.Reader = r.Body
	if s.uploadIdle > 0 {
		body = &idleReader{r: r.Body, rc: http.NewResponseController(w), idle: s.uploadIdle}
	}
	n, copyErr := io.Copy(f, io.LimitReader(body, size+1))
	closeErr := f.Close()
	if copyErr != nil || closeErr != nil || n != size {
		os.Remove(part)
		if copyErr != nil || n < size {
			// The sender went away mid-upload; nobody is left to read a response.
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": "The upload was interrupted."})
		} else {
			writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "The host couldn't store the file."})
		}
		return
	}
	if err := os.Rename(part, s.blobPath(id)); err != nil {
		os.Remove(part)
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "The host couldn't store the file."})
		return
	}

	sf := sharedFile{ID: id, Name: cleanName(r.URL.Query().Get("name")), Size: size, Added: s.now().UTC()}
	s.mu.Lock()
	s.files = append(s.files, sf)
	s.used += size
	s.touchLocked()
	s.mu.Unlock()
	writeJSON(w, http.StatusCreated, sf)
}

// idleReader moves the connection's read deadline forward before every read, so only
// silence ends an upload; a slow sender that keeps sending is never cut off.
type idleReader struct {
	r    io.Reader
	rc   *http.ResponseController
	idle time.Duration
}

func (i *idleReader) Read(p []byte) (int, error) {
	if err := i.rc.SetReadDeadline(time.Now().Add(i.idle)); err != nil && !errors.Is(err, http.ErrNotSupported) {
		return 0, err
	}
	return i.r.Read(p)
}

func (s *fileStore) find(id string) (sharedFile, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, f := range s.files {
		if f.ID == id {
			return f, true
		}
	}
	return sharedFile{}, false
}

// contentDisposition always forces a download: shared files are never rendered as
// pages on the pad's origin, where an uploaded HTML file could run script.
func contentDisposition(name string) string {
	ascii := strings.Map(func(r rune) rune {
		if r < 0x20 || r > 0x7e || r == '"' || r == '\\' {
			return '_'
		}
		return r
	}, name)
	return fmt.Sprintf(`attachment; filename="%s"; filename*=UTF-8''%s`, ascii, url.PathEscape(name))
}

func (s *fileStore) handleDownload(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	sf, ok := s.find(id)
	if !idPattern.MatchString(id) || !ok {
		http.Error(w, "That file is no longer shared.", http.StatusNotFound)
		return
	}
	f, err := os.Open(s.blobPath(id))
	if err != nil {
		http.Error(w, "That file is no longer shared.", http.StatusNotFound)
		return
	}
	defer f.Close()
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Disposition", contentDisposition(sf.Name))
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Cache-Control", "no-store")
	http.ServeContent(w, r, "", sf.Added, f)
}

// handleDeleteMany removes the files named by repeated id parameters, or every file with
// all=1. Unknown ids are ignored, like single removal. DELETE, so browsers won't send it
// cross-site without a CORS preflight, which this server never approves.
func (s *fileStore) handleDeleteMany(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	ids, all := q["id"], q.Get("all") == "1"
	if !all && len(ids) == 0 {
		http.Error(w, "name files with id=, or all=1", http.StatusBadRequest)
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	kept := s.files[:0]
	for _, f := range s.files {
		if all || slices.Contains(ids, f.ID) {
			os.Remove(s.blobPath(f.ID))
			s.used -= f.Size
		} else {
			kept = append(kept, f)
		}
	}
	s.files = kept
	s.touchLocked()
	w.WriteHeader(http.StatusNoContent)
}

func (s *fileStore) handleDelete(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	s.mu.Lock()
	defer s.mu.Unlock()
	i := slices.IndexFunc(s.files, func(f sharedFile) bool { return f.ID == id })
	if i < 0 {
		w.WriteHeader(http.StatusNoContent) // already gone: removal is idempotent
		return
	}
	os.Remove(s.blobPath(id))
	s.used -= s.files[i].Size
	s.files = slices.Delete(s.files, i, i+1)
	s.touchLocked()
	w.WriteHeader(http.StatusNoContent)
}
