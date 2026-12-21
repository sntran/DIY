package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

// A fake GitHub: releases, with a program (a script that says its
// version) and SHA256SUMS.
type fakeGitHub struct {
	mu       sync.Mutex
	releases []map[string]any
	files    map[string]string
	status   int
}

func (f *fakeGitHub) handler() http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		if f.status != 0 {
			w.WriteHeader(f.status)
			return
		}
		if r.URL.Path == "/releases" {
			json.NewEncoder(w).Encode(f.releases)
			return
		}
		body, ok := f.files[r.URL.Path]
		if !ok {
			http.NotFound(w, r)
			return
		}
		fmt.Fprint(w, body)
	}
}

func script(v string) string { return "#!/bin/sh\necho " + v + "\n" }

func sumOf(s string) string {
	h := sha256.Sum256([]byte(s))
	return hex.EncodeToString(h[:])
}

// add adds a release with the program of this computer.
func (f *fakeGitHub) add(base, tag, program, sums string, extra map[string]any) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.files == nil {
		f.files = map[string]string{}
	}
	f.files["/"+tag+"/"+asset()] = program
	f.files["/"+tag+"/SHA256SUMS"] = sums
	r := map[string]any{"tag_name": tag, "assets": []map[string]string{
		{"name": asset(), "browser_download_url": base + "/" + tag + "/" + asset()},
		{"name": "SHA256SUMS", "browser_download_url": base + "/" + tag + "/SHA256SUMS"},
	}}
	for k, v := range extra {
		r[k] = v
	}
	f.releases = append(f.releases, r)
}

func withVersion(t *testing.T, v string) {
	t.Helper()
	old := version
	version = v
	t.Cleanup(func() { version = old })
}

func newUpdater(t *testing.T, gh *httptest.Server) *updater {
	t.Helper()
	old := releasesURL
	releasesURL = gh.URL + "/releases"
	t.Cleanup(func() { releasesURL = old })
	exe := filepath.Join(t.TempDir(), "diy-hub")
	os.WriteFile(exe, []byte(script("0.2.0")), 0o755)
	return &updater{client: gh.Client(), exe: exe}
}

func TestUpdate(t *testing.T) {
	withVersion(t, "0.2.0")
	gh := &fakeGitHub{}
	srv := httptest.NewServer(gh.handler())
	defer srv.Close()
	u := newUpdater(t, srv)
	ctx := context.Background()

	// No release yet.
	if _, err := u.check(ctx); err == nil || !strings.Contains(err.Error(), "no release") {
		t.Fatalf("%v", err)
	}
	// The same version: nothing to do.
	gh.add(srv.URL, "diy-hub-v0.2.0", script("0.2.0"), sumOf(script("0.2.0"))+"  "+asset()+"\n", nil)
	if res, err := u.check(ctx); err != nil || res.Updated || res.Latest != "0.2.0" {
		t.Fatalf("%+v %v", res, err)
	}
	// Releases that the hub does not take: a draft, a prerelease, another
	// tag, and a version that is not x.y.z.
	gh.add(srv.URL, "diy-hub-v9.0.0", script("9.0.0"), sumOf(script("9.0.0"))+"  "+asset()+"\n", map[string]any{"draft": true})
	gh.add(srv.URL, "diy-hub-v8.0.0", script("8.0.0"), sumOf(script("8.0.0"))+"  "+asset()+"\n", map[string]any{"prerelease": true})
	gh.add(srv.URL, "other-v7.0.0", script("7.0.0"), sumOf(script("7.0.0"))+"  "+asset()+"\n", nil)
	gh.add(srv.URL, "diy-hub-vnext", script("x"), "", nil)
	if res, err := u.check(ctx); err != nil || res.Updated || res.Latest != "0.2.0" {
		t.Fatalf("%+v %v", res, err)
	}

	// A newer release with a wrong SHA-256: the program stays.
	gh.add(srv.URL, "diy-hub-v0.3.0", script("0.3.0"), strings.Repeat("0", 64)+"  "+asset()+"\n", nil)
	if _, err := u.check(ctx); err == nil || !strings.Contains(err.Error(), "SHA-256") {
		t.Fatalf("%v", err)
	}
	// A newer release with no line for this computer.
	gh.add(srv.URL, "diy-hub-v0.4.0", script("0.4.0"), sumOf(script("0.4.0"))+"  diy-hub-other\n", nil)
	if _, err := u.check(ctx); err == nil || !strings.Contains(err.Error(), "no line") {
		t.Fatalf("%v", err)
	}
	// A newer program that says another version: it does not run here.
	gh.add(srv.URL, "diy-hub-v0.5.0", script("0.4.9"), sumOf(script("0.4.9"))+" *"+asset()+"\n", nil)
	if _, err := u.check(ctx); err == nil || !strings.Contains(err.Error(), "does not run") {
		t.Fatalf("%v", err)
	}
	if data, _ := os.ReadFile(u.exe); string(data) != script("0.2.0") {
		t.Fatal("a failed update changed the program")
	}

	// A good release: the new program is in place, the old one is kept.
	gh.add(srv.URL, "diy-hub-v0.6.0", script("0.6.0"), "other  x\n"+sumOf(script("0.6.0"))+"  "+asset()+"\n", nil)
	res, err := u.check(ctx)
	if err != nil || !res.Updated || res.Latest != "0.6.0" || res.Current != "0.2.0" {
		t.Fatalf("%+v %v", res, err)
	}
	if data, _ := os.ReadFile(u.exe); string(data) != script("0.6.0") {
		t.Fatal("the new program is not in place")
	}
	if data, _ := os.ReadFile(u.exe + ".old"); string(data) != script("0.2.0") {
		t.Fatal("the old program is not kept")
	}
	if _, err := os.Stat(u.exe + ".new"); !os.IsNotExist(err) {
		t.Fatal("the new file stays")
	}
}

func TestUpdateErrors(t *testing.T) {
	gh := &fakeGitHub{}
	srv := httptest.NewServer(gh.handler())
	defer srv.Close()
	u := newUpdater(t, srv)
	ctx := context.Background()

	withVersion(t, "dev")
	if _, err := u.check(ctx); err == nil || !strings.Contains(err.Error(), "no version") {
		t.Fatalf("%v", err)
	}
	version = "0.2.0"
	gh.status = 500
	if _, err := u.check(ctx); err == nil || !strings.Contains(err.Error(), "500") {
		t.Fatalf("%v", err)
	}
	gh.status = 0
	// A file that is too large.
	defer func(n int64) { maxProgram = n }(maxProgram)
	maxProgram = 4
	gh.add(srv.URL, "diy-hub-v0.3.0", script("0.3.0"), sumOf(script("0.3.0"))+"  "+asset()+"\n", nil)
	if _, err := u.check(ctx); err == nil || !strings.Contains(err.Error(), "too large") {
		t.Fatalf("%v", err)
	}
	maxProgram = 64 << 20
	// The program is missing on the server.
	gh.mu.Lock()
	delete(gh.files, "/diy-hub-v0.3.0/"+asset())
	gh.mu.Unlock()
	if _, err := u.check(ctx); err == nil || !strings.Contains(err.Error(), "404") {
		t.Fatalf("%v", err)
	}
	// SHA256SUMS is missing on the server.
	gh.mu.Lock()
	delete(gh.files, "/diy-hub-v0.3.0/SHA256SUMS")
	gh.mu.Unlock()
	if _, err := u.check(ctx); err == nil {
		t.Fatal("no error")
	}
	// The folder of the program cannot take the new file.
	gh.add(srv.URL, "diy-hub-v0.4.0", script("0.4.0"), sumOf(script("0.4.0"))+"  "+asset()+"\n", nil)
	u2 := &updater{client: srv.Client(), exe: filepath.Join(t.TempDir(), "no", "diy-hub")}
	if _, err := u2.check(ctx); err == nil {
		t.Fatal("no error")
	}
	// One check at a time.
	u.mu.Lock()
	if _, err := u.check(ctx); err == nil || !strings.Contains(err.Error(), "runs now") {
		t.Fatalf("%v", err)
	}
	u.mu.Unlock()
	// A bad address.
	if _, err := u.get(ctx, "://bad", 10); err == nil {
		t.Fatal("no error")
	}
	if err := u.getJSON(ctx, srv.URL+"/diy-hub-v0.4.0/SHA256SUMS", &[]release{}); err == nil {
		t.Fatal("no error")
	}
}

func TestVersions(t *testing.T) {
	for _, v := range []string{"dev", "1.2", "1.2.x", "1.-2.3", ""} {
		if _, ok := parseVersion(v); ok {
			t.Errorf("%q", v)
		}
	}
	a, _ := parseVersion("0.10.0")
	b, _ := parseVersion("0.9.9")
	if !newer(a, b) || newer(b, a) || newer(a, a) {
		t.Fatal("order")
	}
}

func TestPageUpdate(t *testing.T) {
	withVersion(t, "0.2.0")
	gh := &fakeGitHub{}
	ghSrv := httptest.NewServer(gh.handler())
	defer ghSrv.Close()
	a, srv, _ := newTestApp(t, nil)
	a.upd = newUpdater(t, ghSrv)
	restarted := make(chan bool, 1)
	a.restart = func() { restarted <- true }

	if code, _ := post(t, srv.URL+"/update", `{}`, map[string]string{"Origin": "https://evil.example"}); code != 403 {
		t.Fatalf("%d", code)
	}
	if code, got := post(t, srv.URL+"/update", `{}`, nil); code != 200 || got["error"] == nil || got["current"] != "0.2.0" {
		t.Fatalf("%d %v", code, got)
	}
	gh.add(ghSrv.URL, "diy-hub-v0.3.0", script("0.3.0"), sumOf(script("0.3.0"))+"  "+asset()+"\n", nil)
	if code, got := post(t, srv.URL+"/update", `{}`, nil); code != 200 || got["updated"] != true || got["latest"] != "0.3.0" {
		t.Fatalf("%d %v", code, got)
	}
	select {
	case <-restarted:
	case <-time.After(3 * time.Second):
		t.Fatal("no restart")
	}
	if got := getPair(t, srv); got["version"] != "0.2.0" {
		t.Fatalf("%v", got)
	}
}

// The relay tells the hub that a page of DIY asked for an update.
func TestUpdateFromDIY(t *testing.T) {
	withVersion(t, "0.2.0")
	gh := &fakeGitHub{}
	ghSrv := httptest.NewServer(gh.handler())
	defer ghSrv.Close()
	gh.add(ghSrv.URL, "diy-hub-v0.3.0", script("0.3.0"), sumOf(script("0.3.0"))+"  "+asset()+"\n", nil)
	a := newApp(filepath.Join(t.TempDir(), "c.json"))
	a.upd = newUpdater(t, ghSrv)
	restarted := make(chan bool, 4)
	a.restart = func() { restarted <- true }

	code, _ := NewCode()
	k, _ := KeysOf(code)
	asks := 0
	relaySrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		asks++
		json.NewEncoder(w).Encode(map[string]bool{"watched": false, "update": asks == 1})
	}))
	defer relaySrv.Close()
	answer, err := sendState(relaySrv.Client(), relaySrv.URL, k, newHub(nil), time.Now(), nil)
	if err != nil || !answer.Update {
		t.Fatalf("%+v %v", answer, err)
	}
	a.askUpdate()
	select {
	case <-restarted:
	case <-time.After(3 * time.Second):
		t.Fatal("no restart")
	}
	// A second ask soon after does nothing.
	a.askUpdate()
	select {
	case <-restarted:
		t.Fatal("a second update")
	case <-time.After(100 * time.Millisecond):
	}

	// push calls ask when the relay says so.
	called := make(chan bool, 1)
	stop := make(chan struct{})
	asks = 0
	go push(relaySrv.Client(), relaySrv.URL, k, newHub(nil), time.Millisecond, stop, pushHooks{ask: func() { called <- true }})
	select {
	case <-called:
	case <-time.After(3 * time.Second):
		t.Fatal("push did not ask")
	}
	close(stop)
}

// The hub installs a new release by itself, once in a day, unless its
// config says no.
func TestAutoUpdates(t *testing.T) {
	withVersion(t, "0.2.0")
	first, every := autoFirst, autoEvery
	autoFirst, autoEvery = 10*time.Millisecond, 10*time.Millisecond
	t.Cleanup(func() { autoFirst, autoEvery = first, every })
	gh := &fakeGitHub{}
	ghSrv := httptest.NewServer(gh.handler())
	defer ghSrv.Close()

	a := newApp(filepath.Join(t.TempDir(), "c.json"))
	a.upd = newUpdater(t, ghSrv)
	restarted := make(chan bool, 4)
	a.restart = func() { restarted <- true }

	// No: the config says no, so the hub does not look.
	no := false
	cfg := defaultConfig()
	cfg.AutoUpdate = &no
	if err := a.start(cfg); err != nil {
		t.Fatal(err)
	}
	gh.add(ghSrv.URL, "diy-hub-v0.3.0", script("0.3.0"), sumOf(script("0.3.0"))+"  "+asset()+"\n", nil)
	stop := make(chan struct{})
	done := make(chan bool)
	go func() { a.autoUpdates(stop); done <- true }()
	select {
	case <-restarted:
		t.Fatal("an update that the config does not let")
	case <-time.After(100 * time.Millisecond):
	}
	close(stop)
	<-done

	// Yes: with no value, the hub installs the release and stops the loop.
	if err := a.start(defaultConfig()); err != nil {
		t.Fatal(err)
	}
	go func() { a.autoUpdates(make(chan struct{})); done <- true }()
	select {
	case <-restarted:
	case <-time.After(3 * time.Second):
		t.Fatal("no restart")
	}
	<-done
	a.close()
}
