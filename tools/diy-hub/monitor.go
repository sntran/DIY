package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"sync"
	"time"
)

// Config is the file that the setup writes. It has the keys of the
// devices, so only root can read it (mode 0600).
type Config struct {
	Listen   string  `json:"listen"`
	Interval float64 `json:"interval_seconds"`
	Leases   string  `json:"leases_file,omitempty"`
	// The app (empty: DefaultSite), and the pairing code of the hub
	// (docs/design.md, "The home hub"). With no code, the hub sends
	// nothing out of the home.
	Site    string         `json:"site,omitempty"`
	Code    string         `json:"pairing_code,omitempty"`
	Devices []DeviceConfig `json:"devices"`
	// AutoUpdate tells if the hub installs a new release by itself, once
	// in a day (update.go). With no value, it does.
	AutoUpdate *bool `json:"auto_update,omitempty"`
	// The rules of the person (rules.go).
	Rules []Rule `json:"rules,omitempty"`
	// The devices that the hub watches from the router (watch.go), and
	// the folder of their records and captures (empty: dataDir).
	Watch   []WatchConfig `json:"watch,omitempty"`
	DataDir string        `json:"data_dir,omitempty"`
}

// dataDir is the folder of the records of the watch. The overlay of the
// router keeps it after a restart.
var dataDir = "/root/diy-hub"

// dir gives the folder of the records of the watch.
func (c *Config) dir() string {
	if c.DataDir != "" {
		return c.DataDir
	}
	return dataDir
}

// autoUpdate tells if the hub installs a new release by itself.
func (c *Config) autoUpdate() bool { return c.AutoUpdate == nil || *c.AutoUpdate }

// DeviceConfig is one station.
type DeviceConfig struct {
	Name       string `json:"name"`
	Model      string `json:"model"`
	ProductKey string `json:"product_key"`
	DeviceKey  string `json:"device_key"`
	AuthKey    string `json:"auth_key"`
	// The address of the station on the LAN. With no address, the program
	// finds it in the DHCP leases of the router: the device key is the MAC
	// address of the station.
	IP    string `json:"ip,omitempty"`
	Names *Names `json:"names,omitempty"`
}

// The shortest time between two reads of a station.
var minInterval = 2 * time.Second

// The longest waits for a link and for the first part of a state.
var (
	dialTimeout = 10 * time.Second
	readTimeout = 10 * time.Second
)

// defaultConfig is a config with the default values and no station.
func defaultConfig() *Config {
	return &Config{Listen: ":8787", Interval: 5, Leases: "/tmp/dhcp.leases", Devices: []DeviceConfig{}}
}

func loadConfig(path string) (*Config, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	c := defaultConfig()
	if err := json.Unmarshal(data, c); err != nil {
		return nil, fmt.Errorf("%s: %w", path, err)
	}
	d := defaultConfig()
	if c.Listen == "" {
		c.Listen = d.Listen
	}
	if c.Interval == 0 {
		c.Interval = d.Interval
	}
	if c.Leases == "" {
		c.Leases = d.Leases
	}
	if c.Devices == nil {
		c.Devices = []DeviceConfig{}
	}
	return c, nil
}

// site is the app: the site of the config, else the default. The config
// keeps a site only when "diy-hub pair -site" gives one, so that a new
// version of the program can change the default.
func (c *Config) site() string {
	if c.Site != "" {
		return strings.TrimRight(c.Site, "/")
	}
	return DefaultSite
}

func (c *Config) interval() time.Duration {
	d := time.Duration(c.Interval * float64(time.Second))
	if d < minInterval {
		return minInterval
	}
	return d
}

// leaseIP finds the address of a MAC address (12 hex digits, with or
// without colons) in a file of DHCP leases of OpenWrt (dnsmasq): each line
// is "<expiry> <mac> <ip> <name> <client id>".
func leaseIP(path, mac string) string {
	want := normMAC(mac)
	f, err := os.Open(path)
	if err != nil {
		return ""
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		parts := strings.Fields(sc.Text())
		if len(parts) >= 3 && normMAC(parts[1]) == want {
			return parts[2]
		}
	}
	return ""
}

func normMAC(s string) string {
	return strings.ToLower(strings.NewReplacer(":", "", "-", "").Replace(s))
}

// Point is one reading in the history.
type Point struct {
	T       int64    `json:"t"` // Unix milliseconds
	Battery *float64 `json:"battery,omitempty"`
	In      *float64 `json:"in,omitempty"`
	Out     *float64 `json:"out,omitempty"`
}

// The number of points in the history of a station: 30 minutes at one
// read each 5 seconds.
const historySize = 360

// State is what the page shows for one station.
type State struct {
	Key     string         `json:"key"`
	Name    string         `json:"name"`
	Model   string         `json:"model"`
	IP      string         `json:"ip,omitempty"`
	Live    bool           `json:"live"`
	Updated int64          `json:"updated,omitempty"` // Unix milliseconds of the last data
	Problem string         `json:"problem,omitempty"`
	Fields  map[string]any `json:"fields,omitempty"`
	History []Point        `json:"history"`
}

// Hub keeps the state of each station and tells each page of a change.
type Hub struct {
	mu     sync.Mutex
	states map[string]*State
	order  []string
	subs   map[chan []byte]bool
	// The changes that wait for the session of each station (control.go).
	jobs map[string]chan job
	// The rules of the person (rules.go).
	book *ruleBook
}

func newHub(devices []DeviceConfig) *Hub {
	h := &Hub{states: map[string]*State{}, subs: map[chan []byte]bool{}, jobs: map[string]chan job{}}
	for _, d := range devices {
		h.jobs[d.DeviceKey] = make(chan job, 4)
		h.states[d.DeviceKey] = &State{Key: d.DeviceKey, Name: d.Name, Model: d.Model, History: []Point{}}
		h.order = append(h.order, d.DeviceKey)
	}
	return h
}

// snapshot gives the states of all the stations as JSON.
func (h *Hub) snapshot() []byte {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.snapshotLocked()
}

func (h *Hub) snapshotLocked() []byte {
	list := make([]*State, 0, len(h.order))
	for _, k := range h.order {
		list = append(list, h.states[k])
	}
	data, _ := json.Marshal(map[string]any{"stations": list, "now": time.Now().UnixMilli()})
	return data
}

func (h *Hub) update(key string, change func(*State)) {
	h.mu.Lock()
	change(h.states[key])
	data := h.snapshotLocked()
	for ch := range h.subs {
		select {
		case ch <- data:
		default: // a slow page skips this change
		}
	}
	h.mu.Unlock()
}

func (h *Hub) subscribe() chan []byte {
	ch := make(chan []byte, 4)
	h.mu.Lock()
	h.subs[ch] = true
	h.mu.Unlock()
	return ch
}

func (h *Hub) unsubscribe(ch chan []byte) {
	h.mu.Lock()
	if h.subs[ch] {
		delete(h.subs, ch)
		close(ch)
	}
	h.mu.Unlock()
}

// end closes the streams of the pages. A page opens a new stream, to the
// new hub of a new config.
func (h *Hub) end() {
	h.mu.Lock()
	for ch := range h.subs {
		delete(h.subs, ch)
		close(ch)
	}
	h.mu.Unlock()
}

// record keeps the new fields of a station. A station can send only some
// fields in a read: the fields that it did not send keep their last value.
func (h *Hub) record(key string, fields map[string]any, at time.Time) {
	h.update(key, func(s *State) {
		if s.Fields == nil {
			s.Fields = map[string]any{}
		}
		for k, v := range fields {
			s.Fields[k] = v
		}
		s.Live = true
		s.Problem = ""
		s.Updated = at.UnixMilli()
		p := Point{T: at.UnixMilli(), Battery: number(s.Fields, "battery_percentage", "host_packet_data_jdb.host_packet_electric_percentage"),
			In: number(s.Fields, "total_input_power"), Out: number(s.Fields, "total_output_power")}
		s.History = append(s.History, p)
		if len(s.History) > historySize {
			s.History = s.History[len(s.History)-historySize:]
		}
	})
}

func (h *Hub) problem(key, ip, text string) {
	h.update(key, func(s *State) {
		s.Live = false
		s.IP = ip
		s.Problem = text
	})
}

func (h *Hub) setIP(key, ip string) {
	h.update(key, func(s *State) { s.IP = ip })
}

// number gives the first number at one of the paths ("a" or "a.b").
func number(fields map[string]any, paths ...string) *float64 {
	for _, p := range paths {
		var v any = fields
		for _, part := range strings.Split(p, ".") {
			m, ok := v.(map[string]any)
			if !ok {
				v = nil
				break
			}
			v = m[part]
		}
		if f, ok := v.(float64); ok {
			return &f
		}
	}
	return nil
}

// Dialer opens a link to a station. The tests give a fake.
type Dialer func(addr, authKey string, names *Names, timeout time.Duration) (Reader, error)

// Reader reads the state of a station.
type Reader interface {
	Read(timeout time.Duration) (map[string]any, error)
	Close() error
}

func dialStation(addr, authKey string, names *Names, timeout time.Duration) (Reader, error) {
	s, err := Dial(addr, authKey, names, timeout)
	if err != nil {
		return nil, err
	}
	return s, nil
}

// watch reads one station until stop closes. After an empty read, it
// opens a new session: an F5000LFP can send no data on an old session
// (pecron-monitor issue 129).
func watch(cfg *Config, d DeviceConfig, hub *Hub, dial Dialer, stop <-chan struct{}) {
	every := cfg.interval()
	wait := every
	for {
		ip := d.IP
		if ip == "" {
			ip = leaseIP(cfg.Leases, d.DeviceKey)
		}
		if ip == "" {
			hub.problem(d.DeviceKey, "", "The router has no address for this station. Is it on the home Wi-Fi?")
		} else {
			hub.setIP(d.DeviceKey, ip)
			if readSession(d, ip, every, hub, dial, stop) {
				wait = every
			}
		}
		select {
		case <-stop:
			return
		case <-time.After(wait):
		}
		// Wait longer after each failure, up to one minute.
		if wait < time.Minute {
			wait *= 2
		}
	}
}

// readSession opens a session and reads until a read fails or is empty.
// It tells if the station sent data.
func readSession(d DeviceConfig, ip string, every time.Duration, hub *Hub, dial Dialer, stop <-chan struct{}) bool {
	r, err := dial(hostPort(ip), d.AuthKey, d.Names, dialTimeout)
	if err != nil {
		hub.problem(d.DeviceKey, ip, "No link: "+err.Error())
		return false
	}
	defer r.Close()
	got := false
	for {
		fields, err := r.Read(readTimeout)
		if err != nil {
			hub.problem(d.DeviceKey, ip, "The link stopped: "+err.Error())
			return got
		}
		if len(fields) == 0 {
			text := "The station sent no data"
			if n, ok := r.(interface{ Note() string }); ok && n.Note() != "" {
				text += ": " + n.Note()
			}
			hub.problem(d.DeviceKey, ip, text+". Trying a new link.")
			return got
		}
		got = true
		hub.record(d.DeviceKey, fields, time.Now())
		if !hub.runRules(d, r) {
			return got
		}
		select {
		case <-stop:
			return got
		case j := <-hub.jobs[d.DeviceKey]:
			// A change goes on this session, between two reads: a
			// station can take only one session.
			if !hub.apply(d, r, j) {
				return got
			}
		case <-time.After(every):
		}
	}
}
