package main

// The watch of a device from the router (docs/design.md, "The home hub").
// The hub runs on the router that the device talks through. The watch
// never connects to the device: it only reads what the router knows of
// it, each watchEvery:
//
//   - the Wi-Fi of the device (hostapd on ubus, else iw, else iwinfo):
//     its signal, its speed, its bytes, and the time since it last sent;
//   - its address (the DHCP leases);
//   - its connections through the router (conntrack): to which host and
//     port, their state, and their bytes when the router counts them;
//   - the lines of the log of the router that name it (logread).
//
// The watch writes each sample to a file (one JSON object on each line),
// and it tells the changes as events: a drop of the Wi-Fi, a new
// address, a connection that opens or closes, a connection that carries
// no data. The capture (capture.go) keeps the packets of the device.
// The person reads all of it on the page of the hub, and a short form in
// DIY.

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

// WatchConfig is one device that the hub watches. The key is the MAC
// address of the device (the device key of a station of Pecron).
type WatchConfig struct {
	Key   string `json:"key"`
	Name  string `json:"name,omitempty"`
	Model string `json:"model,omitempty"`
}

var (
	// The time between two samples.
	watchEvery = 30 * time.Second
	// The longest time of one command of the router.
	watchCmdWait = 5 * time.Second
	// The file of the connections of the router.
	conntrackPath = "/proc/net/nf_conntrack"
	// The biggest file of samples. The watch keeps it and watchKeep older
	// files (keep.go).
	watchFileMax int64 = 4 << 20
	// The most watches, events and links that the hub sends to DIY, and
	// the longest text of an event: the relay of the app takes a state of
	// 64 KiB at most (relay.js).
	maxWatchSent   = 4
	maxWatchEvents = 20
	maxWatchLinks  = 12
	maxEventText   = 180
	// A connection with no new bytes for this time is quiet.
	quietAfter = 3 * time.Minute
)

// runCmd runs a command of the router. The tests give a fake.
var runCmd = func(name string, args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), watchCmdWait)
	defer cancel()
	return exec.CommandContext(ctx, name, args...).Output()
}

// Wifi is the Wi-Fi of a device, as the router knows it.
type Wifi struct {
	Connected bool     `json:"connected"`
	Iface     string   `json:"iface,omitempty"`
	Signal    *float64 `json:"signal,omitempty"`   // dBm
	RxRate    string   `json:"rx_rate,omitempty"`  // the speed to the router
	TxRate    string   `json:"tx_rate,omitempty"`  // the speed to the device
	RxBytes   *float64 `json:"rx_bytes,omitempty"` // from the device
	TxBytes   *float64 `json:"tx_bytes,omitempty"` // to the device
	Inactive  *float64 `json:"inactive_ms,omitempty"`
	OnFor     *float64 `json:"connected_s,omitempty"`
	// All that the source gave, as text.
	Raw map[string]string `json:"raw,omitempty"`
}

// Link is one connection of a device through the router.
type Link struct {
	Proto    string   `json:"proto"`
	Remote   string   `json:"remote"`
	Port     int      `json:"port"`
	Local    int      `json:"local_port,omitempty"`
	State    string   `json:"state,omitempty"`
	Timeout  int      `json:"timeout_s"`
	BytesOut *float64 `json:"bytes_out,omitempty"` // from the device
	BytesIn  *float64 `json:"bytes_in,omitempty"`  // to the device
	// The time of the last new byte, when the router counts the bytes.
	Moved int64 `json:"moved,omitempty"`
	Quiet bool  `json:"quiet,omitempty"`
}

func (l Link) id() string { return fmt.Sprintf("%s %s:%d from %d", l.Proto, l.Remote, l.Port, l.Local) }

// Event is a change that the watch saw.
type Event struct {
	T    int64  `json:"t"` // Unix milliseconds
	Text string `json:"text"`
}

// Sample is one look at a device.
type Sample struct {
	T       int64    `json:"t"`
	IP      string   `json:"ip,omitempty"`
	Wifi    *Wifi    `json:"wifi,omitempty"`
	Links   []Link   `json:"links"`
	Log     []string `json:"log,omitempty"`
	Events  []Event  `json:"events,omitempty"`
	Sources Sources  `json:"sources"`
}

// Sources tells what the router let the hub read.
type Sources struct {
	Wifi  string `json:"wifi"`  // "hostapd", "iw", "iwinfo" or "none"
	Links string `json:"links"` // "conntrack", "conntrack, no bytes" or "none"
	Log   string `json:"log"`   // "logread" or "none"
}

// WatchState is the short form of a watch for DIY.
type WatchState struct {
	Key     string       `json:"key"`
	Name    string       `json:"name,omitempty"`
	Model   string       `json:"model,omitempty"`
	MAC     string       `json:"mac"`
	Last    *Sample      `json:"last,omitempty"`
	Events  []Event      `json:"events"`
	Capture CaptureState `json:"capture"`
	Since   int64        `json:"since"`
	Kept    []Kept       `json:"kept"`
}

// watcher watches one device.
type watcher struct {
	cfg     WatchConfig
	mac     string // aa:bb:cc:dd:ee:ff
	leases  string
	dir     string
	mu      sync.Mutex
	state   WatchState
	prev    *Sample
	lastLog string
	moved   map[string]int64   // link -> time of its last new byte
	bytes   map[string]float64 // link -> its bytes at the last sample
	quiet   map[string]bool    // links that the watch told as quiet
	capture *capturer
	pending *Kept // the moment that waits to be kept (keep.go)
}

// macOf gives the MAC address of a key: "b8d08f98c9db" -> "b8:d0:8f:98:c9:db".
func macOf(key string) string {
	k := normMAC(key)
	if len(k) != 12 {
		return ""
	}
	parts := make([]string, 6)
	for i := range parts {
		parts[i] = k[2*i : 2*i+2]
	}
	return strings.Join(parts, ":")
}

func newWatcher(c WatchConfig, leases, dir string, now time.Time) *watcher {
	w := &watcher{cfg: c, mac: macOf(c.Key), leases: leases, dir: dir,
		moved: map[string]int64{}, bytes: map[string]float64{}, quiet: map[string]bool{}}
	w.state = WatchState{Key: normMAC(c.Key), Name: c.Name, Model: c.Model, MAC: w.mac,
		Events: lastEvents(dir, normMAC(c.Key), maxWatchEvents), Since: now.UnixMilli(),
		Kept: readKept(dir, normMAC(c.Key))}
	return w
}

// run samples the device until stop closes.
func (w *watcher) run(stop <-chan struct{}) {
	defer w.stopCapture()
	defer func() { w.keepDue(time.Now(), true) }()
	for {
		w.sample(time.Now())
		select {
		case <-stop:
			return
		case <-time.After(watchEvery):
		}
	}
}

// snapshot gives the short form of the watch.
func (w *watcher) snapshot() WatchState {
	w.mu.Lock()
	defer w.mu.Unlock()
	s := w.state
	s.Events = slices.Clone(s.Events)
	s.Kept = slices.Clone(s.Kept)
	if w.capture != nil {
		s.Capture = w.capture.state()
	}
	if s.Last != nil {
		last := *s.Last
		last.Log, last.Events = nil, nil
		if last.Wifi != nil {
			wifi := *last.Wifi
			wifi.Raw = nil
			last.Wifi = &wifi
		}
		if len(last.Links) > maxWatchLinks {
			last.Links = last.Links[:maxWatchLinks]
		}
		s.Last = &last
	}
	return s
}

// sample looks at the device one time.
func (w *watcher) sample(now time.Time) *Sample {
	s := &Sample{T: now.UnixMilli(), Links: []Link{}}
	s.IP = leaseIP(w.leases, w.mac)
	s.Wifi, s.Sources.Wifi = readWifi(w.mac)
	s.Links, s.Sources.Links = readLinks(s.IP)
	var lines []string
	lines, s.Sources.Log = readLog(w.mac, s.IP)

	w.mu.Lock()
	s.Log = w.newLines(lines)
	w.trackLinks(s, now)
	s.Events = w.events(s, now)
	w.mark(s.Events)
	w.prev = s
	w.state.Last = s
	w.state.Events = append(w.state.Events, s.Events...)
	if n := len(w.state.Events); n > maxWatchEvents {
		w.state.Events = w.state.Events[n-maxWatchEvents:]
	}
	w.mu.Unlock()

	w.write(s)
	w.writeEvents(s.Events)
	w.ensureCapture(s.IP)
	w.keepDue(now, false)
	return s
}

// newLines gives the lines of the log after the last line that the watch
// saw (w.mu is locked).
func (w *watcher) newLines(lines []string) []string {
	start := 0
	if w.lastLog != "" {
		for i := len(lines) - 1; i >= 0; i-- {
			if lines[i] == w.lastLog {
				start = i + 1
				break
			}
		}
	}
	if len(lines) > 0 {
		w.lastLog = lines[len(lines)-1]
	}
	return slices.Clone(lines[start:])
}

// trackLinks marks the time of the last new byte of each link, and the
// links that carry no data (w.mu is locked).
func (w *watcher) trackLinks(s *Sample, now time.Time) {
	seen := map[string]bool{}
	for i := range s.Links {
		l := &s.Links[i]
		id := l.id()
		seen[id] = true
		if l.BytesOut == nil || l.BytesIn == nil {
			continue
		}
		total := *l.BytesOut + *l.BytesIn
		old, known := w.bytes[id]
		if !known || total != old {
			w.moved[id] = now.UnixMilli()
		}
		w.bytes[id] = total
		l.Moved = w.moved[id]
		l.Quiet = l.State == "ESTABLISHED" && now.Sub(time.UnixMilli(l.Moved)) >= quietAfter
	}
	for id := range w.bytes {
		if !seen[id] {
			delete(w.bytes, id)
			delete(w.moved, id)
			delete(w.quiet, id)
		}
	}
}

// events gives the changes since the last sample (w.mu is locked).
func (w *watcher) events(s *Sample, now time.Time) []Event {
	var out []Event
	add := func(format string, args ...any) {
		out = append(out, Event{T: now.UnixMilli(), Text: cut(fmt.Sprintf(format, args...), maxEventText)})
	}
	p := w.prev
	if p == nil {
		add("The watch started. %s", s.Sources.text())
	}
	connected := s.Wifi != nil && s.Wifi.Connected
	if p != nil {
		was := p.Wifi != nil && p.Wifi.Connected
		switch {
		case was && !connected:
			add("The device left the Wi-Fi.")
		case !was && connected:
			add("The device joined the Wi-Fi.")
		}
		if p.IP != s.IP {
			add("The address changed from %q to %q.", p.IP, s.IP)
		}
		if p.Wifi != nil && s.Wifi != nil && p.Wifi.OnFor != nil && s.Wifi.OnFor != nil &&
			*s.Wifi.OnFor < *p.Wifi.OnFor {
			add("The device joined the Wi-Fi again (its time on the Wi-Fi started again).")
		}
	}
	old := map[string]bool{}
	if p != nil {
		for _, l := range p.Links {
			old[l.id()] = true
		}
	}
	now2 := map[string]bool{}
	for _, l := range s.Links {
		now2[l.id()] = true
		if p != nil && !old[l.id()] && !private(l.Remote) {
			add("A new connection: %s.", l.id())
		}
		if l.Quiet && !w.quiet[l.id()] {
			w.quiet[l.id()] = true
			add("The connection %s carries no data for %s.", l.id(), quietAfter)
		}
		if !l.Quiet && w.quiet[l.id()] {
			delete(w.quiet, l.id())
			add("The connection %s carries data again.", l.id())
		}
	}
	if p != nil {
		for _, l := range p.Links {
			if !now2[l.id()] && !private(l.Remote) {
				add("A connection closed: %s (its last state: %s).", l.id(), l.State)
			}
		}
	}
	for _, line := range s.Log {
		add("Log: %s", line)
	}
	return out
}

func (s Sources) text() string {
	return fmt.Sprintf("The hub reads the Wi-Fi with %s, the connections with %s, and the log with %s.",
		s.Wifi, s.Links, s.Log)
}

// write adds a sample to the file of the watch, and keeps watchKeep older
// files (keep.go).
func (w *watcher) write(s *Sample) {
	if w.dir == "" {
		return
	}
	if os.MkdirAll(w.dir, 0o700) != nil {
		return
	}
	appendLine(filepath.Join(w.dir, "watch-"+w.state.Key+".jsonl"), s, watchFileMax, watchKeep)
}

// ensureCapture starts the capture on the network of the address, and
// starts it again when the address goes to another network.
func (w *watcher) ensureCapture(ip string) {
	iface := ifaceOf(ip)
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.capture != nil && (iface == "" || w.capture.iface == iface) {
		return
	}
	if w.capture != nil {
		w.capture.stop()
	}
	w.capture = startCapture(w.mac, iface, w.dir, w.state.Key)
}

func (w *watcher) stopCapture() {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.capture != nil {
		w.capture.stop()
	}
}

// ifaceNets gives the networks of the interfaces of the router. The
// tests give a fake.
var ifaceNets = func() map[string][]*net.IPNet {
	out := map[string][]*net.IPNet{}
	list, _ := net.Interfaces()
	for _, i := range list {
		addrs, _ := i.Addrs()
		for _, a := range addrs {
			if n, ok := a.(*net.IPNet); ok {
				out[i.Name] = append(out[i.Name], n)
			}
		}
	}
	return out
}

// ifaceOf gives the interface of the router whose network has the
// address, or "".
func ifaceOf(ip string) string {
	addr := net.ParseIP(ip)
	if addr == nil {
		return ""
	}
	nets := ifaceNets()
	names := make([]string, 0, len(nets))
	for name := range nets {
		names = append(names, name)
	}
	sort.Strings(names)
	for _, name := range names {
		for _, n := range nets[name] {
			if n.Contains(addr) {
				return name
			}
		}
	}
	return ""
}

func private(ip string) bool {
	a := net.ParseIP(ip)
	return a == nil || a.IsPrivate() || a.IsLoopback() || a.IsLinkLocalUnicast() || a.IsMulticast()
}

// readWifi reads the Wi-Fi of a device from the first source that the
// router has.
func readWifi(mac string) (*Wifi, string) {
	if w, ok := wifiHostapd(mac); ok {
		return w, "hostapd"
	}
	if w, ok := wifiIw(mac); ok {
		return w, "iw"
	}
	if w, ok := wifiIwinfo(mac); ok {
		return w, "iwinfo"
	}
	return nil, "none"
}

// wifiHostapd asks each hostapd on ubus for its clients. The source
// works when ubus answers, also when the device is not a client.
func wifiHostapd(mac string) (*Wifi, bool) {
	out, err := runCmd("ubus", "list", "hostapd.*")
	if err != nil {
		return nil, false
	}
	names := strings.Fields(string(out))
	if len(names) == 0 {
		return nil, false
	}
	for _, name := range names {
		data, err := runCmd("ubus", "call", name, "get_clients")
		if err != nil {
			continue
		}
		var answer struct {
			Clients map[string]map[string]any `json:"clients"`
		}
		if json.Unmarshal(data, &answer) != nil {
			continue
		}
		for m, c := range answer.Clients {
			if normMAC(m) != normMAC(mac) {
				continue
			}
			w := &Wifi{Connected: true, Iface: strings.TrimPrefix(name, "hostapd."), Raw: flatten(c)}
			w.Signal = numOf(c["signal"])
			if b, ok := c["bytes"].(map[string]any); ok {
				w.RxBytes, w.TxBytes = numOf(b["rx"]), numOf(b["tx"])
			}
			if r, ok := c["rate"].(map[string]any); ok {
				w.RxRate, w.TxRate = rateText(r["rx"]), rateText(r["tx"])
			}
			w.OnFor = numOf(c["connected_time"])
			return w, true
		}
	}
	return &Wifi{Connected: false}, true
}

// wifiIw asks iw for the station on each interface.
func wifiIw(mac string) (*Wifi, bool) {
	out, err := runCmd("iw", "dev")
	if err != nil {
		return nil, false
	}
	var ifaces []string
	for _, line := range strings.Split(string(out), "\n") {
		f := strings.Fields(line)
		if len(f) == 2 && f[0] == "Interface" {
			ifaces = append(ifaces, f[1])
		}
	}
	if len(ifaces) == 0 {
		return nil, false
	}
	for _, iface := range ifaces {
		data, err := runCmd("iw", "dev", iface, "station", "get", mac)
		if err != nil || !strings.Contains(string(data), "Station") {
			continue
		}
		raw := map[string]string{}
		for _, line := range strings.Split(string(data), "\n") {
			k, v, ok := strings.Cut(strings.TrimSpace(line), ":")
			if ok {
				raw[strings.TrimSpace(k)] = strings.TrimSpace(v)
			}
		}
		w := &Wifi{Connected: true, Iface: iface, Raw: raw}
		w.Signal = firstNumber(raw["signal"])
		w.RxBytes, w.TxBytes = firstNumber(raw["rx bytes"]), firstNumber(raw["tx bytes"])
		w.RxRate, w.TxRate = raw["rx bitrate"], raw["tx bitrate"]
		w.Inactive = firstNumber(raw["inactive time"])
		w.OnFor = firstNumber(raw["connected time"])
		return w, true
	}
	return &Wifi{Connected: false}, true
}

// wifiIwinfo reads the list of the clients of each interface of iwinfo.
func wifiIwinfo(mac string) (*Wifi, bool) {
	out, err := runCmd("iwinfo")
	if err != nil {
		return nil, false
	}
	var ifaces []string
	for _, line := range strings.Split(string(out), "\n") {
		if line != "" && line[0] != ' ' && line[0] != '\t' {
			if f := strings.Fields(line); len(f) > 0 {
				ifaces = append(ifaces, f[0])
			}
		}
	}
	if len(ifaces) == 0 {
		return nil, false
	}
	want := normMAC(mac)
	for _, iface := range ifaces {
		data, err := runCmd("iwinfo", iface, "assoclist")
		if err != nil {
			continue
		}
		lines := strings.Split(string(data), "\n")
		for i, line := range lines {
			f := strings.Fields(line)
			if len(f) == 0 || normMAC(f[0]) != want {
				continue
			}
			w := &Wifi{Connected: true, Iface: iface, Raw: map[string]string{"line": strings.TrimSpace(line)}}
			w.Signal = firstNumber(strings.Join(f[1:], " "))
			if at := strings.Index(line, "ms ago"); at > 0 {
				before := strings.Fields(line[:at])
				w.Inactive = firstNumber(before[len(before)-1])
			}
			for _, next := range lines[i+1 : min(i+3, len(lines))] {
				t := strings.TrimSpace(next)
				switch {
				case strings.HasPrefix(t, "RX:"):
					w.RxRate = strings.TrimSpace(strings.TrimPrefix(t, "RX:"))
					w.Raw["rx"] = t
				case strings.HasPrefix(t, "TX:"):
					w.TxRate = strings.TrimSpace(strings.TrimPrefix(t, "TX:"))
					w.Raw["tx"] = t
				}
			}
			return w, true
		}
	}
	return &Wifi{Connected: false}, true
}

// readLinks reads the connections of an address in the table of the
// router.
func readLinks(ip string) ([]Link, string) {
	f, err := os.Open(conntrackPath)
	if err != nil {
		return []Link{}, "none"
	}
	defer f.Close()
	links := []Link{}
	counted := false
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 4096), 64*1024)
	for sc.Scan() {
		l, bytes, ok := parseConntrack(sc.Text(), ip)
		if ok {
			links = append(links, l)
			counted = counted || bytes
		}
	}
	// The links to the internet first, then by the remote host.
	sort.SliceStable(links, func(i, j int) bool {
		pi, pj := private(links[i].Remote), private(links[j].Remote)
		if pi != pj {
			return !pi
		}
		return links[i].id() < links[j].id()
	})
	source := "conntrack"
	if len(links) > 0 && !counted {
		source = "conntrack, no bytes"
	}
	return links, source
}

// parseConntrack reads one line of /proc/net/nf_conntrack, when the
// address opened the connection. It tells if the line has bytes.
func parseConntrack(line, ip string) (Link, bool, bool) {
	f := strings.Fields(line)
	if ip == "" || len(f) < 6 {
		return Link{}, false, false
	}
	l := Link{Proto: f[2]}
	l.Timeout, _ = strconv.Atoi(f[4])
	rest := f[5:]
	if !strings.Contains(rest[0], "=") && !strings.HasPrefix(rest[0], "[") {
		l.State, rest = rest[0], rest[1:]
	}
	seen := map[string]int{}
	var src string
	hasBytes := false
	for _, t := range rest {
		k, v, ok := strings.Cut(t, "=")
		if !ok {
			continue
		}
		seen[k]++
		first := seen[k] == 1
		second := seen[k] == 2
		switch {
		case k == "src" && first:
			src = v
		case k == "dst" && first:
			l.Remote = v
		case k == "sport" && first:
			l.Local, _ = strconv.Atoi(v)
		case k == "dport" && first:
			l.Port, _ = strconv.Atoi(v)
		case k == "bytes" && first:
			l.BytesOut, hasBytes = numOf(v), true
		case k == "bytes" && second:
			l.BytesIn = numOf(v)
		}
	}
	if src != ip {
		return Link{}, false, false
	}
	return l, hasBytes, true
}

// readLog gives the lines of the log of the router that name the device.
func readLog(mac, ip string) ([]string, string) {
	out, err := runCmd("logread", "-l", "500")
	if err != nil {
		return nil, "none"
	}
	want := []string{strings.ToLower(mac), strings.ToLower(normMAC(mac))}
	var lines []string
	for _, line := range strings.Split(string(out), "\n") {
		low := strings.ToLower(line)
		match := strings.Contains(low, want[0]) || strings.Contains(low, want[1])
		if !match && ip != "" {
			match = strings.Contains(line, " "+ip+" ") || strings.HasSuffix(line, " "+ip)
		}
		if match && strings.TrimSpace(line) != "" {
			lines = append(lines, strings.TrimSpace(line))
		}
	}
	return lines, "logread"
}

func flatten(m map[string]any) map[string]string {
	out := map[string]string{}
	var walk func(prefix string, v any)
	walk = func(prefix string, v any) {
		switch v := v.(type) {
		case map[string]any:
			for k, x := range v {
				walk(prefix+k+".", x)
			}
		default:
			out[strings.TrimSuffix(prefix, ".")] = fmt.Sprint(v)
		}
	}
	walk("", m)
	return out
}

func numOf(v any) *float64 {
	switch v := v.(type) {
	case float64:
		return &v
	case string:
		if f, err := strconv.ParseFloat(v, 64); err == nil {
			return &f
		}
	}
	return nil
}

// firstNumber gives the first number of a text, as "-52 [-53] dBm" -> -52.
func firstNumber(s string) *float64 {
	for _, f := range strings.Fields(s) {
		if v := numOf(strings.Trim(f, "[],")); v != nil {
			return v
		}
	}
	return nil
}

// rateText gives a speed of hostapd (in kbit/s) in words.
func rateText(v any) string {
	n := numOf(v)
	if n == nil {
		return ""
	}
	return fmt.Sprintf("%.1f Mbit/s", *n/1000)
}

// WatchFile is one file of the records of the watch.
type WatchFile struct {
	Name     string `json:"name"`
	Size     int64  `json:"size"`
	Modified int64  `json:"modified"` // Unix milliseconds
}

// watchFileName tells if a name is a name of a file of the watch, with no
// folder in it.
func watchFileName(name string) bool {
	if strings.ContainsAny(name, "/\\") || strings.HasPrefix(name, ".") || strings.Contains(name, "..") {
		return false
	}
	if rest, ok := strings.CutPrefix(name, "kept-"); ok {
		// kept-<stamp>-<key>-<a name of a record>, or ...-why.json
		parts := strings.SplitN(rest, "-", 4)
		if len(parts) != 4 || len(parts[0]) != 8 || len(parts[1]) != 6 {
			return false
		}
		return parts[3] == "why.json" || recordName(parts[3])
	}
	return recordName(name)
}

// recordName tells if a name is a name of a record of the watch: the
// samples (and their older files), the events, or a capture.
func recordName(name string) bool {
	base, n, numbered := strings.Cut(name, ".jsonl.")
	if numbered {
		if _, err := strconv.Atoi(n); err != nil {
			return false
		}
		name = base + ".jsonl"
	}
	switch {
	case strings.HasPrefix(name, "watch-") && strings.HasSuffix(name, ".jsonl"):
		return true
	case strings.HasPrefix(name, "events-") && strings.HasSuffix(name, ".jsonl"):
		return true
	case strings.HasPrefix(name, "capture-") && strings.HasSuffix(name, ".pcap") && !numbered:
		return true
	}
	return false
}

// watchFiles gives the files of the watch, newest first.
func watchFiles(dir string) []WatchFile {
	entries, _ := os.ReadDir(dir)
	out := []WatchFile{}
	for _, e := range entries {
		info, err := e.Info()
		if err != nil || !info.Mode().IsRegular() || !watchFileName(e.Name()) {
			continue
		}
		out = append(out, WatchFile{Name: e.Name(), Size: info.Size(), Modified: info.ModTime().UnixMilli()})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Modified > out[j].Modified })
	return out
}

// cut gives the first max bytes of a text at most, at the end of a
// character, with "…" when it cut.
func cut(s string, max int) string {
	if len(s) <= max {
		return s
	}
	end := max
	for end > 0 && !utf8.RuneStart(s[end]) {
		end--
	}
	return s[:end] + "…"
}
