package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// A hub with no station, as after the install. It sends to a site that
// does not answer, so the tests send nothing to the internet.
func newTestApp(t *testing.T, cloud *httptest.Server) (*app, *httptest.Server, string) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "diy-hub.json")
	cfg, err := openConfig(path)
	if err != nil {
		t.Fatal(err)
	}
	cfg.Site = "http://127.0.0.1:1"
	saveConfig(path, cfg)
	a := newApp(path)
	if cloud != nil {
		a.client = cloud.Client()
		a.regions = map[string]Region{"na": {BaseURL: cloud.URL, Domains: []Domain{{"D1", "S1"}, {"D2", "S2"}}}}
	}
	if err := a.start(cfg); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(a.close)
	srv := httptest.NewServer(a.handler())
	t.Cleanup(srv.Close)
	return a, srv, path
}

func post(t *testing.T, url, body string, header map[string]string) (int, map[string]any) {
	t.Helper()
	req, _ := http.NewRequest("POST", url, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	for k, v := range header {
		req.Header.Set(k, v)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var got map[string]any
	json.NewDecoder(resp.Body).Decode(&got)
	return resp.StatusCode, got
}

func getPair(t *testing.T, srv *httptest.Server) map[string]any {
	t.Helper()
	resp, err := http.Get(srv.URL + "/pair")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var got map[string]any
	json.NewDecoder(resp.Body).Decode(&got)
	return got
}

func TestPageSetup(t *testing.T) {
	fc := &fakeCloud{}
	cloud := httptest.NewServer(fc.handler(t))
	defer cloud.Close()
	a, srv, path := newTestApp(t, cloud)

	// After the install: a code, no station.
	got := getPair(t, srv)
	cfg, _ := a.current()
	if got["stations"] != 0.0 || got["link"] != pairLink(cfg) || !strings.Contains(got["link"].(string), "#hub=dh1_") {
		t.Fatalf("%v", got)
	}

	// The form is not complete.
	for _, body := range []string{`{`, `{"region":"na","email":"me@example.com"}`, `{"region":"xx","email":"a","password":"b"}`} {
		if code, got := post(t, srv.URL+"/setup", body, nil); code != 400 || got["error"] == "" {
			t.Fatalf("%s: %d %v", body, code, got)
		}
	}
	// A wrong password.
	if code, got := post(t, srv.URL+"/setup", `{"region":"na","email":"me@example.com","password":"wrong"}`, nil); code != 400 || !strings.Contains(got["error"].(string), "sign-in") {
		t.Fatalf("%d %v", code, got)
	}

	code, res := post(t, srv.URL+"/setup", `{"region":"na","email":" me@example.com ","password":"secret"}`, map[string]string{"Origin": srv.URL})
	if code != 200 {
		t.Fatalf("%d %v", code, res)
	}
	stations := res["stations"].([]any)
	if len(stations) != 3 || stations[0].(map[string]any)["ok"] != true || stations[2].(map[string]any)["ok"] != false {
		t.Fatalf("%v", res)
	}
	if got := getPair(t, srv); got["stations"] != 2.0 {
		t.Fatalf("%v", got)
	}
	data, _ := os.ReadFile(path)
	if strings.Contains(string(data), "secret") || strings.Contains(string(data), "tok") || !strings.Contains(string(data), "127.0.0.1:1") {
		t.Fatalf("config: %s", data)
	}
	if cfg2, _ := a.current(); cfg2.Code != cfg.Code {
		t.Fatal("the setup changed the pairing code")
	}
	resp, _ := http.Get(srv.URL + "/state")
	var state struct{ Stations []State }
	json.NewDecoder(resp.Body).Decode(&state)
	resp.Body.Close()
	if len(state.Stations) != 2 {
		t.Fatalf("state: %+v", state)
	}

	// A new pairing code: the old link stops.
	code, res = post(t, srv.URL+"/pair/new", `{}`, nil)
	cfg3, _ := a.current()
	if code != 200 || cfg3.Code == cfg.Code || res["link"] != pairLink(cfg3) || len(cfg3.Devices) != 2 {
		t.Fatalf("%d %v", code, res)
	}
	if saved, _ := loadConfig(path); saved.Code != cfg3.Code {
		t.Fatal("the new code is not saved")
	}

	// A setup runs: a second one waits.
	a.mu.Lock()
	a.busy = true
	a.mu.Unlock()
	if code, _ := post(t, srv.URL+"/setup", `{"region":"na","email":"me@example.com","password":"secret"}`, nil); code != 409 {
		t.Fatalf("busy: %d", code)
	}
	a.mu.Lock()
	a.busy = false
	a.mu.Unlock()

	// A cloud with no station, or with no key for any station.
	fc.noDevices = true
	if code, got := post(t, srv.URL+"/setup", `{"region":"na","email":"me@example.com","password":"secret"}`, nil); code != 400 || !strings.Contains(got["error"].(string), "no station") {
		t.Fatalf("%d %v", code, got)
	}
}

func TestPageRefusesOtherSites(t *testing.T) {
	_, srv, _ := newTestApp(t, nil)
	for _, h := range []map[string]string{
		{"Origin": "https://evil.example"},
		{"Sec-Fetch-Site": "cross-site"},
		{"Content-Type": "text/plain"},
	} {
		for _, p := range []string{"/setup", "/pair/new"} {
			if code, _ := post(t, srv.URL+p, `{}`, h); code != 403 {
				t.Fatalf("%s %v: %d", p, h, code)
			}
		}
	}
	// A name from the internet for the address of the router.
	req, _ := http.NewRequest("GET", srv.URL+"/pair", nil)
	req.Host = "rebind.evil.example:8787"
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusMisdirectedRequest {
		t.Fatalf("%d", resp.StatusCode)
	}
}

func TestLocalHost(t *testing.T) {
	for host, want := range map[string]bool{
		"192.168.8.1:8787": true, "10.0.0.2": true, "[::1]:8787": true, "localhost:8787": true,
		"flint2.lan": true, "hub.local.": true, "router.home.arpa": true, "console.gl-inet.com:8787": true,
		"8.8.8.8": false, "example.com": false, "": false, "evil.example:8787": false,
	} {
		if localHost(host) != want {
			t.Errorf("%q: want %v", host, want)
		}
	}
}

func TestOpenConfigErrors(t *testing.T) {
	dir := t.TempDir()
	bad := filepath.Join(dir, "bad.json")
	os.WriteFile(bad, []byte(`{`), 0o600)
	if _, err := openConfig(bad); err == nil {
		t.Fatal("bad JSON gave no error")
	}
	if _, err := openConfig(filepath.Join(dir, "no", "dir.json")); err == nil {
		t.Fatal("a missing folder gave no error")
	}
}

func TestNewConfigEndsTheStreams(t *testing.T) {
	a, srv, _ := newTestApp(t, nil)
	resp, err := http.Get(srv.URL + "/events")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	buf := make([]byte, 512)
	if n, _ := resp.Body.Read(buf); !strings.HasPrefix(string(buf[:n]), "data: {") {
		t.Fatalf("%q", buf[:n])
	}
	cfg, _ := a.current()
	a.start(cfg)
	// The stream ends: the page opens a new one.
	for {
		if _, err := resp.Body.Read(buf); err != nil {
			break
		}
	}
}
