// Command signsums signs a release's SHA256SUMS with the LANning Pad release key, writing
// SHA256SUMS.sig (base64 Ed25519). lanpad -update checks it against the public key built
// into lanpad (releaseKey in update.go) before trusting any checksum.
//
//	go run ./release/signsums -generate      create the key, once; prints the public key
//	go run ./release/signsums dist/SHA256SUMS
//
// The private key lives outside the repo. Back it up: without it, new releases can't be
// signed and lanpad -update refuses them, until a lanpad built with a new key is installed by hand.
package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"flag"
	"fmt"
	"io/fs"
	"log"
	"os"
	"path/filepath"
	"strings"
)

func main() {
	log.SetFlags(0)
	home, _ := os.UserHomeDir()
	keyPath := flag.String("key", filepath.Join(home, ".config", "lanning-pad", "release-signing.key"), "private key file")
	generate := flag.Bool("generate", false, "create the private key (refuses to overwrite one) and print the public key")
	flag.Parse()

	if *generate {
		if _, err := os.Stat(*keyPath); err == nil {
			log.Fatalf("%s already exists; not replacing it", *keyPath)
		}
		pub, priv, err := ed25519.GenerateKey(rand.Reader)
		if err != nil {
			log.Fatal(err)
		}
		if err := os.MkdirAll(filepath.Dir(*keyPath), 0o700); err != nil {
			log.Fatal(err)
		}
		seed := base64.StdEncoding.EncodeToString(priv.Seed()) + "\n"
		if err := os.WriteFile(*keyPath, []byte(seed), 0o600); err != nil {
			log.Fatal(err)
		}
		fmt.Printf("Wrote %s\nPublic key (releaseKey in update.go): %s\n", *keyPath, base64.StdEncoding.EncodeToString(pub))
		return
	}

	if flag.NArg() != 1 {
		log.Fatal("usage: signsums [-key file] SHA256SUMS")
	}
	priv, err := loadKey(*keyPath)
	if err != nil {
		log.Fatal(err)
	}
	sums, err := os.ReadFile(flag.Arg(0))
	if err != nil {
		log.Fatal(err)
	}
	sig := base64.StdEncoding.EncodeToString(ed25519.Sign(priv, sums)) + "\n"
	if err := os.WriteFile(flag.Arg(0)+".sig", []byte(sig), 0o644); err != nil {
		log.Fatal(err)
	}
	fmt.Printf("Signed %s with key %s\n", flag.Arg(0), base64.StdEncoding.EncodeToString(priv.Public().(ed25519.PublicKey)))
}

func loadKey(path string) (ed25519.PrivateKey, error) {
	b, err := os.ReadFile(path)
	if errors.Is(err, fs.ErrNotExist) {
		return nil, fmt.Errorf("no release key at %s (restore it from your backup, or create one with -generate)", path)
	}
	if err != nil {
		return nil, err
	}
	seed, err := base64.StdEncoding.DecodeString(strings.TrimSpace(string(b)))
	if err != nil || len(seed) != ed25519.SeedSize {
		return nil, fmt.Errorf("%s isn't a release key", path)
	}
	return ed25519.NewKeyFromSeed(seed), nil
}
