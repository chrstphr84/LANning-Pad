package main

import (
	"crypto/sha256"
	"crypto/subtle"
	"embed"
	"encoding/hex"
	"encoding/json"
	"io"
	"log"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"
)

//go:embed web
var webFS embed.FS

const maxBody = 10 << 20 // 10 MiB

// revision identifies pad contents. Deriving it from the text (rather than a
// counter) keeps it stable across server restarts, so clients holding unsaved
// edits don't see a false conflict after the host restarts.
func revision(text string) string {
	sum := sha256.Sum256([]byte(text))
	return hex.EncodeToString(sum[:8])
}

type pad struct {
	mu    sync.Mutex
	text  string
	rev   string
	store string
	// onChange, if set, is called with the new text after each save that changes it.
	onChange func(text string)
}

func newPad(store string) (*pad, error) {
	p := &pad{store: store}
	b, err := os.ReadFile(store)
	if err != nil && !os.IsNotExist(err) {
		return nil, err
	}
	p.text = string(b)
	p.rev = revision(p.text)
	return p, nil
}

type padState struct {
	Text string `json:"text"`
	V    string `json:"v"`
}

func (p *pad) snapshot() padState {
	p.mu.Lock()
	defer p.mu.Unlock()
	return padState{Text: p.text, V: p.rev}
}

// save stores text if ifMatch is empty or equals the current revision. The
// check and the write happen under one lock so concurrent writers can't both pass.
func (p *pad) save(text, ifMatch string) (padState, bool, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if ifMatch != "" && ifMatch != p.rev {
		return padState{Text: p.text, V: p.rev}, false, nil
	}
	if text != p.text {
		// Write-then-rename so a crash mid-write never truncates the saved pad.
		tmp := p.store + ".tmp"
		if err := os.WriteFile(tmp, []byte(text), 0o600); err != nil {
			return padState{}, false, err
		}
		if err := os.Rename(tmp, p.store); err != nil {
			return padState{}, false, err
		}
		p.text = text
		p.rev = revision(text)
		if p.onChange != nil {
			p.onChange(text)
		}
	}
	return padState{Text: p.text, V: p.rev}, true, nil
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(v)
}

func etag(rev string) string { return `"` + rev + `"` }

func (p *pad) handleGet(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	s := p.snapshot()
	w.Header().Set("ETag", etag(s.V))
	// ?since=<rev> lets pollers skip downloading an unchanged pad.
	if since := r.URL.Query().Get("since"); since != "" && since == s.V {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	writeJSON(w, http.StatusOK, s)
}

func (p *pad) handlePost(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	b, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBody))
	if err != nil {
		writeJSON(w, http.StatusRequestEntityTooLarge, map[string]string{"error": "body too large"})
		return
	}
	ifMatch := strings.Trim(strings.TrimSpace(r.Header.Get("If-Match")), `"`)
	s, ok, err := p.save(string(b), ifMatch)
	if err != nil {
		log.Printf("save failed: %v", err)
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "save failed"})
		return
	}
	w.Header().Set("ETag", etag(s.V))
	if !ok {
		// Return the host copy so the client can offer keep-mine / load-host.
		writeJSON(w, http.StatusPreconditionFailed, s)
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"v": s.V})
}

func serveAsset(name, ctype string) http.HandlerFunc {
	return serveAssetCached(name, ctype, "no-store")
}

func serveAssetCached(name, ctype, cache string) http.HandlerFunc {
	b, err := webFS.ReadFile(name)
	if err != nil {
		panic(err)
	}
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", ctype)
		w.Header().Set("Cache-Control", cache)
		w.Write(b)
	}
}

func newHandler(p *pad, fs *fileStore, br *browser, password string, tr *tracker, lk *lockout, autoRefresh time.Duration) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /{$}", serveAsset("web/index.html", "text/html; charset=utf-8"))
	mux.HandleFunc("GET /pad.js", serveAsset("web/pad.js", "text/javascript; charset=utf-8"))
	mux.HandleFunc("GET /files.js", serveAsset("web/files.js", "text/javascript; charset=utf-8"))
	mux.HandleFunc("GET /links.js", serveAsset("web/links.js", "text/javascript; charset=utf-8"))
	mux.HandleFunc("GET /refresh.js", serveAsset("web/refresh.js", "text/javascript; charset=utf-8"))
	icon := serveAssetCached("web/favicon.png", "image/png", "max-age=86400")
	mux.HandleFunc("GET /favicon.png", icon)
	mux.HandleFunc("GET /favicon.ico", icon) // browsers ask for this even without a <link>
	mux.HandleFunc("GET /apple-touch-icon.png", serveAssetCached("web/apple-touch-icon.png", "image/png", "max-age=86400"))
	mux.HandleFunc("GET /text", p.handleGet)
	mux.HandleFunc("POST /text", p.handlePost)
	mux.HandleFunc("GET /files", fs.handleList)
	mux.HandleFunc("POST /files", fs.handleUpload)
	mux.HandleFunc("GET /files/{id}", fs.handleDownload)
	mux.HandleFunc("DELETE /files/{id}", fs.handleDelete)
	mux.HandleFunc("DELETE /files", fs.handleDeleteMany)
	mux.HandleFunc("GET /config", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		c := map[string]any{"browse": nil, "autoRefresh": int(autoRefresh / time.Second)}
		if br != nil {
			c["browse"] = br.name()
		}
		writeJSON(w, http.StatusOK, c)
	})
	// With no folder chosen, /browse doesn't exist at all: listings and direct links both 404.
	if br != nil {
		mux.HandleFunc("GET /browse/{path...}", br.handle)
	}
	var h http.Handler = mux
	if tr != nil {
		h = tr.wrap(mux) // inside the password check: only devices that got in are listed
	}
	if password == "" {
		return h
	}
	return requirePassword(password, lk, h)
}

// requirePassword wraps h in HTTP Basic Auth. The username is ignored.
// Browsers resend the credentials automatically for the page's own fetch() calls.
// With lk set, an address that guesses wrong too often is refused until unlocked on the host.
func requirePassword(password string, lk *lockout, h http.Handler) http.Handler {
	// Comparing fixed-length hashes keeps the comparison constant-time regardless of input length.
	want := sha256.Sum256([]byte(password))
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ip, ipOK := remoteIP(r.RemoteAddr)
		if ipOK && lk.isLocked(ip) {
			lockedOut(w)
			return
		}
		_, got, ok := r.BasicAuth()
		gotSum := sha256.Sum256([]byte(got))
		if ok && subtle.ConstantTimeCompare(gotSum[:], want[:]) == 1 {
			if ipOK {
				lk.succeeded(ip)
			}
			h.ServeHTTP(w, r)
			return
		}
		// A request with no password is the browser asking for one, not a guess.
		if ok && ipOK && lk.failed(ip, got) {
			lockedOut(w)
			return
		}
		w.Header().Set("WWW-Authenticate", `Basic realm="LANning Pad", charset="UTF-8"`)
		http.Error(w, "password required", http.StatusUnauthorized)
	})
}

func lockedOut(w http.ResponseWriter) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(http.StatusForbidden)
	w.Write([]byte(`<!doctype html><meta name="viewport" content="width=device-width"><title>Locked out</title>` +
		`<body style="font:16px -apple-system,system-ui,sans-serif;max-width:32em;margin:3em auto;padding:0 1em">` +
		`<h1 style="font-size:1.3em">Too many wrong passwords</h1>` +
		`<p>This device can't open LANning Pad until it's allowed to try again on the computer sharing the pad: ` +
		`in the app, choose <b>Locked Out</b> in the menu; with <code>lanpad</code>, type <code>unlock</code> in its window.</p>`))
}
