package main

import (
	"fmt"
	"net"
	"net/http"
	"net/netip"
	"os"
	"strings"
)

// hostList decides which names the server answers to. A web page can point a
// name it controls at 127.0.0.1 (DNS rebinding) and then read the pad as its own
// origin; the browser still sends that name in the Host header, so refusing
// unknown names closes the hole. IP addresses are always fine: a page can only
// have an IP as its origin if it really was loaded from this server.
type hostList struct {
	any      bool
	exact    map[string]bool
	suffixes []string // from "*.example.com", stored as ".example.com"
}

func newHostList(extra []string) (*hostList, error) {
	h := &hostList{exact: map[string]bool{"localhost": true}}
	h.suffixes = append(h.suffixes, ".localhost")
	if name, err := os.Hostname(); err == nil {
		h.addMachineName(name)
	}
	for _, e := range extra {
		if err := h.add(e); err != nil {
			return nil, err
		}
	}
	return h, nil
}

// addMachineName allows this computer's own name: "studio", "studio.local", and
// the full name if the system reports one (macOS often says "studio.local").
func (h *hostList) addMachineName(name string) {
	name = normalizeHost(name)
	if name == "" {
		return
	}
	h.exact[name] = true
	short, _, _ := strings.Cut(name, ".")
	h.exact[short] = true
	h.exact[short+".local"] = true
}

func (h *hostList) add(entry string) error {
	e := normalizeHost(entry)
	switch {
	case e == "":
		return nil
	case e == "*" && strings.TrimSpace(entry) == "*":
		h.any = true
		return nil
	case e == "*":
		return fmt.Errorf("-allow-host %q isn't a host name", entry)
	case strings.HasPrefix(e, "*."):
		e = e[1:]
		if !validHostname(e[1:]) {
			return fmt.Errorf("-allow-host %q isn't a host name", entry)
		}
		h.suffixes = append(h.suffixes, e)
		return nil
	case !validHostname(e):
		return fmt.Errorf("-allow-host %q isn't a host name", entry)
	}
	h.exact[e] = true
	return nil
}

func (h *hostList) allows(hostport string) bool {
	if h.any {
		return true
	}
	host := hostport
	if hp, _, err := net.SplitHostPort(hostport); err == nil {
		host = hp
	}
	host = strings.TrimSuffix(strings.TrimPrefix(host, "["), "]")
	if _, err := netip.ParseAddr(host); err == nil {
		return true
	}
	host = normalizeHost(host)
	if h.exact[host] {
		return true
	}
	for _, s := range h.suffixes {
		if strings.HasSuffix(host, s) {
			return true
		}
	}
	return false
}

func normalizeHost(s string) string {
	return strings.TrimSuffix(strings.ToLower(strings.TrimSpace(s)), ".")
}

func validHostname(s string) bool {
	if s == "" || len(s) > 253 {
		return false
	}
	for _, label := range strings.Split(s, ".") {
		if label == "" || len(label) > 63 {
			return false
		}
		for _, r := range label {
			if !(r >= 'a' && r <= 'z' || r >= '0' && r <= '9' || r == '-' || r == '_') {
				return false
			}
		}
	}
	return true
}

// guard runs before everything else, including the password check:
//   - requests that name an unknown host get 421 (DNS rebinding);
//   - writes a browser marks as coming from another site get 403 (CSRF). This uses
//     Sec-Fetch-Site and Origin, which browsers add on their own, so already-open
//     pages and scripts using curl keep working without any change.
func guard(hosts *hostList, h http.Handler) http.Handler {
	cop := http.NewCrossOriginProtection()
	cop.SetDenyHandler(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "LANning Pad only accepts changes from its own page.", http.StatusForbidden)
	}))
	inner := cop.Handler(h)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !hosts.allows(r.Host) {
			w.Header().Set("X-Content-Type-Options", "nosniff")
			http.Error(w, fmt.Sprintf("LANning Pad doesn't answer to the name %q. If that's how you reach this computer "+
				"(for example a Tailscale name), add it with -allow-host or in the app's Settings, under Sharing.", r.Host),
				http.StatusMisdirectedRequest)
			return
		}
		inner.ServeHTTP(w, r)
	})
}

// hostFlag collects -allow-host values; the flag can be repeated or take a comma-separated list.
type hostFlag []string

func (f *hostFlag) String() string { return strings.Join(*f, ",") }

func (f *hostFlag) Set(v string) error {
	for _, p := range strings.FieldsFunc(v, func(r rune) bool { return r == ',' || r == ' ' }) {
		*f = append(*f, p)
	}
	return nil
}
