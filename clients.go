package main

import (
	"context"
	"net"
	"net/http"
	"os/exec"
	"regexp"
	"runtime"
	"sort"
	"strings"
	"sync"
	"time"
)

// A device that has used the pad, keyed by IP address.
type client struct {
	IP        string    `json:"ip"`
	Device    string    `json:"device"` // from the User-Agent, e.g. "iPhone · Safari"
	Hostname  string    `json:"hostname,omitempty"`
	MAC       string    `json:"mac,omitempty"`
	Self      bool      `json:"self"` // this machine, e.g. the Mac app's own pad window
	FirstSeen time.Time `json:"firstSeen"`
	LastSeen  time.Time `json:"lastSeen"`
	Active    bool      `json:"active"` // seen in the last activeWindow
}

// Open pages poll every few seconds, so a device that has gone quiet for this long has closed the pad.
const activeWindow = 30 * time.Second

// tracker records which devices use the pad and when anyone last did something.
// Nothing here is served over HTTP: the list goes only to the Mac app (supervised
// events) and the terminal running lanpad.
type tracker struct {
	mu           sync.Mutex
	clients      map[string]*client
	lastActivity time.Time
	now          func() time.Time
	self         func(ip string) bool
	lookup       func(ip string) (hostname, mac string)
	onChange     func() // called, outside the lock, when a device appears or its details arrive
}

func newTracker() *tracker {
	return &tracker{
		clients:      map[string]*client{},
		lastActivity: time.Now(),
		now:          time.Now,
		self:         isLocalIP,
		lookup:       lookupDevice,
		onChange:     func() {},
	}
}

// wrap records every request that reaches h. Put it inside the password check, so
// only devices that got in are listed.
func (t *tracker) wrap(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		t.seen(r)
		h.ServeHTTP(w, r)
	})
}

func (t *tracker) seen(r *http.Request) {
	ip, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		ip = r.RemoteAddr
	}
	now := t.now()
	t.mu.Lock()
	if isActivity(r) {
		t.lastActivity = now
	}
	c, ok := t.clients[ip]
	if !ok {
		c = &client{IP: ip, Self: t.self(ip), FirstSeen: now}
		t.clients[ip] = c
	}
	c.LastSeen = now
	if ua := describeUserAgent(r.UserAgent()); ua != "" {
		c.Device = ua
	}
	t.mu.Unlock()

	if !ok {
		t.onChange()
		if !c.Self {
			go t.enrich(ip)
		}
	}
}

func (t *tracker) enrich(ip string) {
	host, mac := t.lookup(ip)
	if host == "" && mac == "" {
		return
	}
	t.mu.Lock()
	if c := t.clients[ip]; c != nil {
		c.Hostname, c.MAC = host, mac
	}
	t.mu.Unlock()
	t.onChange()
}

// isActivity is true for requests a person caused: editing, sharing, downloading,
// browsing. Background polling of the text and the file list doesn't count, or an
// open tab would keep the pad "active" forever.
func isActivity(r *http.Request) bool {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		return true
	}
	return strings.HasPrefix(r.URL.Path, "/files/") || strings.HasPrefix(r.URL.Path, "/browse/") || r.URL.Path == "/"
}

func (t *tracker) snapshot() []client {
	now := t.now()
	t.mu.Lock()
	defer t.mu.Unlock()
	out := make([]client, 0, len(t.clients))
	for _, c := range t.clients {
		cc := *c
		cc.Active = now.Sub(c.LastSeen) < activeWindow
		// Whole seconds: plain RFC 3339 that any client parses.
		cc.FirstSeen, cc.LastSeen = c.FirstSeen.Truncate(time.Second), c.LastSeen.Truncate(time.Second)
		out = append(out, cc)
	}
	sort.Slice(out, func(i, j int) bool {
		if !out[i].FirstSeen.Equal(out[j].FirstSeen) {
			return out[i].FirstSeen.Before(out[j].FirstSeen)
		}
		return out[i].IP < out[j].IP
	})
	return out
}

func (t *tracker) idleFor() time.Duration {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.now().Sub(t.lastActivity)
}

// stopReason says whether sharing should end: "time_limit" once maxDuration has
// passed since start, "idle" after idleTimeout with no activity. Zero turns either off.
func stopReason(sinceStart, idle, maxDuration, idleTimeout time.Duration) string {
	switch {
	case maxDuration > 0 && sinceStart >= maxDuration:
		return "time_limit"
	case idleTimeout > 0 && idle >= idleTimeout:
		return "idle"
	}
	return ""
}

func describeUserAgent(ua string) string {
	if ua == "" {
		return ""
	}
	device := ""
	for _, d := range []struct{ match, name string }{
		{"iPhone", "iPhone"}, {"iPad", "iPad"}, {"Android", "Android"}, {"CrOS", "ChromeOS"},
		{"Macintosh", "Mac"}, {"Windows", "Windows"}, {"Linux", "Linux"},
	} {
		if strings.Contains(ua, d.match) {
			device = d.name
			break
		}
	}
	browser := ""
	for _, b := range []struct{ match, name string }{
		{"Edg/", "Edge"}, {"Firefox/", "Firefox"}, {"FxiOS/", "Firefox"}, {"CriOS/", "Chrome"},
		{"Chrome/", "Chrome"}, {"Safari/", "Safari"}, {"curl/", "curl"},
	} {
		if strings.Contains(ua, b.match) {
			browser = b.name
			break
		}
	}
	// The Mac app's own window is WebKit without "Safari/" in its User-Agent.
	if browser == "" && strings.Contains(ua, "AppleWebKit") {
		browser = "WebKit"
	}
	switch {
	case device != "" && browser != "":
		return device + " · " + browser
	case device != "":
		return device
	case browser != "":
		return browser
	}
	return "Unknown"
}

func isLocalIP(ip string) bool {
	parsed := net.ParseIP(ip)
	if parsed == nil {
		return false
	}
	if parsed.IsLoopback() {
		return true
	}
	addrs, _ := net.InterfaceAddrs()
	for _, a := range addrs {
		if ipn, ok := a.(*net.IPNet); ok && ipn.IP.Equal(parsed) {
			return true
		}
	}
	return false
}

var macPattern = regexp.MustCompile(`(?i)\b([0-9a-f]{1,2}[:-]){5}[0-9a-f]{1,2}\b`)

// lookupDevice finds a hostname by reverse DNS and a MAC address from the ARP table.
// Both are best effort: phones rarely have reverse DNS, and a MAC is only known for
// devices on the same network segment (and may be a private, per-network address).
func lookupDevice(ip string) (hostname, mac string) {
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	if names, err := net.DefaultResolver.LookupAddr(ctx, ip); err == nil && len(names) > 0 {
		hostname = strings.TrimSuffix(names[0], ".")
	}
	args := []string{"-n", ip}
	if runtime.GOOS == "windows" {
		args = []string{"-a", ip}
	}
	if out, err := exec.CommandContext(ctx, "arp", args...).Output(); err == nil {
		mac = strings.ToLower(strings.ReplaceAll(macPattern.FindString(string(out)), "-", ":"))
	}
	return hostname, mac
}
