package main

import (
	"crypto/sha256"
	"net"
	"net/netip"
	"sort"
	"sync"
)

// lockout limits password guessing: after max different wrong passwords from one
// address, that address is refused until someone on the host unlocks it.
//
// Distinct passwords are counted, not failed requests. Browsers resend a cached
// password with every request, so a page left open after the password changes
// would otherwise lock its device within seconds without anyone guessing.
type lockout struct {
	max int

	mu     sync.Mutex
	wrong  map[netip.Addr]map[[32]byte]bool
	locked map[netip.Addr]bool
	// onLock is called (outside the lock) when an address becomes locked.
	onLock func(ip string)
}

func newLockout(max int) *lockout {
	return &lockout{max: max, wrong: map[netip.Addr]map[[32]byte]bool{}, locked: map[netip.Addr]bool{}}
}

func remoteIP(remoteAddr string) (netip.Addr, bool) {
	host, _, err := net.SplitHostPort(remoteAddr)
	if err != nil {
		host = remoteAddr
	}
	ip, err := netip.ParseAddr(host)
	if err != nil {
		return netip.Addr{}, false
	}
	return ip.Unmap().WithZone(""), true
}

// exempt: this machine itself. Anyone here can already read the pad file, and the
// app's own pad window must never be locked out.
func (l *lockout) exempt(ip netip.Addr) bool { return l == nil || l.max <= 0 || ip.IsLoopback() }

func (l *lockout) isLocked(ip netip.Addr) bool {
	if l.exempt(ip) {
		return false
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.locked[ip]
}

// failed records a wrong password and reports whether the address is now locked.
func (l *lockout) failed(ip netip.Addr, password string) bool {
	if l.exempt(ip) {
		return false
	}
	l.mu.Lock()
	if l.locked[ip] {
		l.mu.Unlock()
		return true
	}
	set := l.wrong[ip]
	if set == nil {
		set = map[[32]byte]bool{}
		l.wrong[ip] = set
	}
	set[sha256.Sum256([]byte(password))] = true
	nowLocked := len(set) >= l.max
	if nowLocked {
		l.locked[ip] = true
		delete(l.wrong, ip)
	}
	cb := l.onLock
	l.mu.Unlock()
	if nowLocked && cb != nil {
		cb(ip.String())
	}
	return nowLocked
}

// succeeded forgets earlier wrong guesses, so typos spread over a day don't add up.
func (l *lockout) succeeded(ip netip.Addr) {
	if l.exempt(ip) {
		return
	}
	l.mu.Lock()
	delete(l.wrong, ip)
	l.mu.Unlock()
}

// unlock lets an address try again ("all" unlocks everyone). It returns the
// addresses that were unlocked.
func (l *lockout) unlock(which string) []string {
	if l == nil {
		return nil
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	var out []string
	for ip := range l.locked {
		if which == "all" || ip.String() == which {
			delete(l.locked, ip)
			out = append(out, ip.String())
		}
	}
	sort.Strings(out)
	return out
}

func (l *lockout) list() []string {
	if l == nil {
		return nil
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	out := make([]string, 0, len(l.locked))
	for ip := range l.locked {
		out = append(out, ip.String())
	}
	sort.Strings(out)
	return out
}
