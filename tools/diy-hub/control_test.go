package main

import (
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestWritePayload(t *testing.T) {
	on, _ := writePayload(40, true)
	off, _ := writePayload(38, false)
	if string(on) != string(boolField(40, true)) || string(off) != string(boolField(38, false)) {
		t.Fatalf("%x %x", on, off)
	}
	n, _ := writePayload(50, 30)
	if f := parseFields(n); len(f) != 1 || f[0].id != 50 || f[0].num != 30 {
		t.Fatalf("%x %+v", n, f)
	}
	if f := parseFields(append(tagOf(9, 2), encodeNumber(-300)...)); f[0].num != -300 {
		t.Fatalf("%+v", f)
	}
	if f := parseFields(append(tagOf(9, 2), encodeNumber(0)...)); f[0].num != 0 {
		t.Fatalf("%+v", f)
	}
	if _, err := writePayload(1, "x"); err == nil {
		t.Fatal("a text")
	}
	if !writeResultOK(numberField(1, 0, 0)) || writeResultOK(numberField(1, 1, 0)) ||
		writeResultOK(numberField(2, 0, 0)) || writeResultOK([]byte{1}) ||
		writeResultOK(append(numberField(1, 0, 0), 0)) {
		t.Fatal("results")
	}
}

func TestControlValue(t *testing.T) {
	yes, ten, half, big, odd := true, 10.0, 10.5, 110.0, 15.0
	if v, err := controlValue("ac", &yes, nil); v != true || err != nil {
		t.Fatal(v, err)
	}
	if v, err := controlValue("charge", nil, &ten); v != 10 || err != nil {
		t.Fatal(v, err)
	}
	for _, c := range []struct {
		part  string
		on    *bool
		value *float64
		err   error
	}{{"dc", nil, &ten, errBadValue}, {"charge", nil, nil, errBadValue}, {"charge", nil, &half, errBadValue},
		{"charge", nil, &big, errBadValue}, {"charge", nil, &odd, errBadValue}, {"ups", &yes, nil, errNoPart}} {
		if _, err := controlValue(c.part, c.on, c.value); err != c.err {
			t.Fatalf("%+v: %v", c, err)
		}
	}
	if fieldID(nil, "ac_switch_hm") != 40 || fieldID(&Names{Top: map[int]string{70: "ac_switch_hm"}}, "ac_switch_hm") != 70 ||
		fieldID(nil, "nothing") != 0 {
		t.Fatal("ids")
	}
	if !same(1.0, true) || same(0.0, true) || same("on", true) || !same(30.0, 30) || same(true, 30) || same(1.0, "x") {
		t.Fatal("same")
	}
}

func TestSessionWrite(t *testing.T) {
	fake := newFakeStation(t, f5000Parts()...)
	s, err := Dial(fake.addr(), fake.authKey(), nil, time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	// An encrypted result, then a plain one.
	if err := s.Write(40, false, time.Second); err != nil {
		t.Fatal(err)
	}
	fake.mu.Lock()
	written := string(fake.written)
	fake.plainRes = true
	fake.mu.Unlock()
	if written != string(boolField(40, false)) {
		t.Fatalf("%x", written)
	}
	if err := s.Write(50, 20, time.Second); err != nil {
		t.Fatal(err)
	}
	fake.mu.Lock()
	fake.onWrite = "refuse"
	fake.mu.Unlock()
	if err := s.Write(40, true, time.Second); err != errRefused {
		t.Fatal(err)
	}
	fake.mu.Lock()
	fake.plainRes = false
	fake.mu.Unlock()
	if err := s.Write(40, true, time.Second); err != errRefused {
		t.Fatal(err)
	}
	fake.mu.Lock()
	fake.onWrite = "silent"
	fake.mu.Unlock()
	if err := s.Write(40, true, 200*time.Millisecond); err != errNoResult {
		t.Fatal(err)
	}
	if err := s.Write(40, "x", time.Second); err == nil {
		t.Fatal("a text")
	}
	s.Close()
	if err := s.Write(40, true, time.Second); err == nil {
		t.Fatal("a closed link")
	}
}

// A running app with the fake F5000 and the code of the config.
func controlApp(t *testing.T, fake *fakeStation, names *Names) (*app, *Keys) {
	t.Helper()
	for _, v := range []*time.Duration{&readTimeout, &minInterval, &checkWait, &jobWait, &writeTimeout} {
		p, d := v, *v
		t.Cleanup(func() { *p = d })
	}
	readTimeout, minInterval, checkWait, jobWait, writeTimeout = 300*time.Millisecond, 10*time.Millisecond,
		20*time.Millisecond, 2*time.Second, 300*time.Millisecond
	code, _ := NewCode()
	k, _ := KeysOf(code)
	cfg := &Config{Interval: 0.05, Leases: "/nonexistent", Code: code, Site: "http://127.0.0.1:1", Devices: []DeviceConfig{
		{Name: "F5000LFP", Model: "F5000LFP", DeviceKey: "5037CD3A3B91", AuthKey: fake.authKey(), IP: "127.0.0.1", Names: names},
	}}
	a := newApp(filepath.Join(t.TempDir(), "c.json"))
	a.dial = func(addr, key string, n *Names, timeout time.Duration) (Reader, error) {
		s, err := Dial(fake.addr(), key, n, timeout)
		if err != nil {
			return nil, err
		}
		s.SetPartWait(50 * time.Millisecond)
		return s, nil
	}
	if err := a.start(cfg); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(a.closeAndWait)
	waitFor(t, func() bool {
		st := a.hub.stations(time.Now())
		return st[0].Online && st[0].AC != nil
	})
	return a, k
}

func waitFor(t *testing.T, ok func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for !ok() {
		if time.Now().After(deadline) {
			t.Fatal("no end")
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func controlOf(a *app, id string) Control {
	list, _ := a.info()["controls"].([]Control)
	for _, c := range list {
		if c.ID == id {
			return c
		}
	}
	return Control{}
}

func ended(a *app, id string) func() bool {
	return func() bool { s := controlOf(a, id).State; return s == "done" || s == "failed" }
}

func TestControlCommands(t *testing.T) {
	fake := newFakeStation(t, append([][]byte{join(f5000Parts()[0], numberField(50, 30, 0))}, f5000Parts()[1:]...)...)
	a, k := controlApp(t, fake, nil)
	st := a.hub.stations(time.Now())[0]
	if *st.AC != "on" || *st.DC != "off" || *st.Charge != 30 {
		t.Fatalf("%+v", st)
	}

	// The DC outlets on, and the charge at 20 %.
	a.commands(k, []string{
		sealed(t, k, map[string]any{"cmd": "control", "id": "x1", "keys": []string{"5037CD3A3B91"}, "part": "dc", "on": true}),
		sealed(t, k, map[string]any{"cmd": "control", "id": "x2", "keys": []string{"5037CD3A3B91"}, "part": "charge", "value": 20}),
	})
	waitFor(t, ended(a, "x1"))
	waitFor(t, ended(a, "x2"))
	if c := controlOf(a, "x1"); c.State != "done" || c.Key != "5037CD3A3B91" || c.Part != "dc" {
		t.Fatalf("%+v", c)
	}
	if c := controlOf(a, "x2"); c.State != "done" {
		t.Fatalf("%+v", c)
	}
	st = a.hub.stations(time.Now())[0]
	if *st.DC != "on" || *st.Charge != 20 {
		t.Fatalf("%+v", st)
	}

	// A station that takes the change and does not change.
	fake.mu.Lock()
	fake.onWrite = "ignore"
	fake.mu.Unlock()
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "control", "id": "x3", "keys": []string{"5037CD3A3B91"}, "part": "ac", "on": false})})
	waitFor(t, ended(a, "x3"))
	if c := controlOf(a, "x3"); c.Error != "unchanged" {
		t.Fatalf("%+v", c)
	}
	// A station that refuses it.
	fake.mu.Lock()
	fake.onWrite = "refuse"
	fake.mu.Unlock()
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "control", "id": "x4", "keys": []string{"5037CD3A3B91"}, "part": "ac", "on": false})})
	waitFor(t, ended(a, "x4"))
	if c := controlOf(a, "x4"); c.Error != "refused" {
		t.Fatalf("%+v", c)
	}

	// Commands that the hub does not do.
	a.commands(k, []string{
		sealed(t, k, map[string]any{"cmd": "control", "id": "x5", "keys": []string{"5037CD3A3B91"}, "part": "charge", "value": 15}),
		sealed(t, k, map[string]any{"cmd": "control", "id": "x6", "part": "ac", "on": true}),
		sealed(t, k, map[string]any{"cmd": "control", "id": "x7", "keys": []string{"AABBCCDDEEFF"}, "part": "ac", "on": true}),
	})
	waitFor(t, ended(a, "x7"))
	if controlOf(a, "x5").Error != "value" || controlOf(a, "x6").Error != "nopart" || controlOf(a, "x7").Error != "nopart" {
		t.Fatalf("%v", a.info()["controls"])
	}
	if a.hub.control("5037CD3A3B91", "ups", true) != errNoPart {
		t.Fatal("ups")
	}
	// The hub tells at most maxControls changes.
	for i := 0; i < maxControls+2; i++ {
		a.control(Control{ID: strings.Repeat("y", i+1)})
	}
	if list := a.info()["controls"].([]Control); len(list) != maxControls || list[0].ID != "yyy" {
		t.Fatalf("%d %v", len(list), list[0])
	}
}

func TestControlFailures(t *testing.T) {
	// A station with no field of the DC outlets, and a switch as a number.
	first := join(numberField(1, 44, 0), numberField(40, 1, 0))
	fake := newFakeStation(t, first)
	a, _ := controlApp(t, fake, &Names{Top: map[int]string{40: "ac_switch_hm"}})
	if err := a.hub.control("5037CD3A3B91", "dc", true); err != errNoPart {
		t.Fatal(err)
	}
	if err := a.hub.control("5037CD3A3B91", "ac", false); err != nil {
		t.Fatal(err)
	}
	fake.mu.Lock()
	w := fake.written
	fake.mu.Unlock()
	if f := parseFields(w); f[0].kind != kindNumber || f[0].num != 0 {
		t.Fatalf("%x", w)
	}
	if *a.hub.stations(time.Now())[0].AC != "off" {
		t.Fatal("off")
	}

	// A station with no result: the hub tells "refused".
	fake.mu.Lock()
	fake.onWrite = "silent"
	fake.mu.Unlock()
	if err := a.hub.control("5037CD3A3B91", "ac", true); err != errNotWritten {
		t.Fatal(err)
	}

	// Too many changes wait, and none ends: a station that does not read.
	h := newHub([]DeviceConfig{{DeviceKey: "K"}})
	h.states["K"].Fields = map[string]any{"ac_switch_hm": true}
	h.states["K"].Live = true
	for i := 0; i < cap(h.jobs["K"]); i++ {
		h.jobs["K"] <- job{}
	}
	if err := h.control("K", "ac", false); err != errBusy {
		t.Fatal(err)
	}
	<-h.jobs["K"]
	if err := h.control("K", "ac", false); err != errOffline {
		t.Fatal(err)
	}
	// A station with no data yet.
	h.states["K"].Fields, h.states["K"].Live = nil, false
	if err := h.control("K", "ac", false); err != errOffline {
		t.Fatal(err)
	}
	h.states["K"].Live = true
	if err := h.control("K", "ac", false); err != errNoPart {
		t.Fatal(err)
	}
}

// A reader that cannot write, and a reader whose link breaks.
type plainReader struct{ fields map[string]any }

func (p plainReader) Read(time.Duration) (map[string]any, error) { return p.fields, nil }
func (p plainReader) Close() error                               { return nil }

type brokenWriter struct {
	plainReader
	writeErr, readErr error
	empty             bool
}

func (b brokenWriter) Write(int, any, time.Duration) error { return b.writeErr }
func (b brokenWriter) Read(time.Duration) (map[string]any, error) {
	if b.empty {
		return map[string]any{}, b.readErr
	}
	return b.fields, b.readErr
}

func TestApply(t *testing.T) {
	defer func(d time.Duration) { checkWait = d }(checkWait)
	checkWait = time.Millisecond
	h := newHub([]DeviceConfig{{DeviceKey: "K"}})
	d := DeviceConfig{DeviceKey: "K"}
	run := func(r Reader) (bool, error) {
		j := job{part: "ac", value: true, done: make(chan error, 1)}
		goOn := h.apply(d, r, j)
		return goOn, <-j.done
	}
	if ok, err := run(plainReader{}); !ok || err != errNoPart {
		t.Fatal(ok, err)
	}
	if ok, err := run(brokenWriter{writeErr: errOffline}); ok || err != errOffline {
		t.Fatal(ok, err)
	}
	if ok, err := run(brokenWriter{readErr: errOffline}); ok || err != errUnknown {
		t.Fatal(ok, err)
	}
	if ok, err := run(brokenWriter{empty: true}); !ok || err != errUnknown {
		t.Fatal(ok, err)
	}
	if ok, err := run(brokenWriter{plainReader: plainReader{map[string]any{"battery_percentage": 3.0}}}); !ok || err != errUnknown {
		t.Fatal(ok, err)
	}
	if onOff("on") != nil {
		t.Fatal("a text")
	}
}
