package main

// The page of the hub on the home network. It shows the stations, and it
// does the setup: the sign-in to Pecron one time, and the link that pairs
// DIY with the hub. Only a device on the home network opens the page.

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// app runs the watchers and the push for one config. A new config (after
// the setup, or a new pairing code) stops them and starts new ones.
type app struct {
	path    string
	client  *http.Client // the cloud of Pecron and the relay of the app
	dial    Dialer
	regions map[string]Region

	upd     *updater
	restart func() // after an update: the service starts the new program

	mu      sync.Mutex
	cfg     *Config
	hub     *Hub
	stop    chan struct{}
	busy    bool      // a setup runs
	lastAsk time.Time // the last update that a page of DIY asked for
}

// The shortest time between two updates that pages of DIY ask for.
var askGap = 5 * time.Minute

func newApp(path string) *app {
	exe, _ := os.Executable()
	if real, err := filepath.EvalSymlinks(exe); err == nil {
		exe = real
	}
	return &app{path: path, client: &http.Client{Timeout: 20 * time.Second},
		dial: dialStation, regions: Regions,
		upd: &updater{client: &http.Client{Timeout: 3 * time.Minute}, exe: exe},
		restart: func() {
			log.Printf("updated: the service starts the new program")
			os.Exit(0)
		}}
}

// askUpdate checks for an update after a page of DIY asked for it.
func (a *app) askUpdate() {
	a.mu.Lock()
	if time.Since(a.lastAsk) < askGap {
		a.mu.Unlock()
		return
	}
	a.lastAsk = time.Now()
	a.mu.Unlock()
	go func() {
		res, err := a.upd.check(context.Background())
		log.Printf("update asked from DIY: %+v %v", res, err)
		if res.Updated {
			a.restart()
		}
	}()
}

// start stops the old watchers and starts the watchers and the push of
// the config.
func (a *app) start(cfg *Config) error {
	var k *Keys
	if cfg.Code != "" {
		var err error
		if k, err = KeysOf(cfg.Code); err != nil {
			return err
		}
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.stop != nil {
		close(a.stop)
	}
	if a.hub != nil {
		a.hub.end()
	}
	a.cfg, a.hub, a.stop = cfg, newHub(cfg.Devices), make(chan struct{})
	for _, d := range cfg.Devices {
		go watch(cfg, d, a.hub, a.dial, a.stop)
	}
	if k != nil && len(cfg.Devices) > 0 {
		go push(a.client, cfg.site(), k, a.hub, cfg.interval(), a.stop, a.askUpdate)
	}
	log.Printf("%d stations; app %s", len(cfg.Devices), cfg.site())
	return nil
}

func (a *app) close() {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.stop != nil {
		close(a.stop)
		a.stop = nil
	}
}

func (a *app) current() (*Config, *Hub) {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.cfg, a.hub
}

// localHost tells if the name in the Host header is a name of the home
// network. A web page on the internet can give its own name to the
// address of the router (DNS rebinding): then the browser sends that name,
// and the hub refuses it.
func localHost(host string) bool {
	if h, _, err := net.SplitHostPort(host); err == nil {
		host = h
	}
	host = strings.ToLower(strings.TrimSuffix(host, "."))
	if host == "" {
		return false
	}
	if ip := net.ParseIP(strings.Trim(host, "[]")); ip != nil {
		return ip.IsPrivate() || ip.IsLoopback() || ip.IsLinkLocalUnicast()
	}
	if !strings.Contains(host, ".") || host == "console.gl-inet.com" {
		return true
	}
	for _, s := range []string{".lan", ".local", ".home.arpa", ".internal"} {
		if strings.HasSuffix(host, s) {
			return true
		}
	}
	return false
}

// sameOrigin tells if a request that changes the hub comes from its own
// page. A body of JSON from another site needs a preflight, which the
// hub does not allow.
func sameOrigin(r *http.Request) bool {
	if !strings.HasPrefix(r.Header.Get("Content-Type"), "application/json") {
		return false
	}
	if o := r.Header.Get("Origin"); o != "" && o != "http://"+r.Host && o != "https://"+r.Host {
		return false
	}
	s := r.Header.Get("Sec-Fetch-Site")
	return s == "" || s == "same-origin"
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(code)
	json.NewEncoder(w).Encode(v)
}

// handler serves the page, the state (/state), the changes (/events), the
// hub (/pair), the setup (/setup), a new pairing code (/pair/new) and an
// update (/update).
func (a *app) handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /pair", func(w http.ResponseWriter, r *http.Request) {
		cfg, _ := a.current()
		link := ""
		if cfg.Code != "" {
			link = pairLink(cfg)
		}
		writeJSON(w, 200, map[string]any{"link": link, "stations": len(cfg.Devices), "version": version})
	})
	mux.HandleFunc("POST /pair/new", func(w http.ResponseWriter, r *http.Request) {
		if !sameOrigin(r) {
			writeJSON(w, 403, map[string]string{"error": "Open the page of the hub to do this."})
			return
		}
		old, _ := a.current()
		cfg := *old
		var err error
		if cfg.Code, err = NewCode(); err == nil {
			if err = saveConfig(a.path, &cfg); err == nil {
				err = a.start(&cfg)
			}
		}
		if err != nil {
			writeJSON(w, 500, map[string]string{"error": err.Error()})
			return
		}
		writeJSON(w, 200, map[string]string{"link": pairLink(&cfg)})
	})
	mux.HandleFunc("POST /setup", a.setup)
	mux.HandleFunc("POST /update", func(w http.ResponseWriter, r *http.Request) {
		if !sameOrigin(r) {
			writeJSON(w, 403, map[string]string{"error": "Open the page of the hub to do this."})
			return
		}
		res, err := a.upd.check(r.Context())
		out := map[string]any{"current": res.Current, "latest": res.Latest, "updated": res.Updated}
		if err != nil {
			out["error"] = err.Error()
		}
		writeJSON(w, 200, out)
		if res.Updated {
			go func() {
				time.Sleep(time.Second)
				a.restart()
			}()
		}
	})
	static, _ := fs.Sub(webFiles, "web")
	mux.Handle("GET /", http.FileServerFS(static))
	mux.HandleFunc("GET /state", func(w http.ResponseWriter, r *http.Request) {
		_, hub := a.current()
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		w.Write(hub.snapshot())
	})
	mux.HandleFunc("GET /events", func(w http.ResponseWriter, r *http.Request) {
		_, hub := a.current()
		flusher, ok := w.(http.Flusher)
		if !ok {
			http.Error(w, "no streaming", http.StatusInternalServerError)
			return
		}
		w.Header().Set("Content-Type", "text/event-stream")
		w.Header().Set("Cache-Control", "no-store")
		ch := hub.subscribe()
		defer hub.unsubscribe(ch)
		fmt.Fprintf(w, "data: %s\n\n", hub.snapshot())
		flusher.Flush()
		ping := time.NewTicker(25 * time.Second)
		defer ping.Stop()
		for {
			select {
			case <-r.Context().Done():
				return
			case data, open := <-ch:
				if !open {
					return
				}
				fmt.Fprintf(w, "data: %s\n\n", data)
				flusher.Flush()
			case <-ping.C:
				fmt.Fprint(w, ": ping\n\n")
				flusher.Flush()
			}
		}
	})
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !localHost(r.Host) {
			http.Error(w, "Open the hub with its address on the home network.", http.StatusMisdirectedRequest)
			return
		}
		w.Header().Set("X-Frame-Options", "DENY")
		w.Header().Set("Referrer-Policy", "no-referrer")
		mux.ServeHTTP(w, r)
	})
}

// setup signs in to Pecron with the email and the password from the
// page, keeps the keys of the stations and starts to read them. The hub
// keeps no password and no token.
func (a *app) setup(w http.ResponseWriter, r *http.Request) {
	if !sameOrigin(r) {
		writeJSON(w, 403, map[string]string{"error": "Open the page of the hub to do this."})
		return
	}
	var in struct {
		Region   string `json:"region"`
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&in); err != nil {
		writeJSON(w, 400, map[string]string{"error": "The form is not complete."})
		return
	}
	region, ok := a.regions[in.Region]
	email := strings.TrimSpace(in.Email)
	if !ok || email == "" || in.Password == "" {
		writeJSON(w, 400, map[string]string{"error": "Type the email and the password of the Pecron account."})
		return
	}
	a.mu.Lock()
	if a.busy {
		a.mu.Unlock()
		writeJSON(w, 409, map[string]string{"error": "A setup runs now. Wait for it."})
		return
	}
	a.busy = true
	old := a.cfg
	a.mu.Unlock()
	defer func() {
		a.mu.Lock()
		a.busy = false
		a.mu.Unlock()
	}()
	cfg, results, err := fetchConfig(region, email, in.Password, a.client, old)
	in.Password = ""
	if err == nil {
		if err = saveConfig(a.path, cfg); err == nil {
			err = a.start(cfg)
		}
	}
	if err != nil {
		writeJSON(w, 400, map[string]any{"error": err.Error(), "stations": results})
		return
	}
	writeJSON(w, 200, map[string]any{"stations": results})
}

// openConfig reads the config. With no file, it makes one with a pairing
// code and no station: the page then shows the setup.
func openConfig(path string) (*Config, error) {
	cfg, err := loadConfig(path)
	if !errors.Is(err, os.ErrNotExist) {
		return cfg, err
	}
	cfg = defaultConfig()
	if cfg.Code, err = NewCode(); err != nil {
		return nil, err
	}
	if err := saveConfig(path, cfg); err != nil {
		return nil, err
	}
	return cfg, nil
}
