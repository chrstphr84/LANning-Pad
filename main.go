// LANning Pad: one shared textarea for machines on the same network, synced by polling.
package main

import (
	_ "embed"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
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
	open := flag.Bool("open", false, "open the pad in this machine's default browser after starting")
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

	if *open {
		host := *bind
		if host == "0.0.0.0" || host == "::" || host == "" {
			host = "localhost"
		}
		// The password is never put in the URL; the browser prompts for it.
		if err := openBrowser("http://" + net.JoinHostPort(host, fmt.Sprint(*port)) + "/"); err != nil {
			log.Printf("could not open a browser: %v", err)
		}
	}

	srv := &http.Server{Handler: newHandler(p, *password), ReadHeaderTimeout: 10 * time.Second}
	log.Fatal(srv.Serve(ln))
}
