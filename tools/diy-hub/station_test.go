package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestStuffing(t *testing.T) {
	// A payload with 0xAA 0xAA and 0xAA 0x55 in it.
	payload := []byte{0x01, 0xAA, 0xAA, 0x02, 0xAA, 0x55, 0x03}
	raw := buildFrame(0x0014, payload, 0xAAAA)
	if !bytes.Contains(raw[2:], []byte{0xAA, 0x55}) {
		t.Fatal("no stuffing in the frame")
	}
	// Noise before the sync word.
	r := bufio.NewReader(bytes.NewReader(append([]byte{0x00, 0x13, 0xAA}, raw...)))
	f, err := readFrame(r)
	if err != nil {
		t.Fatal(err)
	}
	if f.cmd != 0x0014 || f.id != 0xAAAA || !bytes.Equal(f.payload, payload) {
		t.Fatalf("got %#v", f)
	}
}

func TestReadFrameErrors(t *testing.T) {
	if _, err := readFrame(bufio.NewReader(bytes.NewReader(bytes.Repeat([]byte{1}, 600)))); err != errNoSync {
		t.Fatalf("want no sync, got %v", err)
	}
	cut := buildFrame(0x0014, []byte{1, 2, 3, 4}, 1)
	if _, err := readFrame(bufio.NewReader(bytes.NewReader(cut[:len(cut)-2]))); err == nil {
		t.Fatal("a cut frame gave no error")
	}
	short := []byte{0xAA, 0xAA, 0x00, 0x02, 0x00, 0x00}
	if _, err := readFrame(bufio.NewReader(bytes.NewReader(short))); err == nil {
		t.Fatal("a short frame gave no error")
	}
	long := []byte{0xAA, 0xAA, 0xFF, 0xFF}
	if _, err := readFrame(bufio.NewReader(bytes.NewReader(long))); err == nil {
		t.Fatal("a long frame gave no error")
	}
}

func TestParseFields(t *testing.T) {
	p := join(numberField(1, 525, 1), numberField(2, -7, 0), boolField(3, true), bytesField(4, []byte("hi")), structField(5, 0))
	got := parseFields(p)
	if len(got) != 5 || got[0].num != 52.5 || got[1].num != -7 || !got[2].b || string(got[3].bytes) != "hi" || got[4].kind != kindStruct {
		t.Fatalf("got %+v", got)
	}
	// A cut payload keeps the fields before the cut.
	if n := len(parseFields(p[:len(p)-7])); n != 3 {
		t.Fatalf("got %d fields of a cut payload", n)
	}
}

func TestReadF5000(t *testing.T) {
	fake := newFakeStation(t, f5000Parts()...)
	s, err := Dial(fake.addr(), fake.authKey(), nil, 2*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	s.SetPartWait(300 * time.Millisecond)
	f, err := s.Read(2 * time.Second)
	if err != nil {
		t.Fatal(err)
	}
	check := func(path string, want float64) {
		t.Helper()
		got := number(f, path)
		if got == nil || *got != want {
			t.Errorf("%s: got %v, want %v", path, got, want)
		}
	}
	check("battery_percentage", 44)
	check("total_input_power", 401)
	check("total_output_power", 354)
	check("host_packet_data_jdb.host_packet_voltage", 52.5)
	check("host_packet_data_jdb.host_packet_current", -6.8)
	check("dc_data_input_hm.dc_input_power", 401)
	check("ac_data_output_hm.ac_output_voltage", 120.5)
	if f["ac_switch_hm"] != true || f["dc_switch_hm"] != false {
		t.Errorf("switches: %v %v", f["ac_switch_hm"], f["dc_switch_hm"])
	}
	packs, _ := f["charging_pack_data_jdb"].([]any)
	if len(packs) != 2 || packs[0].(map[string]any)["charging_pack_battery"] != 80.0 {
		t.Errorf("packs: %v", f["charging_pack_data_jdb"])
	}
	if f["field_77"] != 7.0 {
		t.Errorf("unknown field: %v", f["field_77"])
	}
	// A second read on the same session works too.
	if f2, err := s.Read(2 * time.Second); err != nil || len(f2) == 0 {
		t.Fatalf("second read: %v %v", f2, err)
	}
	if _, writes := fake.counts(); writes != 0 {
		t.Fatal("the reader sent a write")
	}
}

func TestNamesFromModel(t *testing.T) {
	tsl := json.RawMessage(`{"properties":[{"id":1,"code":"soc"},{"id":28,"code":"pv","specs":[{"id":1,"code":"pv1_power"},{"id":2,"code":"pv2_power"}]},{"id":9,"code":""}]}`)
	n, err := namesFromTSL(tsl)
	if err != nil {
		t.Fatal(err)
	}
	fake := newFakeStation(t, join(numberField(1, 50, 0), structField(28, 2), numberField(1, 300, 0), numberField(2, 250, 0)))
	s, err := Dial(fake.addr(), fake.authKey(), n, 2*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	s.SetPartWait(200 * time.Millisecond)
	f, _ := s.Read(2 * time.Second)
	if *number(f, "soc") != 50 || *number(f, "pv.pv2_power") != 250 {
		t.Fatalf("got %v", f)
	}
	if _, err := namesFromTSL(json.RawMessage(`[1]`)); err == nil {
		t.Fatal("a bad model gave no error")
	}
}

func TestLoginErrors(t *testing.T) {
	fake := newFakeStation(t, f5000Parts()...)
	other := "ZmVkY2JhOTg3NjU0MzIxMA==" // another 16-byte key
	if _, err := Dial(fake.addr(), other, nil, 2*time.Second); err == nil || !strings.Contains(err.Error(), "refused") {
		t.Fatalf("a wrong key: %v", err)
	}
	if _, err := Dial(fake.addr(), "not base64!", nil, time.Second); err == nil {
		t.Fatal("a bad key gave no error")
	}
	if _, err := Dial(fake.addr(), "AAAA", nil, time.Second); err == nil {
		t.Fatal("a short key gave no error")
	}
	if _, err := Dial("127.0.0.1:1", fake.authKey(), nil, time.Second); err == nil {
		t.Fatal("no station gave no error")
	}
}

func TestLeases(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "dhcp.leases")
	os.WriteFile(path, []byte("1766300000 aa:bb:cc:00:11:22 192.168.8.50 phone *\n1766300000 50:37:cd:3a:3b:91 192.168.8.61 * 01:50:37:cd:3a:3b:91\n"), 0o644)
	if ip := leaseIP(path, "5037CD3A3B91"); ip != "192.168.8.61" {
		t.Fatalf("got %q", ip)
	}
	if ip := leaseIP(path, "000000000000"); ip != "" {
		t.Fatalf("got %q", ip)
	}
	if ip := leaseIP(filepath.Join(dir, "none"), "5037CD3A3B91"); ip != "" {
		t.Fatalf("got %q", ip)
	}
}

func TestWatchAndPage(t *testing.T) {
	fake := newFakeStation(t, f5000Parts()...)
	fake.emptyAt = 2 // the second read gets no data: a new session follows
	defer func(d time.Duration) { readTimeout = d }(readTimeout)
	readTimeout = 300 * time.Millisecond
	defer func(d time.Duration) { minInterval = d }(minInterval)
	minInterval = 10 * time.Millisecond
	host, port, _ := strings.Cut(fake.addr(), ":")
	_ = port
	cfg := &Config{Interval: 0.01, Leases: "/nonexistent", Devices: []DeviceConfig{
		{Name: "F5000LFP", Model: "F5000LFP", DeviceKey: "5037CD3A3B91", AuthKey: fake.authKey(), IP: host},
		{Name: "E3600LFP", Model: "E3600LFP", DeviceKey: "AABBCCDDEEFF", AuthKey: fake.authKey()},
	}}
	dial := func(addr, key string, n *Names, timeout time.Duration) (Reader, error) {
		s, err := Dial(fake.addr(), key, n, timeout) // the port of the fake, not 6607
		if err != nil {
			return nil, err
		}
		s.SetPartWait(100 * time.Millisecond)
		return s, nil
	}
	a := newApp(filepath.Join(t.TempDir(), "c.json"))
	a.dial = dial
	if err := a.start(cfg); err != nil {
		t.Fatal(err)
	}
	defer a.close()
	srv := httptest.NewServer(a.handler())
	defer srv.Close()

	deadline := time.Now().Add(5 * time.Second)
	for {
		var got struct {
			Stations []State `json:"stations"`
		}
		resp, err := http.Get(srv.URL + "/state")
		if err != nil {
			t.Fatal(err)
		}
		json.NewDecoder(resp.Body).Decode(&got)
		resp.Body.Close()
		f5, e36 := got.Stations[0], got.Stations[1]
		if reads, _ := fake.counts(); f5.Live && len(f5.History) >= 3 && reads >= 3 && strings.Contains(e36.Problem, "no address") {
			if *number(f5.Fields, "battery_percentage") != 44 {
				t.Fatalf("fields: %v", f5.Fields)
			}
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("no live data: %+v", got.Stations)
		}
		time.Sleep(20 * time.Millisecond)
	}

	// The page and the stream of changes.
	resp, err := http.Get(srv.URL + "/")
	if err != nil || resp.StatusCode != 200 {
		t.Fatalf("page: %v %v", err, resp)
	}
	resp.Body.Close()
	resp, err = http.Get(srv.URL + "/events")
	if err != nil {
		t.Fatal(err)
	}
	line, _ := bufio.NewReader(resp.Body).ReadString('\n')
	resp.Body.Close()
	if !strings.HasPrefix(line, "data: {") {
		t.Fatalf("events: %q", line)
	}
	if _, writes := fake.counts(); writes != 0 {
		t.Fatal("the reader sent a write")
	}
}

func TestConfig(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "c.json")
	os.WriteFile(path, []byte(`{"devices":[{"name":"x","device_key":"k","auth_key":"a"}],"interval_seconds":0.5}`), 0o600)
	c, err := loadConfig(path)
	if err != nil {
		t.Fatal(err)
	}
	if c.Listen != ":8787" || c.interval() != minInterval || c.Leases != "/tmp/dhcp.leases" {
		t.Fatalf("got %+v", c)
	}
	// A config with no station: the page shows the setup.
	os.WriteFile(path, []byte(`{"listen":"","site":""}`), 0o600)
	if c, err = loadConfig(path); err != nil || c.Devices == nil || c.site() != DefaultSite {
		t.Fatalf("got %+v %v", c, err)
	}
	os.WriteFile(path, []byte(`{`), 0o600)
	if _, err := loadConfig(path); err == nil {
		t.Fatal("bad JSON gave no error")
	}
}

func TestEmptyRead(t *testing.T) {
	fake := newFakeStation(t, f5000Parts()...)
	fake.emptyAll = true
	s, err := Dial(fake.addr(), fake.authKey(), nil, time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	s.SetPartWait(50 * time.Millisecond)
	got, err := s.Read(200 * time.Millisecond)
	if err != nil || len(got) != 0 {
		t.Fatalf("%v %v", got, err)
	}
	// The read asked two times: the station answered, and sent nothing.
	if reads, _ := fake.counts(); reads != 2 {
		t.Fatalf("reads %d", reads)
	}
	want := "it answered the ask and sent no parts; in 50ms of waiting it sent nothing, and the link stayed open; the login answer was 3=0"
	if s.Note() != want {
		t.Fatalf("note %q", s.Note())
	}
	// The listen test is one time for each station: the next session
	// keeps its result, and does not wait.
	s2, err := Dial(fake.addr(), fake.authKey(), nil, time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer s2.Close()
	if got, err := s2.Read(200 * time.Millisecond); err != nil || len(got) != 0 || s2.Note() != want {
		t.Fatalf("%v %v %q", got, err, s2.Note())
	}

	for _, c := range []struct {
		acks, empty, closed, other int
		want                       string
	}{
		{0, 0, 0, 0, "it did not answer the ask and sent no parts"},
		{1, 2, 0, 0, "it answered the ask, and sent 2 empty parts"},
		{1, 0, 3, 1, "it answered the ask, and sent 3 parts that the key does not open, 1 other messages"},
	} {
		if got := readNote(c.acks, c.empty, c.closed, c.other); got != c.want {
			t.Fatalf("%q, not %q", got, c.want)
		}
	}
}

func TestListen(t *testing.T) {
	// A station that sends its state by itself after a read with no data.
	fake := newFakeStation(t, f5000Parts()...)
	fake.emptyAll, fake.pushAfterEmpty = true, true
	listenWait = time.Second
	defer func() { listenWait = 50 * time.Millisecond }()
	s, err := Dial(fake.addr(), fake.authKey(), nil, time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	s.SetPartWait(30 * time.Millisecond)
	got, err := s.Read(100 * time.Millisecond)
	if err != nil || len(got) == 0 {
		t.Fatalf("%v %v", got, err)
	}
	if !strings.Contains(s.Note(), "it sent 0x7777 ×1, 0x0014 ×") || !strings.Contains(s.Note(), "that the key opens), and the link stayed open") {
		t.Fatalf("note %q", s.Note())
	}

	// A station that closes the link while the hub waits.
	fake = newFakeStation(t, f5000Parts()...)
	fake.emptyAll, fake.closeAfterEmpty = true, true
	s, err = Dial(fake.addr(), fake.authKey(), nil, time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	if got, err := s.Read(100 * time.Millisecond); err != nil || len(got) != 0 {
		t.Fatalf("%v %v", got, err)
	}
	if !strings.Contains(s.Note(), "it sent nothing, and the station closed the link after 0 s") {
		t.Fatalf("note %q", s.Note())
	}

	if waitText(3*time.Minute) != "3 minutes" || waitText(90*time.Second) != "1m30s" {
		t.Fatal("wait text")
	}
	if fieldsNote(nil) != "empty" || fieldsNote([]field{{id: 1, kind: kindBool, b: true}, {id: 2, kind: kindBytes, bytes: []byte("ab")}}) != "1=true, 2=(2 bytes)" {
		t.Fatal("fields note")
	}
}
