package main

// The commands of the app to the hub (docs/design.md, "The home hub"). The
// app is in charge: a page of the app pairs with the hub, then links the
// devices of an account of the person to the hub. A page seals each
// command with the pairing code and sends it to the relay; the relay gives
// it to the hub in its next answer. The relay cannot read a command.
//
//   - sign_in: the hub signs in to the account of a maker (Pecron today)
//     with the email and the password of the command, one time. It finds
//     the devices of the account and their keys, and keeps them in its
//     memory as candidates. It keeps no password and no token.
//   - link: the hub keeps the candidates with these device keys in its
//     config, and reads them.
//   - unlink: the hub stops reading the devices with these keys.
//
// The hub tells the state of the last command in its sealed state
// ("hub": {"setup": ...}).

import (
	"encoding/base64"
	"encoding/json"
	"log"
	"slices"
	"strings"
	"time"
)

// The longest age of a command, the most commands that the hub keeps in
// mind (against a command that comes again), and the time that the hub
// keeps the candidates of a sign-in.
var (
	commandAge    = 10 * time.Minute
	maxSeen       = 64
	candidatesFor = 15 * time.Minute
)

type command struct {
	Cmd      string   `json:"cmd"`
	ID       string   `json:"id"`
	T        int64    `json:"t"` // Unix milliseconds, from the page
	Maker    string   `json:"maker,omitempty"`
	Region   string   `json:"region,omitempty"`
	Email    string   `json:"email,omitempty"`
	Password string   `json:"password,omitempty"`
	Keys     []string `json:"keys,omitempty"`
}

// Setup is the state of the last command, for the app.
type Setup struct {
	ID      string        `json:"id"`
	Cmd     string        `json:"cmd"`
	State   string        `json:"state"` // working, done, failed
	Error   string        `json:"error,omitempty"`
	Devices []SetupDevice `json:"devices,omitempty"`
}

// SetupDevice is a device of the account of the last sign-in. It has no
// key of the device.
type SetupDevice struct {
	Key    string `json:"key"` // the device key (its MAC address)
	Name   string `json:"name"`
	Model  string `json:"model"`
	OK     bool   `json:"ok"` // the hub has its key
	Note   string `json:"note,omitempty"`
	Linked bool   `json:"linked"`
}

// info is the part "hub" of the sealed state.
func (a *app) info() map[string]any {
	a.mu.Lock()
	defer a.mu.Unlock()
	out := map[string]any{"version": version}
	if a.setup != nil {
		s := *a.setup
		s.Devices = slices.Clone(s.Devices)
		for i := range s.Devices {
			s.Devices[i].Linked = a.cfg.has(s.Devices[i].Key)
		}
		out["setup"] = s
	}
	return out
}

func (c *Config) has(key string) bool {
	return slices.ContainsFunc(c.Devices, func(d DeviceConfig) bool { return d.DeviceKey == key })
}

// commands opens and runs the commands of an answer of the relay. A
// command that does not open, that is old, or that came before, does
// nothing.
func (a *app) commands(k *Keys, list []string) {
	for _, text := range list {
		sealed, err := base64.RawURLEncoding.DecodeString(text)
		if err != nil {
			continue
		}
		plain, err := k.OpenCommand(sealed)
		if err != nil {
			log.Printf("a command did not open")
			continue
		}
		var c command
		if json.Unmarshal(plain, &c) != nil || c.ID == "" || len(c.ID) > 64 {
			continue
		}
		age := time.Since(time.UnixMilli(c.T))
		if age > commandAge || age < -commandAge {
			log.Printf("an old command (%s)", c.Cmd)
			continue
		}
		a.mu.Lock()
		seen := slices.Contains(a.seen, c.ID)
		if !seen {
			a.seen = append(a.seen, c.ID)
			if len(a.seen) > maxSeen {
				a.seen = a.seen[len(a.seen)-maxSeen:]
			}
		}
		a.mu.Unlock()
		if !seen {
			a.run(c)
		}
	}
}

// run does one command.
func (a *app) run(c command) {
	switch c.Cmd {
	case "sign_in":
		a.signIn(c)
	case "link", "unlink":
		a.link(c)
	default:
		a.report(&Setup{ID: c.ID, Cmd: c.Cmd, State: "failed", Error: "The hub does not know this command. Update the hub."})
	}
}

func (a *app) report(s *Setup) {
	a.mu.Lock()
	a.setup = s
	a.mu.Unlock()
}

// signIn signs in to the account, and keeps its devices as candidates.
func (a *app) signIn(c command) {
	region, ok := a.regions[c.Region]
	if c.Maker != "pecron" || !ok || strings.TrimSpace(c.Email) == "" || c.Password == "" {
		a.report(&Setup{ID: c.ID, Cmd: c.Cmd, State: "failed", Error: "The sign-in is not complete."})
		return
	}
	a.report(&Setup{ID: c.ID, Cmd: c.Cmd, State: "working"})
	cfg, _ := a.current()
	found, results, err := fetchConfig(region, strings.TrimSpace(c.Email), c.Password, a.client, cfg)
	c.Password = ""
	s := &Setup{ID: c.ID, Cmd: c.Cmd, State: "done"}
	for _, r := range results {
		s.Devices = append(s.Devices, SetupDevice{Key: r.Key, Name: r.Name, Model: r.Model, OK: r.OK, Note: r.Note})
	}
	if err != nil {
		s.State, s.Error = "failed", err.Error()
	}
	a.mu.Lock()
	a.setup = s
	if found != nil {
		a.candidates, a.candidatesAt = found.Devices, time.Now()
	}
	a.mu.Unlock()
}

// link keeps the candidates with the keys in the config (link), or takes
// the devices with the keys out of it (unlink). It saves the config and
// reads the new list of devices.
func (a *app) link(c command) {
	a.mu.Lock()
	old := a.cfg
	candidates := a.candidates
	if time.Since(a.candidatesAt) > candidatesFor {
		candidates = nil
	}
	devices := a.setupDevices()
	a.mu.Unlock()

	cfg := *old
	cfg.Devices = slices.DeleteFunc(slices.Clone(old.Devices), func(d DeviceConfig) bool {
		return slices.Contains(c.Keys, d.DeviceKey)
	})
	if c.Cmd == "link" {
		added := 0
		for _, d := range candidates {
			if slices.Contains(c.Keys, d.DeviceKey) {
				cfg.Devices = append(cfg.Devices, d)
				added++
			}
		}
		if added == 0 {
			a.report(&Setup{ID: c.ID, Cmd: c.Cmd, State: "failed", Devices: devices,
				Error: "The hub has no key for these devices now. Sign in again."})
			return
		}
	}
	err := saveConfig(a.path, &cfg)
	if err == nil {
		err = a.start(&cfg)
	}
	s := &Setup{ID: c.ID, Cmd: c.Cmd, State: "done", Devices: devices}
	if err != nil {
		s.State, s.Error = "failed", err.Error()
	}
	a.report(s)
}

// setupDevices gives the devices of the last sign-in (a.mu is locked).
func (a *app) setupDevices() []SetupDevice {
	if a.setup == nil {
		return nil
	}
	return slices.Clone(a.setup.Devices)
}
