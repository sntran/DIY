package main

// The scan of the network of the router (docs/design.md, "The home hub").
// The screen Scan of the model of the hub in DIY asks for it (the command
// "scan"). The hub never connects to a device for it: it reads what the
// router knows. That is the DHCP leases (the address and the name of each
// device), and the clients of the Wi-Fi (the signal), as the watch reads
// them (watch.go). The device key of a station of Pecron is its MAC
// address. So the hub knows which devices are stations of Pecron: the
// stations that it reads (its config), and the stations of the last
// sign-in (the candidates). DIY gives the names of the house to the
// stations that are items.

import (
	"bufio"
	"encoding/json"
	"os"
	"slices"
	"sort"
	"strings"
	"time"
)

// The most devices that the hub keeps of a scan, and sends to DIY: the
// relay of the app takes a state of 64 KiB at most (relay.js).
var maxScan = 40

// ScanDevice is one device on the network of the router.
type ScanDevice struct {
	Key    string   `json:"key"` // the MAC address, 12 hex digits
	MAC    string   `json:"mac"`
	IP     string   `json:"ip,omitempty"`
	Host   string   `json:"host,omitempty"` // its name in the DHCP leases
	Wifi   bool     `json:"wifi"`
	Signal *float64 `json:"signal,omitempty"` // dBm
	// "pecron" for a station of Pecron that the hub knows, with its name
	// and its model in the account.
	Maker string `json:"maker,omitempty"`
	// The device key of the station as the maker writes it, for a link.
	DeviceKey string `json:"device_key,omitempty"`
	Name      string `json:"name,omitempty"`
	Model     string `json:"model,omitempty"`
	Linked    bool   `json:"linked"`
	Watched   bool   `json:"watched"`
}

// ScanState is the last scan, for DIY.
type ScanState struct {
	T       int64        `json:"t"` // Unix milliseconds
	Devices []ScanDevice `json:"devices"`
}

// scan reads the devices of the network of the router, and keeps them for
// the state.
func (a *app) scan(c command) {
	a.report(&Setup{ID: c.ID, Cmd: c.Cmd, State: "working"})
	cfg, _ := a.current()
	a.mu.Lock()
	known := slices.Clone(cfg.Devices)
	if time.Since(a.candidatesAt) <= candidatesFor {
		known = append(known, a.candidates...)
	}
	a.mu.Unlock()
	devices := scanNetwork(cfg.Leases, known)
	a.mu.Lock()
	a.scanned = &ScanState{T: time.Now().UnixMilli(), Devices: devices}
	a.mu.Unlock()
	a.report(&Setup{ID: c.ID, Cmd: c.Cmd, State: "done"})
}

// scanNetwork gives the devices of the leases and of the Wi-Fi: the
// stations of Pecron first, then the devices on the Wi-Fi, then by
// address (a device with no address last).
func scanNetwork(leases string, known []DeviceConfig) []ScanDevice {
	byKey := map[string]*ScanDevice{}
	var order []string
	get := func(mac string) *ScanDevice {
		key := normMAC(mac)
		if d, ok := byKey[key]; ok {
			return d
		}
		d := &ScanDevice{Key: key, MAC: macOf(key)}
		byKey[key] = d
		order = append(order, key)
		return d
	}
	for _, l := range readLeases(leases) {
		d := get(l.mac)
		d.IP, d.Host = l.ip, l.host
	}
	for mac, signal := range wifiClients() {
		d := get(mac)
		d.Wifi, d.Signal = true, signal
	}
	for _, k := range known {
		if d, ok := byKey[normMAC(k.DeviceKey)]; ok && d.Maker == "" {
			d.Maker, d.DeviceKey, d.Name, d.Model = "pecron", k.DeviceKey, k.Name, k.Model
		}
	}
	out := make([]ScanDevice, 0, len(order))
	for _, key := range order {
		if len(key) == 12 {
			out = append(out, *byKey[key])
		}
	}
	sort.SliceStable(out, func(i, j int) bool {
		if (out[i].Maker != "") != (out[j].Maker != "") {
			return out[i].Maker != ""
		}
		if out[i].Wifi != out[j].Wifi {
			return out[i].Wifi
		}
		if (out[i].IP == "") != (out[j].IP == "") {
			return out[i].IP != ""
		}
		return out[i].IP < out[j].IP
	})
	if len(out) > maxScan {
		out = out[:maxScan]
	}
	return out
}

type lease struct{ mac, ip, host string }

// readLeases reads a file of DHCP leases of dnsmasq: "<expiry> <mac> <ip>
// <name> <client id>". A name "*" is no name.
func readLeases(path string) []lease {
	f, err := os.Open(path)
	if err != nil {
		return nil
	}
	defer f.Close()
	var out []lease
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		parts := strings.Fields(sc.Text())
		if len(parts) < 3 || len(normMAC(parts[1])) != 12 {
			continue
		}
		l := lease{mac: parts[1], ip: parts[2]}
		if len(parts) >= 4 && parts[3] != "*" {
			l.host = cut(parts[3], 64)
		}
		out = append(out, l)
	}
	return out
}

// wifiClients gives the clients of the Wi-Fi of the router and their
// signal, from the first source that the router has: hostapd on ubus, iw,
// or iwinfo.
func wifiClients() map[string]*float64 {
	if out, ok := clientsHostapd(); ok {
		return out
	}
	if out, ok := clientsIw(); ok {
		return out
	}
	out, _ := clientsIwinfo()
	return out
}

func clientsHostapd() (map[string]*float64, bool) {
	list, err := runCmd("ubus", "list", "hostapd.*")
	names := strings.Fields(string(list))
	if err != nil || len(names) == 0 {
		return nil, false
	}
	out := map[string]*float64{}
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
		for mac, c := range answer.Clients {
			out[normMAC(mac)] = numOf(c["signal"])
		}
	}
	return out, true
}

func clientsIw() (map[string]*float64, bool) {
	list, err := runCmd("iw", "dev")
	if err != nil {
		return nil, false
	}
	var ifaces []string
	for _, line := range strings.Split(string(list), "\n") {
		if f := strings.Fields(line); len(f) == 2 && f[0] == "Interface" {
			ifaces = append(ifaces, f[1])
		}
	}
	if len(ifaces) == 0 {
		return nil, false
	}
	out := map[string]*float64{}
	for _, iface := range ifaces {
		data, err := runCmd("iw", "dev", iface, "station", "dump")
		if err != nil {
			continue
		}
		mac := ""
		for _, line := range strings.Split(string(data), "\n") {
			f := strings.Fields(line)
			switch {
			case len(f) >= 2 && f[0] == "Station":
				mac = normMAC(f[1])
				out[mac] = nil
			case mac != "" && strings.HasPrefix(strings.TrimSpace(line), "signal:"):
				out[mac] = firstNumber(strings.TrimPrefix(strings.TrimSpace(line), "signal:"))
			}
		}
	}
	return out, true
}

func clientsIwinfo() (map[string]*float64, bool) {
	list, err := runCmd("iwinfo")
	if err != nil {
		return map[string]*float64{}, false
	}
	var ifaces []string
	for _, line := range strings.Split(string(list), "\n") {
		if line != "" && line[0] != ' ' && line[0] != '\t' {
			if f := strings.Fields(line); len(f) > 0 {
				ifaces = append(ifaces, f[0])
			}
		}
	}
	out := map[string]*float64{}
	for _, iface := range ifaces {
		data, err := runCmd("iwinfo", iface, "assoclist")
		if err != nil {
			continue
		}
		for _, line := range strings.Split(string(data), "\n") {
			f := strings.Fields(line)
			if len(f) > 1 && len(normMAC(f[0])) == 12 && strings.Count(f[0], ":") == 5 {
				out[normMAC(f[0])] = firstNumber(strings.Join(f[1:], " "))
			}
		}
	}
	return out, true
}

// scanState gives the last scan for the state, with the links and the
// watches of now (a.mu is locked).
func (a *app) scanState() *ScanState {
	if a.scanned == nil {
		return nil
	}
	s := *a.scanned
	s.Devices = slices.Clone(s.Devices)
	for i := range s.Devices {
		d := &s.Devices[i]
		d.Linked = slices.ContainsFunc(a.cfg.Devices, func(c DeviceConfig) bool { return normMAC(c.DeviceKey) == d.Key })
		d.Watched = a.cfg.watches(d.Key)
	}
	return &s
}
