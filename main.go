// LANning Pad: one shared textarea for machines on the same network, synced by polling.
package main

import (
	"crypto/sha256"
	"crypto/subtle"
	_ "embed"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

//go:embed VERSION
var versionFile string
var version = strings.TrimSpace(versionFile)

//go:embed web/index.html
var page []byte

const maxBody = 10 << 20 // 10 MiB

type pad struct {
	mu    sync.Mutex
	Text  string `json:"text"`
	V     int64  `json:"v"`
	store string
}

func (p *pad) save(text string) (int64, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	// Write-then-rename so a crash mid-write never truncates the saved pad.
	tmp := p.store + ".tmp"
	if err := os.WriteFile(tmp, []byte(text), 0o600); err != nil {
		return 0, err
	}
	if err := os.Rename(tmp, p.store); err != nil {
		return 0, err
	}
	p.Text = text
	p.V++
	return p.V, nil
}

func (p *pad) handleText(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	switch r.Method {
	case http.MethodGet:
		p.mu.Lock()
		body, _ := json.Marshal(p)
		p.mu.Unlock()
		w.Write(body)
	case http.MethodPost:
		b, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBody))
		if err != nil {
			http.Error(w, `{"error":"body too large"}`, http.StatusRequestEntityTooLarge)
			return
		}
		v, err := p.save(string(b))
		if err != nil {
			log.Printf("save failed: %v", err)
			http.Error(w, `{"error":"save failed"}`, http.StatusInternalServerError)
			return
		}
		json.NewEncoder(w).Encode(map[string]int64{"v": v})
	default:
		w.Header().Set("Allow", "GET, POST")
		http.Error(w, `{"error":"method not allowed"}`, http.StatusMethodNotAllowed)
	}
}

func handlePage(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.Write(page)
}

// requirePassword wraps h in HTTP Basic Auth. The username is ignored.
// Browsers resend the credentials automatically for the page's own fetch() calls.
func requirePassword(password string, h http.Handler) http.Handler {
	// Comparing fixed-length hashes keeps the comparison constant-time regardless of input length.
	want := sha256.Sum256([]byte(password))
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, got, ok := r.BasicAuth()
		gotSum := sha256.Sum256([]byte(got))
		if !ok || subtle.ConstantTimeCompare(gotSum[:], want[:]) != 1 {
			w.Header().Set("WWW-Authenticate", `Basic realm="LANning Pad", charset="UTF-8"`)
			http.Error(w, "password required", http.StatusUnauthorized)
			return
		}
		h.ServeHTTP(w, r)
	})
}

func lanAddrs() []string {
	var out []string
	addrs, err := net.InterfaceAddrs()
	if err != nil {
		return out
	}
	for _, a := range addrs {
		ipn, ok := a.(*net.IPNet)
		if !ok || ipn.IP.IsLoopback() || ipn.IP.To4() == nil {
			continue
		}
		out = append(out, ipn.IP.String())
	}
	return out
}

func main() {
	home, _ := os.UserHomeDir()
	port := flag.Int("port", 8001, "port to listen on")
	bind := flag.String("bind", "0.0.0.0", "address to listen on (127.0.0.1 = this machine only)")
	file := flag.String("file", filepath.Join(home, ".lanpad.txt"), "file the pad is saved to")
	password := flag.String("password", os.Getenv("LANPAD_PASSWORD"),
		"require this password in the browser (default $LANPAD_PASSWORD; empty = no password)")
	showVersion := flag.Bool("version", false, "print version and exit")
	flag.Parse()

	if *showVersion {
		fmt.Println("lanpad", version)
		return
	}

	// Start the version from the clock so browsers still holding an old version
	// after a server restart always see a change and resync.
	p := &pad{store: *file, V: time.Now().UnixMilli()}
	if b, err := os.ReadFile(*file); err == nil {
		p.Text = string(b)
	} else if !os.IsNotExist(err) {
		log.Fatalf("read %s: %v", *file, err)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/text", p.handleText)
	mux.HandleFunc("/", handlePage)
	var handler http.Handler = mux
	if *password != "" {
		handler = requirePassword(*password, mux)
	}

	addr := net.JoinHostPort(*bind, fmt.Sprint(*port))
	ln, err := net.Listen("tcp", addr)
	if err != nil {
		log.Fatalf("listen on %s: %v", addr, err)
	}

	fmt.Printf("LANning Pad %s, saving to %s\n", version, *file)
	if *bind == "0.0.0.0" {
		for _, ip := range lanAddrs() {
			fmt.Printf("  http://%s:%d\n", ip, *port)
		}
	} else {
		fmt.Printf("  http://%s\n", addr)
	}
	if *password != "" {
		fmt.Println("Password required (any username).")
	} else {
		fmt.Println("No password set: anyone on the network can read and edit the pad.")
	}
	fmt.Println("Press Ctrl+C to stop.")

	srv := &http.Server{Handler: handler, ReadHeaderTimeout: 10 * time.Second}
	log.Fatal(srv.Serve(ln))
}
