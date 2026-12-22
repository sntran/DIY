package main

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

// fakeRouter answers the commands of the router that the watch runs.
type fakeRouter struct {
	mu   sync.Mutex
	outs map[string]string // the command line -> its output
}

func (f *fakeRouter) set(line, out string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.outs[line] = out
}

func (f *fakeRouter) run(name string, args ...string) ([]byte, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	out, ok := f.outs[strings.Join(append([]string{name}, args...), " ")]
	if !ok {
		return nil, errors.New("not found")
	}
	return []byte(out), nil
}

// useRouter puts a fake router in place for one test.
func useRouter(t *testing.T) (*fakeRouter, string) {
	t.Helper()
	f := &fakeRouter{outs: map[string]string{}}
	oldRun, oldPath, oldNets, oldOpen := runCmd, conntrackPath, ifaceNets, openFrames
	dir := t.TempDir()
	runCmd = f.run
	conntrackPath = filepath.Join(dir, "nf_conntrack")
	ifaceNets = func() map[string][]*net.IPNet {
		_, lan, _ := net.ParseCIDR("192.168.8.1/24")
		_, guest, _ := net.ParseCIDR("192.168.9.1/24")
		return map[string][]*net.IPNet{"br-lan": {lan}, "br-guest": {guest}}
	}
	openFrames = func(iface, mac string) (frameSource, error) { return nil, errors.New("no capture in this test") }
	t.Cleanup(func() { runCmd, conntrackPath, ifaceNets, openFrames = oldRun, oldPath, oldNets, oldOpen })
	return f, dir
}

const conntrackLine = "ipv4     2 tcp      6 7438 ESTABLISHED src=192.168.8.50 dst=3.5.6.7 sport=50000 dport=8883 packets=10 bytes=%d src=3.5.6.7 dst=1.2.3.4 sport=8883 dport=50000 packets=8 bytes=900 [ASSURED] mark=0 zone=0 use=2\n"

func TestWatch(t *testing.T) {
	f, dir := useRouter(t)
	leases := filepath.Join(dir, "leases")
	os.WriteFile(leases, []byte("1700000000 b8:d0:8f:98:c9:db 192.168.8.50 F5000 *\n"), 0o600)
	f.set("ubus list hostapd.*", "hostapd.phy0-ap0\nhostapd.phy1-ap0\n")
	f.set("ubus call hostapd.phy0-ap0 get_clients", `{"freq":2437,"clients":{"B8:D0:8F:98:C9:DB":{"signal":-61,"bytes":{"rx":1000,"tx":2000},"rate":{"rx":72200,"tx":65000},"connected_time":500}}}`)
	f.set("ubus call hostapd.phy1-ap0 get_clients", `{"freq":5180,"clients":{}}`)
	f.set("logread -l 500", "Mon Dec 22 07:00:00 2026 daemon.info hostapd: phy0-ap0: STA b8:d0:8f:98:c9:db WPA: pairwise key handshake completed\nMon Dec 22 07:00:01 2026 daemon.info dnsmasq-dhcp: DHCPACK(br-lan) 192.168.8.50 b8:d0:8f:98:c9:db F5000\nother line\n")
	os.WriteFile(conntrackPath, []byte(strings.Replace(conntrackLine, "%d", "500", 1)+
		"ipv4     2 udp      17 20 src=192.168.8.50 dst=192.168.8.1 sport=4000 dport=53 packets=1 bytes=60 src=192.168.8.1 dst=192.168.8.50 sport=53 dport=4000 packets=1 bytes=90 mark=0 use=1\n"+
		"ipv4     2 tcp      6 100 ESTABLISHED src=192.168.8.77 dst=8.8.8.8 sport=1 dport=443 packets=1 bytes=1 src=8.8.8.8 dst=1.2.3.4 sport=443 dport=1 packets=1 bytes=1 mark=0 use=1\n"), 0o600)

	start := time.UnixMilli(1_800_000_000_000)
	w := newWatcher(WatchConfig{Key: "B8D08F98C9DB", Name: "F5000LFP_C9DB", Model: "F5000LFP"}, leases, filepath.Join(dir, "data"), start)
	s := w.sample(start)
	if s.IP != "192.168.8.50" || s.Sources != (Sources{"hostapd", "conntrack", "logread"}) {
		t.Fatalf("%+v", s)
	}
	if s.Wifi == nil || !s.Wifi.Connected || *s.Wifi.Signal != -61 || s.Wifi.RxRate != "72.2 Mbit/s" || *s.Wifi.OnFor != 500 || s.Wifi.Iface != "phy0-ap0" {
		t.Fatalf("%+v", s.Wifi)
	}
	if len(s.Links) != 2 || s.Links[0].Remote != "3.5.6.7" || s.Links[0].Port != 8883 || *s.Links[0].BytesOut != 500 || *s.Links[0].BytesIn != 900 || s.Links[0].Timeout != 7438 || s.Links[1].Port != 53 {
		t.Fatalf("%+v", s.Links)
	}
	if len(s.Log) != 2 || !strings.Contains(s.Events[0].Text, "The watch started") || len(s.Events) != 3 {
		t.Fatalf("%+v %+v", s.Log, s.Events)
	}
	snap := w.snapshot()
	if snap.MAC != "b8:d0:8f:98:c9:db" || snap.Key != "b8d08f98c9db" || snap.Last.Log != nil || snap.Last.Wifi.Raw != nil || snap.Capture.Error == "" {
		t.Fatalf("%+v", snap)
	}

	// The same data 4 minutes later: no new log line, and the link is quiet.
	t2 := start.Add(4 * time.Minute)
	s = w.sample(t2)
	if len(s.Log) != 0 || len(s.Events) != 1 || !strings.Contains(s.Events[0].Text, "carries no data") || !s.Links[0].Quiet {
		t.Fatalf("%+v", s.Events)
	}
	// New bytes: the link carries data again.
	os.WriteFile(conntrackPath, []byte(strings.Replace(conntrackLine, "%d", "800", 1)), 0o600)
	s = w.sample(t2.Add(time.Minute))
	if len(s.Events) != 1 || !strings.Contains(s.Events[0].Text, "carries data again") {
		t.Fatalf("%+v", s.Events)
	}
	// The device leaves the Wi-Fi, its address changes, and its link closes.
	f.set("ubus call hostapd.phy0-ap0 get_clients", `{"clients":{}}`)
	os.WriteFile(leases, []byte("1700000000 b8:d0:8f:98:c9:db 192.168.9.60 F5000 *\n"), 0o600)
	os.WriteFile(conntrackPath, nil, 0o600)
	s = w.sample(t2.Add(2 * time.Minute))
	text := eventsText(s.Events)
	for _, want := range []string{"left the Wi-Fi", "address changed", "A connection closed: tcp 3.5.6.7:8883"} {
		if !strings.Contains(text, want) {
			t.Fatalf("no %q in %s", want, text)
		}
	}
	// It comes back, with a new link and a shorter time on the Wi-Fi.
	f.set("ubus call hostapd.phy0-ap0 get_clients", `{"clients":{"b8:d0:8f:98:c9:db":{"signal":-70,"connected_time":10}}}`)
	os.WriteFile(conntrackPath, []byte(strings.Replace(strings.Replace(conntrackLine, "%d", "5", 1), "192.168.8.50", "192.168.9.60", 1)), 0o600)
	s = w.sample(t2.Add(3 * time.Minute))
	text = eventsText(s.Events)
	if !strings.Contains(text, "joined the Wi-Fi") || !strings.Contains(text, "A new connection") {
		t.Fatalf("%s", text)
	}
	f.set("ubus call hostapd.phy0-ap0 get_clients", `{"clients":{"b8:d0:8f:98:c9:db":{"signal":-70,"connected_time":2}}}`)
	s = w.sample(t2.Add(4 * time.Minute))
	if !strings.Contains(eventsText(s.Events), "joined the Wi-Fi again") {
		t.Fatalf("%+v", s.Events)
	}

	// The records: one JSON object on each line, and a file that turns.
	data, _ := os.ReadFile(filepath.Join(dir, "data", "watch-b8d08f98c9db.jsonl"))
	lines := strings.Split(strings.TrimSpace(string(data)), "\n")
	var first Sample
	if len(lines) != 6 || json.Unmarshal([]byte(lines[0]), &first) != nil || first.Wifi.Raw["signal"] != "-61" {
		t.Fatalf("%d %s", len(lines), lines[0])
	}
	old := watchFileMax
	watchFileMax = 10
	w.sample(t2.Add(5 * time.Minute))
	watchFileMax = old
	if _, err := os.Stat(filepath.Join(dir, "data", "watch-b8d08f98c9db.jsonl.1")); err != nil {
		t.Fatal(err)
	}
	// The events keep the last maxWatchEvents.
	for i := 0; i < maxWatchEvents; i++ {
		w.mu.Lock()
		w.prev = nil
		w.mu.Unlock()
		w.sample(t2.Add(time.Duration(6+i) * time.Minute))
	}
	if n := len(w.snapshot().Events); n != maxWatchEvents {
		t.Fatalf("%d events", n)
	}
}

func eventsText(list []Event) string {
	var b strings.Builder
	for _, e := range list {
		b.WriteString(e.Text + "\n")
	}
	return b.String()
}

func TestWatchSources(t *testing.T) {
	f, _ := useRouter(t)
	mac := "b8:d0:8f:98:c9:db"
	// No source at all.
	if w, src := readWifi(mac); w != nil || src != "none" {
		t.Fatalf("%v %s", w, src)
	}
	if lines, src := readLog(mac, ""); lines != nil || src != "none" {
		t.Fatal(src)
	}
	if links, src := readLinks("192.168.8.50"); len(links) != 0 || src != "none" {
		t.Fatal(src)
	}
	// hostapd with no interface, and with answers that do not read.
	f.set("ubus list hostapd.*", "")
	if _, ok := wifiHostapd(mac); ok {
		t.Fatal("hostapd with no interface")
	}
	f.set("ubus list hostapd.*", "hostapd.a hostapd.b")
	f.set("ubus call hostapd.b get_clients", "not json")
	if w, ok := wifiHostapd(mac); !ok || w.Connected {
		t.Fatalf("%+v", w)
	}
	delete(f.outs, "ubus list hostapd.*")

	// iw.
	f.set("iw dev", "phy#0\n\tInterface wlan0\n\t\tifindex 5\nphy#1\n\tInterface wlan1\n")
	f.set("iw dev wlan1 station get "+mac, "Station b8:d0:8f:98:c9:db (on wlan1)\n\tinactive time:\t1520 ms\n\trx bytes:\t123\n\ttx bytes:\t456\n\tsignal:  \t-52 [-53, -55] dBm\n\ttx bitrate:\t65.0 MBit/s MCS 7\n\trx bitrate:\t72.2 MBit/s\n\tconnected time:\t3600 seconds\n")
	w, src := readWifi(mac)
	if src != "iw" || !w.Connected || w.Iface != "wlan1" || *w.Signal != -52 || *w.Inactive != 1520 || *w.OnFor != 3600 || *w.RxBytes != 123 || w.TxRate != "65.0 MBit/s MCS 7" {
		t.Fatalf("%s %+v", src, w)
	}
	f.set("iw dev wlan1 station get "+mac, "")
	if w, ok := wifiIw(mac); !ok || w.Connected {
		t.Fatal("iw with no station")
	}
	f.set("iw dev", "nothing")
	if _, ok := wifiIw(mac); ok {
		t.Fatal("iw with no interface")
	}
	delete(f.outs, "iw dev")

	// iwinfo.
	f.set("iwinfo", "ra0       ESSID: \"Home\"\n          Access Point: 11:22\nrax0      ESSID: \"Home\"\n")
	f.set("iwinfo rax0 assoclist", "B8:D0:8F:98:C9:DB  -58 dBm / -95 dBm (SNR 37)  250 ms ago\n\tRX: 72.2 MBit/s, MCS 7, 20MHz      1234 Pkts.\n\tTX: 65.0 MBit/s, MCS 6, 20MHz       567 Pkts.\n")
	w, src = readWifi(mac)
	if src != "iwinfo" || !w.Connected || w.Iface != "rax0" || *w.Signal != -58 || *w.Inactive != 250 || !strings.HasPrefix(w.RxRate, "72.2") || !strings.HasPrefix(w.TxRate, "65.0") {
		t.Fatalf("%s %+v", src, w)
	}
	f.set("iwinfo rax0 assoclist", "No station connected\n")
	if w, ok := wifiIwinfo(mac); !ok || w.Connected {
		t.Fatal("iwinfo with no station")
	}
	f.set("iwinfo", "\n")
	if _, ok := wifiIwinfo(mac); ok {
		t.Fatal("iwinfo with no interface")
	}

	// conntrack with no bytes, and lines that do not read.
	os.WriteFile(conntrackPath, []byte("short line\nipv4 2 tcp 6 30 SYN_SENT src=192.168.8.50 dst=3.5.6.7 sport=1 dport=8883 [UNREPLIED] src=3.5.6.7 dst=1.2.3.4 sport=8883 dport=1 mark=0 use=1\n"), 0o600)
	links, src := readLinks("192.168.8.50")
	if src != "conntrack, no bytes" || len(links) != 1 || links[0].State != "SYN_SENT" || links[0].BytesOut != nil {
		t.Fatalf("%s %+v", src, links)
	}
	if _, _, ok := parseConntrack("ipv4 2 tcp 6 30 x=1 y", ""); ok {
		t.Fatal("a line with no address")
	}

	if macOf("12") != "" || macOf("B8-D0-8F-98-C9-DB") != mac {
		t.Fatal("macOf")
	}
	if firstNumber("no number") != nil || rateText("x") != "" || numOf(true) != nil {
		t.Fatal("numbers")
	}
	if !private("") || private("3.5.6.7") || !private("192.168.1.1") {
		t.Fatal("private")
	}
	if ifaceOf("192.168.9.4") != "br-guest" || ifaceOf("10.0.0.1") != "" || ifaceOf("") != "" {
		t.Fatal("ifaceOf")
	}
	if cut("abc", 5) != "abc" || cut("aé", 2) != "a…" || len(cut(strings.Repeat("x", 300), maxEventText)) > maxEventText+3 {
		t.Fatal("cut")
	}
	if got := flatten(map[string]any{"a": map[string]any{"b": 1.0}, "c": "x"}); got["a.b"] != "1" || got["c"] != "x" {
		t.Fatalf("%v", got)
	}
}

// fakeFrames gives frames, then an error.
type fakeFrames struct {
	mu     sync.Mutex
	frames [][]byte
	err    error
	closed bool
}

func (f *fakeFrames) Read(buf []byte) (int, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if len(f.frames) == 0 {
		if f.err != nil {
			return 0, f.err
		}
		time.Sleep(time.Millisecond)
		return 0, nil
	}
	n := copy(buf, f.frames[0])
	f.frames = f.frames[1:]
	return n, nil
}

func (f *fakeFrames) Close() error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.closed = true
	return nil
}

func TestCapture(t *testing.T) {
	_, dir := useRouter(t)
	mac := "b8:d0:8f:98:c9:db"
	frame := append([]byte{0xb8, 0xd0, 0x8f, 0x98, 0xc9, 0xdb, 1, 2, 3, 4, 5, 6, 8, 0}, bytes.Repeat([]byte{7}, 100)...)
	src := &fakeFrames{frames: [][]byte{frame, frame, frame}}
	openFrames = func(iface, m string) (frameSource, error) {
		if iface != "br-lan" || m != mac {
			t.Fatalf("%s %s", iface, m)
		}
		return src, nil
	}
	oldMax, oldFiles := captureFileMax, captureFiles
	captureFileMax, captureFiles = 100, 2
	defer func() { captureFileMax, captureFiles = oldMax, oldFiles }()

	c := startCapture(mac, "br-lan", dir, "b8d08f98c9db")
	deadline := time.Now().Add(2 * time.Second)
	for c.state().Packets < 3 && time.Now().Before(deadline) {
		time.Sleep(5 * time.Millisecond)
	}
	c.stop()
	c.stop()
	st := c.state()
	if st.On || st.Packets != 3 || st.Bytes != int64(3*len(frame)) || st.Iface != "br-lan" || !src.closed {
		t.Fatalf("%+v", st)
	}
	// Each file holds one frame (100 bytes at most before it): the oldest goes.
	list := captureList(dir, "b8d08f98c9db")
	if len(list) != 2 || list[0].index != 2 || list[1].index != 3 {
		t.Fatalf("%+v", list)
	}
	data, _ := os.ReadFile(filepath.Join(dir, list[1].name))
	if binary.LittleEndian.Uint32(data) != 0xa1b2c3d4 || binary.LittleEndian.Uint32(data[20:]) != 1 ||
		int(binary.LittleEndian.Uint32(data[32:])) != len(frame) || !bytes.Equal(data[40:], frame) {
		t.Fatalf("% x", data[:48])
	}
	// A new capture goes on after the last file.
	src2 := &fakeFrames{frames: [][]byte{frame}, err: io.ErrUnexpectedEOF}
	openFrames = func(string, string) (frameSource, error) { return src2, nil }
	c = startCapture(mac, "br-lan", dir, "b8d08f98c9db")
	<-c.ended
	if st := c.state(); st.On || !strings.Contains(st.Error, "unexpected EOF") || st.Packets != 1 || lastCaptureIndex(dir, "b8d08f98c9db") != 4 {
		t.Fatalf("%+v", st)
	}
	// A long frame keeps captureSnap bytes.
	oldSnap := captureSnap
	captureSnap = 20
	c = &capturer{dir: dir, key: "long", done: make(chan struct{}), ended: make(chan struct{})}
	c.add(frame, time.Now())
	c.closeFile()
	captureSnap = oldSnap
	data, _ = os.ReadFile(captureName(dir, "long", 1))
	if len(data) != 24+16+20 || int(binary.LittleEndian.Uint32(data[36:])) != len(frame) {
		t.Fatalf("%d", len(data))
	}

	// The errors.
	for _, c := range []*capturer{
		startCapture(mac, "", dir, "k"),
		startCapture(mac, "br-lan", "", "k"),
	} {
		if c.state().On || c.state().Error == "" {
			t.Fatalf("%+v", c.state())
		}
		c.stop()
	}
	openFrames = func(string, string) (frameSource, error) { return nil, errors.New("no right") }
	if c := startCapture(mac, "br-lan", dir, "k"); !strings.Contains(c.state().Error, "no right") {
		t.Fatalf("%+v", c.state())
	}
	file := filepath.Join(dir, "a-file")
	os.WriteFile(file, nil, 0o600)
	c = &capturer{dir: file, key: "k"}
	if err := c.add(frame, time.Now()); err == nil {
		t.Fatal("a capture in a folder that is a file")
	}
	if openRawFrames("no-such-interface", mac); true {
		if _, err := openRawFrames("eth0", "bad"); err == nil {
			t.Fatal("a bad MAC address")
		}
	}
}

func TestMacFilter(t *testing.T) {
	mac, _ := parseMAC("b8:d0:8f:98:c9:db")
	prog := macFilter(mac)
	other := []byte{1, 2, 3, 4, 5, 6}
	frame := func(dst, src []byte) []byte { return append(append(append([]byte{}, dst...), src...), 8, 0, 1) }
	for _, c := range []struct {
		frame []byte
		keep  bool
	}{
		{frame(mac, other), true},
		{frame(other, mac), true},
		{frame(other, other), false},
		{frame(other, append([]byte{0xb8, 0xd1}, mac[2:]...)), false},
		{frame(append([]byte{0xb8, 0xd1}, mac[2:]...), other), false},
		{[]byte{1, 2}, false},
		{[]byte{1, 2, 3, 4, 5, 6, 7, 8, 9, 10}, false},
	} {
		if got := runFilter(prog, c.frame) != 0; got != c.keep {
			t.Fatalf("% x: %v", c.frame, got)
		}
	}
	if runFilter([]bpfInstr{{0x20, 0, 0, 0}}, []byte{1, 2, 3, 4}) != 0 {
		t.Fatal("a program with no return")
	}
	if _, err := parseMAC("zz:zz:zz:zz:zz:zz"); err == nil {
		t.Fatal("parseMAC")
	}
	if _, err := parseMAC("12"); err == nil {
		t.Fatal("parseMAC")
	}
}

func TestWatchCommands(t *testing.T) {
	f, dir := useRouter(t)
	f.set("ubus list hostapd.*", "")
	old := dataDir
	dataDir = filepath.Join(dir, "data")
	defer func() { dataDir = old }()
	fc := &fakeCloud{}
	cloud := httptest.NewServer(fc.handler(t))
	defer cloud.Close()
	a, srv, path := newTestApp(t, cloud)
	cfg, _ := a.current()
	k, _ := KeysOf(cfg.Code)
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "sign_in", "id": "w1", "maker": "pecron",
		"region": "na", "email": "me@example.com", "password": "secret"})})

	// Watch a device of the sign-in: it needs no key.
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "watch", "id": "w2", "keys": []string{"5037CD3A3B91", "bad"}})})
	s := setupOf(t, a)
	if s.State != "done" || !s.Devices[0].Watched || s.Devices[0].Linked {
		t.Fatalf("%+v", s)
	}
	saved, _ := loadConfig(path)
	if len(saved.Watch) != 1 || saved.Watch[0].Key != "5037cd3a3b91" || saved.Watch[0].Name == "" {
		t.Fatalf("%+v", saved.Watch)
	}
	deadline := time.Now().Add(2 * time.Second)
	var list []WatchState
	for time.Now().Before(deadline) {
		list, _ = a.info()["watch"].([]WatchState)
		if len(list) == 1 && list[0].Last != nil {
			break
		}
		time.Sleep(5 * time.Millisecond)
	}
	if len(list) != 1 || list[0].Last == nil || list[0].MAC != "50:37:cd:3a:3b:91" {
		t.Fatalf("%+v", list)
	}

	// The page of the hub lists the files and gives one.
	// The watcher writes its files after its first look: they can be late.
	for time.Now().Before(deadline) {
		if _, err := os.Stat(filepath.Join(dataDir, "events-5037cd3a3b91.jsonl")); err == nil {
			break
		}
		time.Sleep(5 * time.Millisecond)
	}
	os.WriteFile(filepath.Join(dataDir, "capture-x-000001.pcap"), []byte("pcap"), 0o600)
	os.WriteFile(filepath.Join(dataDir, "other.txt"), []byte("no"), 0o600)
	resp, err := http.Get(srv.URL + "/watch")
	if err != nil {
		t.Fatal(err)
	}
	var files struct{ Files []WatchFile }
	json.NewDecoder(resp.Body).Decode(&files)
	resp.Body.Close()
	if len(files.Files) != 3 {
		t.Fatalf("%+v", files)
	}
	resp, _ = http.Get(srv.URL + "/watch/capture-x-000001.pcap")
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if string(body) != "pcap" || !strings.Contains(resp.Header.Get("Content-Disposition"), "capture-x-000001.pcap") {
		t.Fatalf("%s", body)
	}
	for _, name := range []string{"other.txt", "..%2Fdiy-hub.json", ".watch-x.jsonl", "kept-x-why.json"} {
		resp, _ = http.Get(srv.URL + "/watch/" + name)
		resp.Body.Close()
		if resp.StatusCode != 404 {
			t.Fatalf("%s: %d", name, resp.StatusCode)
		}
	}

	// Stop the watch, and a command with no MAC address.
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "unwatch", "id": "w3", "keys": []string{"50:37:cd:3a:3b:91"}})})
	if cfg, _ := a.current(); len(cfg.Watch) != 0 || a.info()["watch"] != nil {
		t.Fatalf("%+v", cfg.Watch)
	}
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "watch", "id": "w4", "keys": []string{"bad"}})})
	if s := setupOf(t, a); s.State != "failed" || !strings.Contains(s.Error, "MAC") {
		t.Fatalf("%+v", s)
	}
	// A config that cannot be saved.
	a.mu.Lock()
	a.path = filepath.Join(dir, "no-such-dir", "c.json")
	a.mu.Unlock()
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "watch", "id": "w5", "keys": []string{"5037CD3A3B91"}})})
	if s := setupOf(t, a); s.State != "failed" {
		t.Fatalf("%+v", s)
	}
	if (&Config{DataDir: "/x"}).dir() != "/x" {
		t.Fatal("dir")
	}
}

func TestWatcherRun(t *testing.T) {
	_, dir := useRouter(t)
	old := watchEvery
	watchEvery = time.Millisecond
	defer func() { watchEvery = old }()
	w := newWatcher(WatchConfig{Key: "b8d08f98c9db"}, filepath.Join(dir, "none"), "", time.Now())
	stop := make(chan struct{})
	done := make(chan struct{})
	go func() { w.run(stop); close(done) }()
	time.Sleep(10 * time.Millisecond)
	close(stop)
	<-done
	if w.snapshot().Last == nil {
		t.Fatal("no sample")
	}
	// A capture that moves to another network starts again.
	var opened []string
	openFrames = func(iface, mac string) (frameSource, error) {
		opened = append(opened, iface)
		return &fakeFrames{}, nil
	}
	w.dir = dir
	w.ensureCapture("192.168.8.5")
	w.ensureCapture("192.168.8.6")
	w.ensureCapture("192.168.9.5")
	w.ensureCapture("")
	w.stopCapture()
	if strings.Join(opened, ",") != "br-lan,br-guest" {
		t.Fatalf("%v", opened)
	}
}
