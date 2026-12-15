package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"
)

const releasesAPI = "https://api.github.com/repos/chrstphr84/LANning-Pad/releases/latest"

type release struct {
	Tag     string `json:"tag_name"`
	HTMLURL string `json:"html_url"`
	Assets  []struct {
		Name string `json:"name"`
		URL  string `json:"browser_download_url"`
		Size int64  `json:"size"`
	} `json:"assets"`
}

// assetName is the release file holding the lanpad binary for this platform.
func assetName(goos, goarch string) string {
	switch goos {
	case "darwin":
		return "lanpad-macos" // universal: Apple silicon and Intel
	case "windows":
		return "lanpad-windows-" + goarch + ".exe"
	default:
		return "lanpad-" + goos + "-" + goarch
	}
}

// newerVersion reports whether release tag "v1.2.3" is newer than current "1.2.0".
// Anything unparsable counts as not newer, so a bad tag never triggers an update.
func newerVersion(tag, current string) bool {
	a, okA := parseVersion(tag)
	b, okB := parseVersion(current)
	if !okA || !okB {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return a[i] > b[i]
		}
	}
	return false
}

func parseVersion(v string) ([3]int, bool) {
	var out [3]int
	v = strings.TrimPrefix(strings.TrimSpace(v), "v")
	if i := strings.IndexAny(v, "-+"); i >= 0 {
		v = v[:i]
	}
	parts := strings.Split(v, ".")
	if len(parts) != 3 {
		return out, false
	}
	for i, p := range parts {
		n, err := strconv.Atoi(p)
		if err != nil || n < 0 {
			return out, false
		}
		out[i] = n
	}
	return out, true
}

// trustedDownload limits downloads to GitHub's own hosts, whatever the API response says.
func trustedDownload(raw string) bool {
	u, err := url.Parse(raw)
	if err != nil || u.Scheme != "https" {
		return false
	}
	h := u.Hostname()
	return h == "github.com" || strings.HasSuffix(h, ".githubusercontent.com")
}

type updater struct {
	api     string
	client  *http.Client
	current string
	exe     string // path of the binary to replace
	goos    string
	goarch  string
	out     io.Writer
	trusted func(string) bool
}

func newUpdater(out io.Writer) (*updater, error) {
	exe, err := os.Executable()
	if err != nil {
		return nil, err
	}
	if resolved, err := filepath.EvalSymlinks(exe); err == nil {
		exe = resolved
	}
	return &updater{
		api: releasesAPI, client: &http.Client{Timeout: 5 * time.Minute},
		current: version, exe: exe, goos: runtime.GOOS, goarch: runtime.GOARCH, out: out, trusted: trustedDownload,
	}, nil
}

func (u *updater) latest(ctx context.Context) (*release, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u.api, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("User-Agent", "lanpad/"+u.current)
	resp, err := u.client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("couldn't reach GitHub: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNotFound {
		return nil, errors.New("no releases have been published yet")
	}
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("GitHub answered %s", resp.Status)
	}
	var r release
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&r); err != nil {
		return nil, fmt.Errorf("couldn't read the release: %w", err)
	}
	return &r, nil
}

// run checks for a newer release and, unless checkOnly, replaces this binary with it.
func (u *updater) run(ctx context.Context, checkOnly bool) error {
	r, err := u.latest(ctx)
	if err != nil {
		return err
	}
	if !newerVersion(r.Tag, u.current) {
		fmt.Fprintf(u.out, "lanpad %s is up to date.\n", u.current)
		return nil
	}
	latest := strings.TrimPrefix(r.Tag, "v")
	if checkOnly {
		fmt.Fprintf(u.out, "lanpad %s is available (you have %s). Run lanpad -update to install it.\n%s\n", latest, u.current, r.HTMLURL)
		return nil
	}
	name := assetName(u.goos, u.goarch)
	var src string
	var size int64
	for _, a := range r.Assets {
		if a.Name == name {
			src, size = a.URL, a.Size
		}
	}
	if src == "" {
		return fmt.Errorf("release %s has no %s download; get it from %s", latest, name, r.HTMLURL)
	}
	if !u.trusted(src) {
		return fmt.Errorf("refusing to download from %s", src)
	}
	fmt.Fprintf(u.out, "Downloading lanpad %s…\n", latest)

	// Write next to the binary so the final rename stays on one filesystem.
	tmp, err := os.CreateTemp(filepath.Dir(u.exe), ".lanpad-update-*")
	if err != nil {
		return permissionHint(err, u.exe)
	}
	defer os.Remove(tmp.Name())
	if err := u.download(ctx, src, size, tmp); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if err := os.Chmod(tmp.Name(), 0o755); err != nil {
		return err
	}
	if u.goos == "windows" {
		// A running .exe can't be replaced, but it can be renamed out of the way.
		old := u.exe + ".old"
		os.Remove(old)
		if err := os.Rename(u.exe, old); err != nil {
			return permissionHint(err, u.exe)
		}
	}
	if err := os.Rename(tmp.Name(), u.exe); err != nil {
		return permissionHint(err, u.exe)
	}
	fmt.Fprintf(u.out, "Updated %s from %s to %s.\n", u.exe, u.current, latest)
	return nil
}

func (u *updater) download(ctx context.Context, src string, size int64, dst io.Writer) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, src, nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", "lanpad/"+u.current)
	resp, err := u.client.Do(req)
	if err != nil {
		return fmt.Errorf("download failed: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("download failed: %s", resp.Status)
	}
	n, err := io.Copy(dst, io.LimitReader(resp.Body, 512<<20))
	if err != nil {
		return fmt.Errorf("download failed: %w", err)
	}
	if size > 0 && n != size {
		return fmt.Errorf("download was cut short (%d of %d bytes)", n, size)
	}
	return nil
}

func permissionHint(err error, exe string) error {
	if errors.Is(err, os.ErrPermission) {
		return fmt.Errorf("can't write to %s; run sudo lanpad -update", filepath.Dir(exe))
	}
	return err
}
