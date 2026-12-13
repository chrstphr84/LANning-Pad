// LANning Pad: one shared textarea for machines on the same network, synced by polling.
package main

import (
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
	"path/filepath"
	"runtime"
	"strings"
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

func main() {
	home, _ := os.UserHomeDir()
	port := flag.Int("port", 8001, "port to listen on")
	bind := flag.String("bind", "0.0.0.0", "address to listen on (127.0.0.1 = this machine only)")
	file := flag.String("file", filepath.Join(home, ".lanpad.txt"), "file the pad is saved to")
	password := flag.String("password", os.Getenv("LANPAD_PASSWORD"),
		"require this password in the browser (default $LANPAD_PASSWORD; empty = no password)")
	filesDir := flag.String("files-dir", filepath.Join(home, ".lanpad-files"), "folder shared files are staged in")
	maxFileMB := flag.Int64("max-file-mb", 1024, "largest file that can be shared, in MB")
	maxTotalMB := flag.Int64("max-total-mb", 4096, "total size of all shared files, in MB")
	keepFiles := flag.Duration("keep-files", 24*time.Hour, "remove shared files after this long (0 = keep until removed)")
	browseDir := flag.String("browse", "", "share this folder read-only on a Browse page (empty = off)")
	browseHidden := flag.Bool("browse-hidden", false, "include hidden files (names starting with .) on the Browse page")
	open := flag.Bool("open", false, "open the pad in this machine's default browser after starting")
	supervised := flag.Bool("supervised", false,
		"for the macOS companion: print JSON events on stdout and exit when stdin closes")
	showVersion := flag.Bool("version", false, "print version and exit")
	flag.Parse()

	if *showVersion {
		fmt.Println("lanpad", version)
		return
	}

	p, err := newPad(*file)
	if err != nil {
		log.Fatalf("read %s: %v", *file, err)
	}

	fs, err := newFileStore(*filesDir, *maxFileMB<<20, *maxTotalMB<<20, *keepFiles)
	if err != nil {
		log.Fatalf("files folder %s: %v", *filesDir, err)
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

	srv := &http.Server{Handler: newHandler(p, fs, br, *password), ReadHeaderTimeout: 10 * time.Second}

	if *supervised {
		emit(map[string]any{
			"event": "ready", "version": version, "port": actualPort, "bind": *bind,
			"file": *file, "filesDir": *filesDir, "browse": *browseDir, "password": *password != "",
		})
		// The companion holds our stdin open; EOF means it quit or crashed, so don't outlive it.
		go func() {
			io.Copy(io.Discard, os.Stdin)
			os.Exit(0)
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
	fmt.Println("Press Ctrl+C to stop.")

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

func emit(v map[string]any) {
	b, _ := json.Marshal(v)
	fmt.Println(string(b))
}
