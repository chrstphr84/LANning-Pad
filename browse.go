package main

import (
	"cmp"
	"html/template"
	"log"
	"net/http"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"slices"
	"strings"
)

// browser serves one host-chosen folder read-only. All access goes through
// os.Root, which refuses any path, including a symlink target, outside the folder.
// Listings and direct URLs share one visibility check, so nothing that's hidden
// from a listing can be fetched by guessing its URL.
type browser struct {
	root       *os.Root
	dir        string
	showHidden bool
}

func newBrowser(dir string, showHidden bool) (*browser, error) {
	abs, err := filepath.Abs(dir)
	if err != nil {
		return nil, err
	}
	r, err := os.OpenRoot(abs)
	if err != nil {
		return nil, err
	}
	return &browser{root: r, dir: abs, showHidden: showHidden}, nil
}

func (b *browser) name() string { return filepath.Base(b.dir) }

// relPath turns the URL path under /browse/ into a root-relative path, or
// reports that it's not allowed.
func (b *browser) relPath(p string) (string, bool) {
	p = strings.Trim(p, "/")
	if p == "" {
		return ".", true
	}
	for _, seg := range strings.Split(p, "/") {
		if seg == "" || seg == "." || seg == ".." || strings.ContainsRune(seg, '\\') || strings.ContainsRune(seg, 0) {
			return "", false
		}
		if !b.showHidden && strings.HasPrefix(seg, ".") {
			return "", false
		}
	}
	return p, true
}

type browseEntry struct {
	Name, Href, Size, Modified string
	Dir                        bool
}

type crumb struct{ Name, Href string }

type browsePage struct {
	Folder  string
	Crumbs  []crumb
	Entries []browseEntry
	Hidden  int
}

var browseTmpl = template.Must(template.ParseFS(webFS, "web/browse.html"))

func (b *browser) handle(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	rel, ok := b.relPath(r.PathValue("path"))
	if !ok {
		http.Error(w, "Not found.", http.StatusNotFound)
		return
	}
	info, err := b.root.Stat(rel)
	if err != nil {
		http.Error(w, "Not found.", http.StatusNotFound)
		return
	}
	if info.IsDir() {
		// Folder URLs end in "/" so the listing's relative links resolve inside it.
		if !strings.HasSuffix(r.URL.Path, "/") {
			http.Redirect(w, r, r.URL.Path+"/", http.StatusMovedPermanently)
			return
		}
		b.list(w, rel)
		return
	}
	if !info.Mode().IsRegular() {
		http.Error(w, "Not found.", http.StatusNotFound)
		return
	}
	f, err := b.root.Open(rel)
	if err != nil {
		http.Error(w, "Not found.", http.StatusNotFound)
		return
	}
	defer f.Close()
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Disposition", contentDisposition(info.Name()))
	w.Header().Set("X-Content-Type-Options", "nosniff")
	http.ServeContent(w, r, "", info.ModTime(), f)
}

func (b *browser) list(w http.ResponseWriter, rel string) {
	d, err := b.root.Open(rel)
	if err != nil {
		http.Error(w, "Not found.", http.StatusNotFound)
		return
	}
	des, err := d.ReadDir(-1)
	d.Close()
	if err != nil {
		log.Printf("browse %s: %v", rel, err)
		http.Error(w, "The host couldn't read this folder.", http.StatusInternalServerError)
		return
	}

	page := browsePage{Folder: b.name()}
	page.Crumbs = append(page.Crumbs, crumb{b.name(), "/browse/"})
	if rel != "." {
		href := "/browse/"
		for _, seg := range strings.Split(rel, "/") {
			href += url.PathEscape(seg) + "/"
			page.Crumbs = append(page.Crumbs, crumb{seg, href})
		}
	}
	for _, de := range des {
		name := de.Name()
		if !b.showHidden && strings.HasPrefix(name, ".") {
			page.Hidden++
			continue
		}
		// Stat through the root: symlinks are resolved, and ones that lead
		// outside the folder (or nowhere) fail here and are left out.
		info, err := b.root.Stat(path.Join(rel, name))
		if err != nil || !(info.IsDir() || info.Mode().IsRegular()) {
			continue
		}
		e := browseEntry{Name: name, Dir: info.IsDir(), Href: "./" + url.PathEscape(name), Modified: info.ModTime().Format("Jan 2, 2006 3:04 PM")}
		if e.Dir {
			e.Href += "/"
			e.Size = "—"
		} else {
			e.Size = humanSize(info.Size())
		}
		page.Entries = append(page.Entries, e)
	}
	slices.SortFunc(page.Entries, func(a, b browseEntry) int {
		if a.Dir != b.Dir {
			if a.Dir {
				return -1
			}
			return 1
		}
		return cmp.Compare(strings.ToLower(a.Name), strings.ToLower(b.Name))
	})
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	if err := browseTmpl.Execute(w, page); err != nil {
		log.Printf("browse template: %v", err)
	}
}
