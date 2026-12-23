// LANning Pad: one shared textarea for machines on the same network, synced by polling.
package main

import (
	"bufio"
	"context"
	_ "embed"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"syscall"
	"time"
)

//go:embed VERSION
var versionFile string
var version = strings.TrimSpace(versionFile)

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

func openBrowser(url string) error {
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "darwin":
		cmd = exec.Command("open", url)
	case "windows":
		cmd = exec.Command("rundll32", "url.dll,FileProtocolHandler", url)
	default:
		cmd = exec.Command("xdg-open", url)
	}
	return cmd.Start()
}

const usageText = `LANning Pad %s: one shared text pad, plus file handoff, for devices on the same network.

Usage:
  lanpad [options]

Starts a small web server and prints the addresses to open on your other devices
(phone, tablet, a test machine, another computer). Everyone who opens the page sees
and edits the same text; it is saved to a file on this machine. Devices can also
drop files on the page to hand them to each other. Press Ctrl+C to stop.

Examples:
  lanpad                                  share on port 8001 to the whole network
  lanpad -password mysecret -open         require a password; open the pad here too
  lanpad -bind 127.0.0.1                  only this machine can connect
  lanpad -max-password-tries 5            lock out a device after 5 wrong passwords
  lanpad -allow-host mymac.tail1234.ts.net
                                          also answer to a Tailscale (or other) name
  lanpad -upload-timeout 1m               drop an upload that sends nothing for a minute
  lanpad -auto-refresh 30m                reload open pad pages every 30 minutes
  lanpad -browse ~/Builds                 also list ~/Builds read-only at /browse/
  lanpad -history-lines 5000              keep a longer history of earlier pad text
  lanpad -idle-timeout 30m -max-duration 4h
                                          stop after 30 min unused, or 4 hours at most
  lanpad -update                          install the latest release over this binary

The pad uses plain HTTP: text, files and the password travel unencrypted, so use it
on networks you trust. Full manual: https://github.com/chrstphr84/LANning-Pad/blob/main/MANUAL.md

Options (each can be written with - or --):
`

func main() {
	home, _ := os.UserHomeDir()
	flag.Usage = func() {
		fmt.Fprintf(flag.CommandLine.Output(), usageText, version)
		flag.PrintDefaults()
	}
	port := flag.Int("port", 8001, "port to listen on")
	bind := flag.String("bind", "0.0.0.0", "address to listen on (127.0.0.1 = this machine only)")
	file := flag.String("file", filepath.Join(home, ".lanpad.txt"), "file the pad is saved to")
	password := flag.String("password", os.Getenv("LANPAD_PASSWORD"),
		"require this password in the browser (default $LANPAD_PASSWORD; empty = no password).\n"+
			"Other users of this computer can see a -password value in ps; set LANPAD_PASSWORD instead")
	historyFile := flag.String("history", filepath.Join(home, ".lanpad-history.txt"),
		"file earlier versions of the pad are kept in, newest at the bottom")
	historyLines := flag.Int("history-lines", 1000, "most lines the history file keeps, oldest dropped first (0 = no history)")
	filesDir := flag.String("files-dir", filepath.Join(home, ".lanpad-files"), "folder shared files are staged in")
	maxFileMB := flag.Int64("max-file-mb", 1024, "largest file that can be shared, in MB")
	maxTotalMB := flag.Int64("max-total-mb", 4096, "total size of all shared files, in MB")
	autoRefresh := flag.Duration("auto-refresh", 0,
		"reload open pad pages this often, e.g. 30m, so they pick up a newer page after an update;\n"+
			"a page waits until its text is saved and nobody is typing (0 = never; at least 1m)")
	uploadTimeout := flag.Duration("upload-timeout", 0,
		"drop an upload that sends nothing for this long and free the space it held, e.g. 1m (0 = never)")
	keepFiles := flag.Duration("keep-files", 24*time.Hour, "remove shared files after this long (0 = keep until removed)")
	browseDir := flag.String("browse", "", "share this folder read-only on a Browse page (empty = off)")
	browseHidden := flag.Bool("browse-hidden", false, "include hidden files (names starting with .) on the Browse page")
	open := flag.Bool("open", false, "open the pad in this machine's default browser after starting")
	idleTimeout := flag.Duration("idle-timeout", 0,
		"stop sharing after this long with nothing edited, shared, downloaded or browsed, e.g. 30m (0 = never)")
	maxDuration := flag.Duration("max-duration", 0, "stop sharing this long after starting, e.g. 4h (0 = never)")
	maxTries := flag.Int("max-password-tries", 0,
		"with a password, lock out a device after this many different wrong passwords until it's\n"+
			"unlocked here by typing unlock (0 = no limit). Restarting also unlocks every device")
	var allowHosts hostFlag
	flag.Var(&allowHosts, "allow-host",
		"also answer to this name, e.g. a Tailscale name (mymac.tail1234.ts.net or *.ts.net); repeat or\n"+
			"separate with commas. IP addresses, localhost and this computer's own name always work")
	quiet := flag.Bool("quiet", false, "don't print a line when a new device connects")
	supervised := flag.Bool("supervised", false,
		"for the macOS companion: print JSON events on stdout and exit when stdin closes")
	showVersion := flag.Bool("version", false, "print version and exit")
	update := flag.Bool("update", false, "download the latest release from GitHub and replace this binary, then exit")
	checkUpdate := flag.Bool("check-update", false, "say whether a newer release is available, then exit")
	flag.Parse()

	if *showVersion {
		fmt.Println("lanpad", version)
		return
	}
	if *update || *checkUpdate {
		u, err := newUpdater(os.Stdout)
		if err == nil {
			err = u.run(context.Background(), !*update)
		}
		if err != nil {
			fmt.Fprintln(os.Stderr, "lanpad:", err)
			os.Exit(1)
		}
		return
	}

	hosts, err := newHostList(allowHosts)
	if err != nil {
		if *supervised {
			emit(map[string]any{"event": "error", "code": "bad_allow_host", "message": err.Error()})
			os.Exit(1)
		}
		log.Fatal(err)
	}

	p, err := newPad(*file)
	if err != nil {
		log.Fatalf("read %s: %v", *file, err)
	}

	hist, err := newHistory(*historyFile, *historyLines, historySettle)
	if err != nil {
		log.Fatalf("read %s: %v", *historyFile, err)
	}
	synced := make(chan struct{}, 1)
	p.onChange = func(text string) {
		hist.record(text)
		select {
		case synced <- struct{}{}:
		default:
		}
	}
	// Ctrl+C, or the app quitting: write the last edit to the history before exiting.
	exit := func(code int) {
		if err := hist.flush(); err != nil {
			log.Printf("history: %v", err)
		}
		os.Exit(code)
	}
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, os.Interrupt, syscall.SIGTERM)
	go func() {
		<-sig
		exit(0)
	}()

	fs, err := newFileStore(*filesDir, *maxFileMB<<20, *maxTotalMB<<20, *keepFiles)
	if err != nil {
		log.Fatalf("files folder %s: %v", *filesDir, err)
	}
	fs.uploadIdle = max(*uploadTimeout, 0)
	refreshEvery := *autoRefresh
	if refreshEvery > 0 {
		refreshEvery = max(refreshEvery, time.Minute) // a page reloading every few seconds would be unusable
	}
	go func() {
		for range time.Tick(time.Minute) {
			fs.expire()
		}
	}()

	var br *browser
	if *browseDir != "" {
		br, err = newBrowser(*browseDir, *browseHidden)
		if err != nil {
			if *supervised {
				emit(map[string]any{"event": "error", "code": "browse_failed", "message": err.Error()})
				os.Exit(1)
			}
			log.Fatalf("browse folder: %v", err)
		}
	}

	addr := net.JoinHostPort(*bind, fmt.Sprint(*port))
	ln, err := net.Listen("tcp", addr)
	if err != nil {
		if *supervised {
			code := "listen_failed"
			if errors.Is(err, syscall.EADDRINUSE) {
				code = "port_in_use"
			}
			emit(map[string]any{"event": "error", "code": code, "message": err.Error()})
			os.Exit(1)
		}
		log.Fatalf("listen on %s: %v", addr, err)
	}
	actualPort := ln.Addr().(*net.TCPAddr).Port

	var lk *lockout
	if *password != "" && *maxTries > 0 {
		lk = newLockout(*maxTries)
	}
	tr := newTracker()
	srv := &http.Server{Handler: guard(hosts, newHandler(p, fs, br, *password, tr, lk, refreshEvery)), ReadHeaderTimeout: 10 * time.Second}
	started := time.Now()
	stop := func(reason string) {
		if *supervised {
			emit(map[string]any{"event": "stopped", "reason": reason})
		} else if reason == "idle" {
			fmt.Printf("Stopped: nothing happened for %s (-idle-timeout).\n", *idleTimeout)
		} else {
			fmt.Printf("Stopped: sharing ran for %s (-max-duration).\n", *maxDuration)
		}
		exit(0)
	}
	if *idleTimeout > 0 || *maxDuration > 0 {
		go func() {
			for range time.Tick(time.Second) {
				if r := stopReason(time.Since(started), tr.idleFor(), *maxDuration, *idleTimeout); r != "" {
					stop(r)
				}
			}
		}()
	}

	if *supervised {
		// Device list for the app; the change notification is coalesced so a burst of requests
		// sends one event. Devices going quiet are picked up by the periodic check.
		changed := make(chan struct{}, 1)
		tr.onChange = func() {
			select {
			case changed <- struct{}{}:
			default:
			}
		}
		go func() {
			last := ""
			tick := time.NewTicker(5 * time.Second)
			for {
				select {
				case <-changed:
				case <-tick.C:
				}
				list := tr.snapshot()
				b, _ := json.Marshal(clientsSignature(list))
				if string(b) != last {
					last = string(b)
					emit(map[string]any{"event": "clients", "clients": list})
				}
			}
		}()

		// "synced" tells the app the pad changed, for its menu bar icon. At most a few a second.
		go func() {
			for range synced {
				emit(map[string]any{"event": "synced"})
				time.Sleep(300 * time.Millisecond)
			}
		}()

		if lk != nil {
			lk.onLock = func(string) { emit(map[string]any{"event": "locked", "locked": lk.list()}) }
		}
		emit(map[string]any{
			"event": "ready", "version": version, "port": actualPort, "bind": *bind,
			"file": *file, "filesDir": *filesDir, "browse": *browseDir, "password": *password != "",
			"idleTimeout": idleTimeout.Seconds(), "maxDuration": maxDuration.Seconds(),
			"history": historyPath(hist), "historyLines": *historyLines, "maxPasswordTries": maxTriesIf(lk),
		})
		// The companion holds our stdin open and sends commands on it, one JSON object per line.
		// EOF means it quit or crashed, so don't outlive it.
		go func() {
			sc := bufio.NewScanner(os.Stdin)
			for sc.Scan() {
				var cmd struct{ Cmd, IP string }
				if json.Unmarshal(sc.Bytes(), &cmd) == nil && cmd.Cmd == "unlock" && lk != nil {
					lk.unlock(cmd.IP)
					emit(map[string]any{"event": "locked", "locked": lk.list()})
				}
			}
			exit(0)
		}()
		log.Fatal(srv.Serve(ln))
	}

	fmt.Printf("LANning Pad %s, saving to %s (shared files in %s)\n", version, *file, *filesDir)
	if *bind == "0.0.0.0" {
		for _, ip := range lanAddrs() {
			fmt.Printf("  http://%s:%d\n", ip, actualPort)
		}
	} else {
		fmt.Printf("  http://%s\n", net.JoinHostPort(*bind, fmt.Sprint(actualPort)))
	}
	if br != nil {
		fmt.Printf("Browse page (read-only): %s at /browse/\n", br.dir)
	}
	if *password != "" {
		fmt.Println("Password required (any username).")
	} else {
		fmt.Println("No password set: anyone on the network can read and edit the pad.")
	}
	if lk != nil {
		fmt.Printf("A device is locked out after %d different wrong passwords; type unlock here to let it try again.\n", *maxTries)
		lk.onLock = func(ip string) {
			fmt.Printf("%s Locked out %s after %d wrong passwords. Type unlock %s and press Return to let it try again.\n",
				time.Now().Format("15:04:05"), ip, *maxTries, ip)
		}
		go unlockPrompt(lk, os.Stdin)
	}
	if hist != nil {
		fmt.Printf("Earlier versions of the pad are kept in %s (last %d lines).\n", hist.path, hist.maxLines)
	}
	if *idleTimeout > 0 {
		fmt.Printf("Stops after %s with nothing edited, shared or downloaded.\n", *idleTimeout)
	}
	if *maxDuration > 0 {
		fmt.Printf("Stops at %s at the latest.\n", started.Add(*maxDuration).Format("15:04"))
	}
	fmt.Println("Press Ctrl+C to stop.")
	if !*quiet {
		var mu sync.Mutex
		announced := map[string]string{}
		tr.onChange = func() {
			mu.Lock()
			defer mu.Unlock()
			for _, c := range tr.snapshot() {
				line := describeClient(c)
				if c.Self || announced[c.IP] == line {
					continue
				}
				verb := "Connected"
				if _, ok := announced[c.IP]; ok {
					verb = "Details"
				}
				announced[c.IP] = line
				fmt.Printf("%s %s: %s\n", time.Now().Format("15:04:05"), verb, line)
			}
		}
	}

	if *open {
		host := *bind
		if host == "0.0.0.0" || host == "::" || host == "" {
			host = "localhost"
		}
		// The password is never put in the URL; the browser prompts for it.
		if err := openBrowser("http://" + net.JoinHostPort(host, fmt.Sprint(actualPort)) + "/"); err != nil {
			log.Printf("could not open a browser: %v", err)
		}
	}

	log.Fatal(srv.Serve(ln))
}

// clientsSignature is what the app shows; lastSeen changes every poll, so it's left out.
func clientsSignature(list []client) []string {
	out := make([]string, len(list))
	for i, c := range list {
		out[i] = fmt.Sprint(c.IP, c.Device, c.Hostname, c.MAC, c.Active)
	}
	return out
}

// describeClient is the terminal's one-line form: "192.168.1.20 (iPhone · Safari) jane-iphone.local 3a:…".
func describeClient(c client) string {
	s := c.IP + " (" + c.Device + ")"
	if c.Hostname != "" {
		s += " " + c.Hostname
	}
	if c.MAC != "" {
		s += " " + c.MAC
	}
	return s
}

var emitMu sync.Mutex

// emit writes one JSON event line for the Mac app. Events come from several goroutines,
// and a line can be longer than a pipe's atomic write size, so writes are serialized.
func emit(v map[string]any) {
	b, _ := json.Marshal(v)
	emitMu.Lock()
	defer emitMu.Unlock()
	os.Stdout.Write(append(b, '\n'))
}

// historySettle is how long the pad must go unchanged before its text goes in the history.
const historySettle = 5 * time.Second

func historyPath(h *history) string {
	if h == nil {
		return ""
	}
	return h.path
}

func maxTriesIf(l *lockout) int {
	if l == nil {
		return 0
	}
	return l.max
}

// unlockPrompt reads commands typed in the terminal: "unlock" (the only locked
// device, or list them), "unlock <ip>", "unlock all", or "locked".
func unlockPrompt(l *lockout, in io.Reader) {
	sc := bufio.NewScanner(in)
	for sc.Scan() {
		f := strings.Fields(sc.Text())
		if len(f) == 0 {
			continue
		}
		switch strings.ToLower(f[0]) {
		case "unlock":
			which := ""
			if len(f) > 1 {
				which = f[1]
			} else if list := l.list(); len(list) == 1 {
				which = list[0]
			}
			if which == "" {
				fmt.Println(lockedLine(l) + " Type unlock <address>, or unlock all.")
				continue
			}
			if done := l.unlock(which); len(done) > 0 {
				fmt.Printf("Unlocked %s: it can try the password again.\n", strings.Join(done, ", "))
			} else {
				fmt.Printf("%s isn't locked out.\n", which)
			}
		case "locked":
			fmt.Println(lockedLine(l))
		default:
			fmt.Println("Commands: unlock, unlock <address>, unlock all, locked.")
		}
	}
}

func lockedLine(l *lockout) string {
	list := l.list()
	if len(list) == 0 {
		return "No devices are locked out."
	}
	return "Locked out: " + strings.Join(list, ", ") + "."
}
