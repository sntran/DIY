package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

// A fake relay, with the checks of relay.js. It opens each state with the
// keys, as a page does.
type fakeRelay struct {
	mu      sync.Mutex
	keys    *Keys
	states  [][]station
	watched bool
	fail    bool
}

func (f *fakeRelay) handler(t *testing.T) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		if f.fail {
			http.Error(w, `{"error":"x"}`, 500)
			return
		}
		home := strings.TrimPrefix(r.URL.Path, "/hub/")
		write := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
		sum := sha256.Sum256([]byte(write))
		if r.Method != "POST" || b64.EncodeToString(sum[:])[:22] != home || home != f.keys.Home {
			http.Error(w, `{"error":"key"}`, 403)
			return
		}
		body, _ := io.ReadAll(r.Body)
		if body[0] != 1 {
			t.Error("bad version")
		}
		plain, err := f.keys.aead.Open(nil, body[1:13], body[13:], []byte(home))
		if err != nil {
			t.Errorf("open: %v", err)
			return
		}
		var state struct {
			V        int       `json:"v"`
			Stations []station `json:"stations"`
		}
		json.Unmarshal(plain, &state)
		f.states = append(f.states, state.Stations)
		json.NewEncoder(w).Encode(map[string]bool{"watched": f.watched})
	}
}

func TestPush(t *testing.T) {
	k, _ := KeysOf(testCode)
	relay := &fakeRelay{keys: k, watched: true}
	srv := httptest.NewServer(relay.handler(t))
	defer srv.Close()

	hub := newHub([]DeviceConfig{{Name: "Home F5000", Model: "F5000LFP", DeviceKey: "5037CD3A3B91"}, {Name: "E3600LFP", Model: "E3600LFP", DeviceKey: "AABBCCDDEE01"}})
	now := time.Now()
	hub.record("5037CD3A3B91", map[string]any{"battery_percentage": 44.0, "total_input_power": 401.0, "total_output_power": 354.0,
		"dc_data_input_hm": map[string]any{"dc_input_power": 401.0}}, now)

	watched, err := sendState(srv.Client(), srv.URL+"/", k, hub, now)
	if err != nil || !watched {
		t.Fatalf("%v %v", watched, err)
	}
	got := relay.states[0]
	if len(got) != 2 || got[0].ID != "5037CD3A3B91" || !got[0].Online || *got[0].Battery != 44 || *got[0].Solar != 401 || got[1].Online || got[1].Battery != nil {
		t.Fatalf("stations %+v", got)
	}
	// Old data: not online.
	if _, err := sendState(srv.Client(), srv.URL, k, hub, now.Add(2*staleAfter)); err != nil || relay.states[1][0].Online {
		t.Fatalf("old data is online: %v", err)
	}
	// A wrong key.
	other, _ := KeysOf("dh1_" + strings.Repeat("B", 43))
	if _, err := sendState(srv.Client(), srv.URL, other, hub, now); err == nil || !strings.Contains(err.Error(), "403") {
		t.Fatalf("a wrong key: %v", err)
	}
	if _, err := sendState(srv.Client(), "http://127.0.0.1:1", k, hub, now); err == nil {
		t.Fatal("no relay gave no error")
	}
	if _, err := sendState(srv.Client(), "://bad", k, hub, now); err == nil {
		t.Fatal("a bad site gave no error")
	}

	// The loop: it sends at each read while a page looks, and it goes on
	// after an error.
	defer func(d time.Duration) { idleGap = d }(idleGap)
	idleGap = 20 * time.Millisecond
	relay.mu.Lock()
	relay.fail = true
	relay.mu.Unlock()
	stop := make(chan struct{})
	done := make(chan struct{})
	go func() { push(srv.Client(), srv.URL, k, hub, 10*time.Millisecond, stop); close(done) }()
	time.Sleep(60 * time.Millisecond)
	relay.mu.Lock()
	relay.fail = false
	n := len(relay.states)
	relay.mu.Unlock()
	deadline := time.Now().Add(3 * time.Second)
	for {
		relay.mu.Lock()
		m := len(relay.states)
		relay.mu.Unlock()
		if m >= n+3 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("the hub did not send again")
		}
		time.Sleep(5 * time.Millisecond)
	}
	relay.mu.Lock()
	relay.watched = false
	relay.mu.Unlock()
	time.Sleep(30 * time.Millisecond)
	close(stop)
	<-done
}

func TestPair(t *testing.T) {
	path := filepath.Join(t.TempDir(), "c.json")
	os.WriteFile(path, []byte(`{"devices":[{"name":"x","device_key":"k","auth_key":"a"}]}`), 0o600)
	var out bytes.Buffer
	if err := pair(path, false, "", &out); err != nil {
		t.Fatal(err)
	}
	cfg, _ := loadConfig(path)
	if cfg.Code == "" || !strings.Contains(out.String(), "https://diy.mkfifo.com/settings#hub="+cfg.Code) {
		t.Fatalf("%s", out.String())
	}
	first := cfg.Code
	pair(path, false, "", &out)
	if cfg, _ = loadConfig(path); cfg.Code != first {
		t.Fatal("the code changed with no -new")
	}
	pair(path, true, "", &out)
	if cfg, _ = loadConfig(path); cfg.Code == first {
		t.Fatal("-new kept the code")
	}
	// A different app, for example the preview of a branch.
	if err := pair(path, false, "http://x.test", &out); err == nil {
		t.Fatal("an http address gave no error")
	}
	out.Reset()
	if err := pair(path, false, "https://feat-x-diy.example.dev/", &out); err != nil {
		t.Fatal(err)
	}
	if cfg, _ = loadConfig(path); cfg.Site != "https://feat-x-diy.example.dev" || !strings.Contains(out.String(), "https://feat-x-diy.example.dev/settings#hub=") {
		t.Fatalf("site %q: %s", cfg.Site, out.String())
	}
	if err := pair(filepath.Join(t.TempDir(), "none.json"), false, "", &out); err == nil {
		t.Fatal("no config gave no error")
	}

	// The page of the hub gives the link.
	srv := httptest.NewServer(handler(newHub(cfg.Devices), cfg))
	defer srv.Close()
	resp, _ := http.Get(srv.URL + "/pair")
	var got map[string]string
	json.NewDecoder(resp.Body).Decode(&got)
	resp.Body.Close()
	if got["link"] != pairLink(cfg) {
		t.Fatalf("%v", got)
	}
	cfg.Code = ""
	srv2 := httptest.NewServer(handler(newHub(cfg.Devices), cfg))
	defer srv2.Close()
	resp, _ = http.Get(srv2.URL + "/pair")
	json.NewDecoder(resp.Body).Decode(&got)
	resp.Body.Close()
	if got["link"] != "" {
		t.Fatalf("%v", got)
	}
}
