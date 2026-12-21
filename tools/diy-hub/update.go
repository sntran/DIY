package main

// The hub updates itself from the releases of the repository on GitHub,
// only when the person asks: a button on the page of the hub, or the
// button "Update the hub" in DIY (through the relay). The hub takes only a
// release of the repository (diy-hub-v<version>, newer than its version),
// over HTTPS, and checks the SHA-256 of the program with the file
// SHA256SUMS of the release. It tries the new program ("version") before
// it puts it in place, keeps the old one (diy-hub.old), and stops: the
// service (procd) starts the new program.

import (
	"bufio"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"time"
)

// The releases of the repository. A test gives a fake server.
var (
	releasesURL = "https://api.github.com/repos/sntran/DIY/releases?per_page=30"
	tagPrefix   = "diy-hub-v"
	maxProgram  = int64(64 << 20)
)

// asset is the name of the program of this computer in a release.
func asset() string { return "diy-hub-" + runtime.GOOS + "-" + runtime.GOARCH }

type release struct {
	Tag        string `json:"tag_name"`
	Draft      bool   `json:"draft"`
	Prerelease bool   `json:"prerelease"`
	Assets     []struct {
		Name string `json:"name"`
		URL  string `json:"browser_download_url"`
	} `json:"assets"`
}

func (r release) assetURL(name string) string {
	for _, a := range r.Assets {
		if a.Name == name {
			return a.URL
		}
	}
	return ""
}

// parseVersion reads "1.2.3". It gives false for another form, for
// example "dev".
func parseVersion(v string) ([3]int, bool) {
	var out [3]int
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

func newer(a, b [3]int) bool {
	for i := range a {
		if a[i] != b[i] {
			return a[i] > b[i]
		}
	}
	return false
}

// Update tells what a check found.
type Update struct {
	Current string `json:"current"`
	Latest  string `json:"latest,omitempty"`
	Updated bool   `json:"updated"`
}

// updater does one check at a time.
type updater struct {
	client *http.Client
	exe    string // the path of the program
	mu     sync.Mutex
}

// latest finds the newest release of the hub that has the program of this
// computer.
func (u *updater) latest(ctx context.Context) (release, string, error) {
	var list []release
	if err := u.getJSON(ctx, releasesURL, &list); err != nil {
		return release{}, "", err
	}
	var best release
	var bestV [3]int
	found := false
	for _, r := range list {
		v, ok := parseVersion(strings.TrimPrefix(r.Tag, tagPrefix))
		if r.Draft || r.Prerelease || !strings.HasPrefix(r.Tag, tagPrefix) || !ok ||
			r.assetURL(asset()) == "" || r.assetURL("SHA256SUMS") == "" {
			continue
		}
		if !found || newer(v, bestV) {
			best, bestV, found = r, v, true
		}
	}
	if !found {
		return release{}, "", errors.New("no release of the hub for this computer")
	}
	return best, strings.TrimPrefix(best.Tag, tagPrefix), nil
}

// check finds the newest release and, if it is newer, puts it in place.
func (u *updater) check(ctx context.Context) (Update, error) {
	if !u.mu.TryLock() {
		return Update{Current: version}, errors.New("a check runs now")
	}
	defer u.mu.Unlock()
	res := Update{Current: version}
	cur, ok := parseVersion(version)
	if !ok {
		return res, errors.New("this build of the hub has no version: it does not update itself")
	}
	r, latest, err := u.latest(ctx)
	if err != nil {
		return res, err
	}
	res.Latest = latest
	v, _ := parseVersion(latest)
	if !newer(v, cur) {
		return res, nil
	}
	want, err := u.sum(ctx, r.assetURL("SHA256SUMS"))
	if err != nil {
		return res, err
	}
	if err := u.install(ctx, r.assetURL(asset()), want, latest); err != nil {
		return res, err
	}
	res.Updated = true
	return res, nil
}

// sum reads the SHA-256 of the program in the file SHA256SUMS ("<hex>
// <name>" on each line, as sha256sum writes it).
func (u *updater) sum(ctx context.Context, url string) (string, error) {
	body, err := u.get(ctx, url, 64<<10)
	if err != nil {
		return "", err
	}
	sc := bufio.NewScanner(strings.NewReader(string(body)))
	for sc.Scan() {
		f := strings.Fields(sc.Text())
		if len(f) == 2 && strings.TrimPrefix(f[1], "*") == asset() && len(f[0]) == 64 {
			return strings.ToLower(f[0]), nil
		}
	}
	return "", errors.New("SHA256SUMS has no line for " + asset())
}

// install downloads the program, checks it, tries it, and puts it in
// place of the running program. The old program stays as diy-hub.old.
func (u *updater) install(ctx context.Context, url, want, latest string) error {
	data, err := u.get(ctx, url, maxProgram)
	if err != nil {
		return err
	}
	got := sha256.Sum256(data)
	if hex.EncodeToString(got[:]) != want {
		return errors.New("the SHA-256 of the program is not the one of the release")
	}
	fresh := u.exe + ".new"
	if err := os.WriteFile(fresh, data, 0o755); err != nil {
		return err
	}
	defer os.Remove(fresh)
	tctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	out, err := exec.CommandContext(tctx, fresh, "version").Output()
	if err != nil || strings.TrimSpace(string(out)) != latest {
		return fmt.Errorf("the new program does not run here (%q, %v)", strings.TrimSpace(string(out)), err)
	}
	// The running program keeps its file open: a rename does not stop it.
	old := u.exe + ".old"
	if err := os.Rename(u.exe, old); err != nil {
		return err
	}
	if err := os.Rename(fresh, u.exe); err != nil {
		os.Rename(old, u.exe)
		return err
	}
	return nil
}

func (u *updater) get(ctx context.Context, url string, limit int64) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, "GET", url, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "diy-hub/"+version)
	resp, err := u.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		return nil, fmt.Errorf("%s: HTTP %d", filepath.Base(req.URL.Path), resp.StatusCode)
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, limit+1))
	if err != nil {
		return nil, err
	}
	if int64(len(data)) > limit {
		return nil, errors.New("the file is too large")
	}
	return data, nil
}

func (u *updater) getJSON(ctx context.Context, url string, v any) error {
	data, err := u.get(ctx, url, 4<<20)
	if err != nil {
		return err
	}
	return json.Unmarshal(data, v)
}
