package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestSign(t *testing.T) {
	for text, want := range map[string]bool{
		"The device left the Wi-Fi.":                                    true,
		"The device joined the Wi-Fi again (its time on the Wi-Fi…":     true,
		`The address changed from "a" to "b".`:                          true,
		"The connection tcp 1.2.3.4:8883 from 5 carries no data for 3m": true,
		"The connection tcp 1.2.3.4:8883 from 5 carries data again.":    false,
		"The connection something else.":                                false,
		"A new connection: tcp 1.2.3.4:443 from 6.":                     false,
		"The device joined the Wi-Fi.":                                  false,
	} {
		if sign(text) != want {
			t.Errorf("%q: %v", text, !want)
		}
	}
}

func TestRotateAndNames(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "watch-k.jsonl")
	for i := 0; i < 5; i++ {
		os.WriteFile(path, []byte{byte('a' + i)}, 0o600)
		rotate(path, 3)
	}
	for i, want := range map[int]string{1: "e", 2: "d", 3: "c"} {
		got, _ := os.ReadFile(path + "." + string(rune('0'+i)))
		if string(got) != want {
			t.Errorf("%d: %q", i, got)
		}
	}
	if _, err := os.Stat(path + ".4"); err == nil {
		t.Error("kept a fourth file")
	}
	for name, want := range map[string]bool{
		"watch-k.jsonl":                           true,
		"watch-k.jsonl.12":                        true,
		"watch-k.jsonl.x":                         false,
		"events-k.jsonl":                          true,
		"events-k.jsonl.1":                        true,
		"capture-k-000001.pcap":                   true,
		"capture-k-000001.pcap.1":                 false,
		"kept-20261222-150405-k-capture-k-1.pcap": true,
		"kept-20261222-150405-k-why.json":         true,
		"kept-20261222-150405-k-other.txt":        false,
		"kept-2026-150405-k-why.json":             false,
		"kept-20261222-150405":                    false,
		"kept-20261222-150405-k-../x.pcap":        false,
		"other.txt":                               false,
	} {
		if watchFileName(name) != want {
			t.Errorf("%s: %v", name, !want)
		}
	}
}

func TestKeep(t *testing.T) {
	dir := t.TempDir()
	key := "b8d08f98c9db"
	now := time.Now()
	os.WriteFile(filepath.Join(dir, "capture-"+key+"-000001.pcap"), []byte("old"), 0o600)
	old := now.Add(-3 * time.Hour)
	os.Chtimes(filepath.Join(dir, "capture-"+key+"-000001.pcap"), old, old)
	for _, n := range []string{"000002", "000003", "000004", "000005"} {
		os.WriteFile(filepath.Join(dir, "capture-"+key+"-"+n+".pcap"), []byte("new"+n), 0o600)
	}
	os.WriteFile(filepath.Join(dir, "watch-"+key+".jsonl"), []byte("{}\n"), 0o600)
	os.WriteFile(filepath.Join(dir, "watch-"+key+".jsonl.1"), []byte("{}\n"), 0o600)

	w := newWatcher(WatchConfig{Key: key}, filepath.Join(dir, "none"), dir, now)
	sign := Event{T: now.Add(-keepAfter - time.Minute).UnixMilli(), Text: "The device left the Wi-Fi."}
	w.mu.Lock()
	w.mark([]Event{{T: sign.T, Text: "A new connection: x."}, sign})
	w.mark([]Event{{T: now.UnixMilli(), Text: "The device left the Wi-Fi."}}) // one moment waits
	w.mu.Unlock()
	w.writeEvents([]Event{sign})
	w.keepDue(now.Add(-keepAfter*2), false) // not yet
	if w.pending == nil || len(w.state.Kept) != 0 {
		t.Fatal("kept too soon")
	}
	w.keepDue(now, false)
	if w.pending != nil || len(w.state.Kept) != 1 {
		t.Fatalf("%+v", w.state.Kept)
	}
	k := w.state.Kept[0]
	// 3 recent captures, the samples, their older file, the events.
	if k.Files != 6 || k.Why != sign.Text || k.T != sign.T {
		t.Fatalf("%+v", k)
	}
	prefix := keptPrefix(key, sign.T)
	if _, err := os.Stat(filepath.Join(dir, prefix+"capture-"+key+"-000001.pcap")); err == nil {
		t.Error("kept an old capture")
	}
	if b, _ := os.ReadFile(filepath.Join(dir, prefix+"capture-"+key+"-000005.pcap")); string(b) != "new000005" {
		t.Errorf("%q", b)
	}
	if !watchFileName(prefix + "why.json") {
		t.Error(prefix)
	}

	// A new watcher reads the moments and the last events back.
	w2 := newWatcher(WatchConfig{Key: key}, filepath.Join(dir, "none"), dir, now)
	if len(w2.state.Kept) != 1 || w2.state.Kept[0].T != sign.T || len(w2.state.Events) != 1 {
		t.Fatalf("%+v %+v", w2.state.Kept, w2.state.Events)
	}
	if s := w2.snapshot(); len(s.Kept) != 1 {
		t.Fatalf("%+v", s)
	}

	// The oldest moments go after keptMax.
	defer func(n int) { keptMax = n }(keptMax)
	keptMax = 2
	for i := 1; i <= 3; i++ {
		if _, ok := keepMoment(dir, key, Kept{T: sign.T + int64(i)*1000, Why: "x"}); !ok {
			t.Fatal("not kept")
		}
	}
	if m := keptMoments(dir, key); len(m) != 2 || !strings.HasSuffix(m[1], time.UnixMilli(sign.T+3000).UTC().Format("150405")) {
		t.Fatalf("%v", m)
	}
	if got := readKept(dir, key); len(got) != 2 {
		t.Fatalf("%+v", got)
	}
	if len(readKept(dir, "other")) != 0 {
		t.Error("another key")
	}

	// No folder, no free space, or nothing to copy: nothing kept.
	if _, ok := keepMoment("", key, Kept{}); ok {
		t.Error("no folder")
	}
	if _, ok := keepMoment(t.TempDir(), key, Kept{T: now.UnixMilli()}); ok {
		t.Error("nothing to copy")
	}
	defer func(f int64) { keepFree = f }(keepFree)
	keepFree = 1 << 62
	if free := freeSpace(dir); free >= 0 {
		if _, ok := keepMoment(dir, key, Kept{T: now.UnixMilli()}); ok {
			t.Error("no free space")
		}
	}
	if len(lastEvents("", key, 5)) != 0 || len(lastEvents(t.TempDir(), key, 5)) != 0 {
		t.Error("events from nothing")
	}
}

func TestKeepOnStop(t *testing.T) {
	dir := t.TempDir()
	key := "b8d08f98c9db"
	os.WriteFile(filepath.Join(dir, "watch-"+key+".jsonl"), []byte("{}\n"), 0o600)
	w := newWatcher(WatchConfig{Key: key}, filepath.Join(dir, "none"), dir, time.Now())
	w.pending = &Kept{T: time.Now().UnixMilli(), Why: "The device left the Wi-Fi."}
	w.keepDue(time.Now(), true)
	if len(w.state.Kept) != 1 {
		t.Fatalf("%+v", w.state.Kept)
	}
}
