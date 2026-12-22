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
//     memory as candidates. It keeps no password. It keeps the sign-in
//     (its token) in its memory for 15 minutes, for new_key.
//   - new_key: the hub asks the cloud for a new key of the stations with
//     these device keys (regenerateAuthKey), for the stations that gave no
//     key at the sign-in. The old key of a station stops. Only a person
//     asks for it, one station at a time (the card "Home hub" of DIY).
//   - link: the hub keeps the candidates with these device keys in its
//     config, and reads them.
//   - unlink: the hub stops reading the devices with these keys.
//   - rules: the hub keeps these rules in its config, in place of its
//     rules, and checks them after each read (rules.go).
//   - scan: the hub reads the devices of the network of the router, and
//     marks the stations of Pecron that it knows (scan.go).
//   - control: the hub changes a part of one station (control.go): the
//     AC outlets or the DC outlets (on), or the speed of the AC charge
//     (value). Only a person asks for it, with a switch of DIY.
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
	Part     string   `json:"part,omitempty"`
	On       *bool    `json:"on,omitempty"`
	Value    *float64 `json:"value,omitempty"`
	Rules    []Rule   `json:"rules,omitempty"`
}

// Control is the state of a change of a part of a station, for the app.
// Error is a code: nopart, value, offline, busy, refused, unchanged or
// unknown.
type Control struct {
	ID    string `json:"id"`
	Key   string `json:"key"`
	Part  string `json:"part"`
	State string `json:"state"` // working, done, failed
	Error string `json:"error,omitempty"`
}

// The most states of changes that the hub tells.
const maxControls = 16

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
	// The hub watches the device from the router (watch.go).
	Watched bool `json:"watched"`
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
			s.Devices[i].Watched = a.cfg.watches(s.Devices[i].Key)
		}
		out["setup"] = s
	}
	if len(a.controls) > 0 {
		out["controls"] = slices.Clone(a.controls)
	}
	if a.cfg != nil {
		out["rules"] = slices.Clone(a.cfg.Rules)
		if a.hub != nil {
			out["rule_states"] = a.hub.ruleStates()
		}
	}
	if a.cfg != nil {
		if s := a.scanState(); s != nil {
			out["scan"] = s
		}
	}
	if len(a.watchers) > 0 {
		list := make([]WatchState, 0, len(a.watchers))
		for _, w := range a.watchers[:min(len(a.watchers), maxWatchSent)] {
			list = append(list, w.snapshot())
		}
		out["watch"] = list
	}
	return out
}

// watches tells if the hub watches a device.
func (c *Config) watches(key string) bool {
	return slices.ContainsFunc(c.Watch, func(w WatchConfig) bool { return normMAC(w.Key) == normMAC(key) })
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
	case "new_key":
		a.newKey(c)
	case "link", "unlink":
		a.link(c)
	case "watch", "unwatch":
		a.watch(c)
	case "scan":
		a.scan(c)
	case "control":
		a.change(c)
	case "rules":
		a.setRules(c)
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
	found, results, sess, err := fetchConfig(region, strings.TrimSpace(c.Email), c.Password, a.client, cfg)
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
	a.candidates, a.candidatesAt, a.session = nil, time.Now(), sess
	if found != nil {
		a.candidates = found.Devices
	}
	a.mu.Unlock()
}

// newKey asks the cloud for a new key of the stations of the command that
// gave no key at the last sign-in. A station with a new key becomes a
// candidate, as a station that gave its key.
func (a *app) newKey(c command) {
	a.mu.Lock()
	sess := a.session
	if time.Since(a.candidatesAt) > candidatesFor {
		sess = nil
	}
	devices := a.setupDevices()
	var asked []CloudDevice
	if sess != nil {
		for _, d := range sess.missing {
			if slices.Contains(c.Keys, d.DeviceKey) {
				asked = append(asked, d)
			}
		}
	}
	a.mu.Unlock()
	if len(asked) == 0 {
		a.report(&Setup{ID: c.ID, Cmd: c.Cmd, State: "failed", Devices: devices,
			Error: "The hub cannot ask for a key of these devices now. Sign in again."})
		return
	}
	a.report(&Setup{ID: c.ID, Cmd: c.Cmd, State: "working", Devices: devices})
	var made []DeviceConfig
	failed := ""
	for _, d := range asked {
		note := "new key"
		key, err := sess.cloud.NewAuthKey(d.ProductKey, d.DeviceKey)
		if err == nil {
			dc, n := sess.station(d, key)
			made = append(made, dc)
			if n != "" {
				note += "; " + n
			}
		} else {
			note, failed = "no new key: "+err.Error(), err.Error()
		}
		for i := range devices {
			if devices[i].Key == d.DeviceKey {
				devices[i].OK, devices[i].Note = err == nil, note
			}
		}
	}
	a.mu.Lock()
	sess.missing = slices.DeleteFunc(sess.missing, func(d CloudDevice) bool {
		return slices.ContainsFunc(made, func(m DeviceConfig) bool { return m.DeviceKey == d.DeviceKey })
	})
	a.candidates = append(a.candidates, made...)
	a.mu.Unlock()
	s := &Setup{ID: c.ID, Cmd: c.Cmd, State: "done", Devices: devices}
	if len(made) == 0 {
		s.State, s.Error = "failed", failed
	}
	a.report(s)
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

// change does a change of a part of one station. It runs on its own: the
// change waits for the session of the station.
func (a *app) change(c command) {
	ctl := Control{ID: c.ID, Part: c.Part, State: "working"}
	if len(c.Keys) == 1 {
		ctl.Key = c.Keys[0]
	}
	value, err := controlValue(c.Part, c.On, c.Value)
	if err == nil && ctl.Key == "" {
		err = errNoPart
	}
	if err != nil {
		ctl.State, ctl.Error = "failed", err.Error()
		a.control(ctl)
		return
	}
	a.control(ctl)
	a.mu.Lock()
	hub := a.hub
	a.mu.Unlock()
	go func() {
		err := hub.control(ctl.Key, ctl.Part, value)
		ctl.State = "done"
		if err != nil {
			ctl.State, ctl.Error = "failed", err.Error()
		}
		log.Printf("change %s of %s: %s %s", ctl.Part, ctl.Key, ctl.State, ctl.Error)
		a.control(ctl)
	}()
}

// control keeps the state of a change, in place of the state with the
// same id.
func (a *app) control(ctl Control) {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.controls = slices.DeleteFunc(a.controls, func(c Control) bool { return c.ID == ctl.ID })
	a.controls = append(a.controls, ctl)
	if len(a.controls) > maxControls {
		a.controls = a.controls[len(a.controls)-maxControls:]
	}
}

// setRules keeps the rules of a command in the config. The hub tells the
// end as the state of the command (setup).
func (a *app) setRules(c command) {
	a.mu.Lock()
	old := a.cfg
	hub := a.hub
	devices := a.setupDevices()
	a.mu.Unlock()
	var keys []string
	for _, d := range old.Devices {
		keys = append(keys, d.DeviceKey)
	}
	s := &Setup{ID: c.ID, Cmd: c.Cmd, State: "done", Devices: devices}
	if err := checkRules(c.Rules, keys); err != nil {
		s.State, s.Error = "failed", "The hub did not take the rules: a rule is not complete."
		a.report(s)
		return
	}
	cfg := *old
	cfg.Rules = slices.Clone(c.Rules)
	if err := saveConfig(a.path, &cfg); err != nil {
		s.State, s.Error = "failed", err.Error()
		a.report(s)
		return
	}
	a.mu.Lock()
	a.cfg = &cfg
	a.mu.Unlock()
	hub.setRules(cfg.Rules)
	a.report(s)
}

// watch starts or stops the watch of devices from the router (watch.go).
// A device to watch needs no key: the watch never connects to it. Its
// name and model come from the last sign-in, when it has them.
func (a *app) watch(c command) {
	a.mu.Lock()
	old := a.cfg
	devices := a.setupDevices()
	a.mu.Unlock()
	var keys []string
	for _, k := range c.Keys {
		if macOf(k) != "" {
			keys = append(keys, normMAC(k))
		}
	}
	if len(keys) == 0 {
		a.report(&Setup{ID: c.ID, Cmd: c.Cmd, State: "failed", Devices: devices, Error: "The hub needs the MAC address of the device."})
		return
	}
	cfg := *old
	cfg.Watch = slices.DeleteFunc(slices.Clone(old.Watch), func(w WatchConfig) bool {
		return slices.Contains(keys, normMAC(w.Key))
	})
	if c.Cmd == "watch" {
		for _, k := range keys {
			w := WatchConfig{Key: k}
			for _, d := range devices {
				if normMAC(d.Key) == k {
					w.Name, w.Model = d.Name, d.Model
				}
			}
			cfg.Watch = append(cfg.Watch, w)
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
