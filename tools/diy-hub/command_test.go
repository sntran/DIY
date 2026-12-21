package main

import (
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// A command as a page seals it (assets/js/hub.js).
func sealed(t *testing.T, k *Keys, c map[string]any) string {
	t.Helper()
	if _, ok := c["t"]; !ok {
		c["t"] = time.Now().UnixMilli()
	}
	plain, _ := json.Marshal(c)
	nonce := make([]byte, 12)
	nonce[0] = byte(len(c["id"].(string)))
	return base64.RawURLEncoding.EncodeToString(k.sealCommand(nonce, plain))
}

func setupOf(t *testing.T, a *app) Setup {
	t.Helper()
	s, _ := a.info()["setup"].(Setup)
	return s
}

func TestCommands(t *testing.T) {
	fc := &fakeCloud{}
	cloud := httptest.NewServer(fc.handler(t))
	defer cloud.Close()
	a, _, path := newTestApp(t, cloud)
	cfg, _ := a.current()
	k, _ := KeysOf(cfg.Code)

	if a.info()["version"] != version || a.info()["setup"] != nil {
		t.Fatalf("%v", a.info())
	}

	// A sign-in: the hub finds the devices and their keys, and keeps no
	// password.
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "sign_in", "id": "c1", "maker": "pecron",
		"region": "na", "email": " me@example.com ", "password": "secret"})})
	s := setupOf(t, a)
	if s.ID != "c1" || s.State != "done" || len(s.Devices) != 3 || !s.Devices[0].OK || s.Devices[2].OK || s.Devices[0].Linked {
		t.Fatalf("%+v", s)
	}
	if strings.Contains(fmt.Sprint(a.info()), "MDEyMzQ1") {
		t.Fatal("the state has a key of a device")
	}

	// The same command again does nothing.
	fc.mu.Lock()
	calls := len(fc.paths)
	fc.mu.Unlock()
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "sign_in", "id": "c1", "maker": "pecron",
		"region": "na", "email": "me@example.com", "password": "secret"})})
	fc.mu.Lock()
	again := len(fc.paths)
	fc.mu.Unlock()
	if again != calls {
		t.Fatal("a command ran two times")
	}

	// Link the F5000: the hub keeps it in its config and reads it.
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "link", "id": "c2", "keys": []string{"5037CD3A3B91"}})})
	s = setupOf(t, a)
	if s.State != "done" || s.Cmd != "link" || !s.Devices[0].Linked || s.Devices[1].Linked {
		t.Fatalf("%+v", s)
	}
	if saved, _ := loadConfig(path); len(saved.Devices) != 1 || saved.Devices[0].AuthKey == "" {
		t.Fatalf("%+v", saved)
	}
	// Link it again with the second E3600: one copy of each.
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "link", "id": "c3", "keys": []string{"5037CD3A3B91", "AABBCCDDEE01"}})})
	if cfg, _ := a.current(); len(cfg.Devices) != 2 {
		t.Fatalf("%+v", cfg.Devices)
	}
	// Unlink the F5000.
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "unlink", "id": "c4", "keys": []string{"5037CD3A3B91"}})})
	if cfg, _ := a.current(); len(cfg.Devices) != 1 || cfg.Devices[0].DeviceKey != "AABBCCDDEE01" {
		t.Fatalf("%+v", cfg.Devices)
	}
	if s = setupOf(t, a); s.Devices[0].Linked || !s.Devices[1].Linked {
		t.Fatalf("%+v", s)
	}

	// A device with no key, and old candidates: no link.
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "link", "id": "c5", "keys": []string{"AABBCCDDEE02"}})})
	if s = setupOf(t, a); s.State != "failed" || !strings.Contains(s.Error, "Sign in again") || len(s.Devices) != 3 {
		t.Fatalf("%+v", s)
	}
	defer func(d time.Duration) { candidatesFor = d }(candidatesFor)
	candidatesFor = 0
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "link", "id": "c6", "keys": []string{"5037CD3A3B91"}})})
	if s = setupOf(t, a); s.State != "failed" {
		t.Fatalf("%+v", s)
	}

	// A wrong password, an incomplete sign-in, an unknown command.
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "sign_in", "id": "c7", "maker": "pecron",
		"region": "na", "email": "me@example.com", "password": "wrong"})})
	if s = setupOf(t, a); s.State != "failed" || !strings.Contains(s.Error, "sign-in") {
		t.Fatalf("%+v", s)
	}
	for i, c := range []map[string]any{
		{"cmd": "sign_in", "maker": "ecoflow", "region": "na", "email": "a", "password": "b"},
		{"cmd": "sign_in", "maker": "pecron", "region": "xx", "email": "a", "password": "b"},
		{"cmd": "sign_in", "maker": "pecron", "region": "na", "email": " ", "password": "b"},
	} {
		c["id"] = fmt.Sprintf("bad%d", i)
		a.commands(k, []string{sealed(t, k, c)})
		if s = setupOf(t, a); s.State != "failed" || !strings.Contains(s.Error, "not complete") {
			t.Fatalf("%v: %+v", c, s)
		}
	}
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "reboot", "id": "c8"})})
	if s = setupOf(t, a); s.State != "failed" || !strings.Contains(s.Error, "Update the hub") {
		t.Fatalf("%+v", s)
	}

	// Commands that do nothing: not base64url, not sealed with this code,
	// not JSON, with no id or a long id, too old, from the future.
	other, _ := KeysOf(testCode)
	before := setupOf(t, a)
	bad := []string{"%%%", sealed(t, other, map[string]any{"cmd": "reboot", "id": "x1"}),
		base64.RawURLEncoding.EncodeToString(k.sealCommand(make([]byte, 12), []byte("{"))),
		sealed(t, k, map[string]any{"cmd": "reboot", "id": ""}),
		sealed(t, k, map[string]any{"cmd": "reboot", "id": strings.Repeat("x", 65)}),
		sealed(t, k, map[string]any{"cmd": "reboot", "id": "x2", "t": time.Now().Add(-time.Hour).UnixMilli()}),
		sealed(t, k, map[string]any{"cmd": "reboot", "id": "x3", "t": time.Now().Add(time.Hour).UnixMilli()}),
		base64.RawURLEncoding.EncodeToString([]byte{2, 1, 2})}
	a.commands(k, bad)
	if after := setupOf(t, a); after.ID != before.ID {
		t.Fatalf("%+v", after)
	}

	// The hub keeps in mind only the last ids.
	defer func(n int) { maxSeen = n }(maxSeen)
	maxSeen = 2
	for i := range 3 {
		a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "reboot", "id": fmt.Sprintf("m%d", i)})})
	}
	a.mu.Lock()
	seen := len(a.seen)
	a.mu.Unlock()
	if seen != 2 {
		t.Fatalf("%d", seen)
	}
}

// The state has the part "hub", and the push gives the commands of the
// relay to the hub.
func TestPushCommands(t *testing.T) {
	code, _ := NewCode()
	k, _ := KeysOf(code)
	relay := &fakeRelay{keys: k}
	var got map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body := make([]byte, r.ContentLength)
		r.Body.Read(body)
		plain, _ := relay.keys.aead.Open(nil, body[1:13], body[13:], []byte(k.Home))
		json.Unmarshal(plain, &got)
		json.NewEncoder(w).Encode(map[string]any{"watched": false, "commands": []string{"a", "b"}})
	}))
	defer srv.Close()
	gotCommands := make(chan []string, 1)
	stop := make(chan struct{})
	go push(srv.Client(), srv.URL, k, newHub(nil), time.Millisecond, stop, pushHooks{
		info:     func() map[string]any { return map[string]any{"version": "9.9.9"} },
		commands: func(list []string) { gotCommands <- list },
	})
	select {
	case list := <-gotCommands:
		if len(list) != 2 {
			t.Fatalf("%v", list)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("no commands")
	}
	close(stop)
	if hub, _ := got["hub"].(map[string]any); hub["version"] != "9.9.9" {
		t.Fatalf("%v", got)
	}
}
