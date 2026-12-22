package main

// The records that the watch keeps (docs/design.md, "The home hub").
// Nobody looks at the watch all the time. So the hub keeps its records
// on the storage of the router, and they stay after a restart of the hub
// or of the router:
//
//   - the samples: the file of the watch and watchKeep older files;
//   - the events: a small file of each change, kept for a long time;
//   - the moments: when the watch sees a sign of a stuck link (the
//     device leaves the Wi-Fi or joins it again, its address changes,
//     a connection carries no data), it waits keepAfter, and then it
//     copies the records of keepBefore before the sign to keepAfter after
//     it. The rotation of the files does not remove these copies. The hub
//     keeps keptMax moments, and it keeps none when the storage has less
//     than keepFree bytes free.

import (
	"bufio"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
)

var (
	// The number of older files of samples.
	watchKeep = 14
	// The biggest file of events. The watch keeps it and one older file.
	eventsFileMax int64 = 2 << 20
	// The time before and after a sign that a moment keeps.
	keepBefore = time.Hour
	keepAfter  = 30 * time.Minute
	// The most moments, and the most captures in one moment.
	keptMax         = 20
	keptMaxCaptures = 3
	// The hub keeps no moment when the storage has less free bytes.
	keepFree int64 = 512 << 20
	// The first words of the events that are signs of a stuck link.
	keepSigns = []string{
		"The device left the Wi-Fi.",
		"The device joined the Wi-Fi again",
		"The address changed",
		"The connection ",
	}
)

// Kept is one moment that the watch kept.
type Kept struct {
	T     int64  `json:"t"` // the time of the sign, Unix milliseconds
	Why   string `json:"why"`
	Files int    `json:"files"`
	Bytes int64  `json:"bytes"`
}

// sign tells if an event is a sign of a stuck link. A connection that
// carries data again is not a sign.
func sign(text string) bool {
	if strings.HasSuffix(text, "carries data again.") {
		return false
	}
	for _, s := range keepSigns {
		if strings.HasPrefix(text, s) {
			if s == "The connection " && !strings.Contains(text, "carries no data") {
				return false
			}
			return true
		}
	}
	return false
}

// rotate moves path to path.1, path.1 to path.2, and so on. It removes
// the file after path.keep.
func rotate(path string, keep int) {
	os.Remove(path + "." + strconv.Itoa(keep))
	for i := keep - 1; i >= 1; i-- {
		os.Rename(path+"."+strconv.Itoa(i), path+"."+strconv.Itoa(i+1))
	}
	os.Rename(path, path+".1")
}

// appendLine adds a line of JSON to a file, and rotates the file when it
// is bigger than max.
func appendLine(path string, v any, max int64, keep int) {
	if info, err := os.Stat(path); err == nil && info.Size() > max {
		rotate(path, keep)
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600)
	if err != nil {
		return
	}
	defer f.Close()
	data, _ := json.Marshal(v)
	f.Write(append(data, '\n'))
}

func eventsPath(dir, key string) string { return filepath.Join(dir, "events-"+key+".jsonl") }

// writeEvents adds the events to the file of the events.
func (w *watcher) writeEvents(events []Event) {
	if w.dir == "" || len(events) == 0 || os.MkdirAll(w.dir, 0o700) != nil {
		return
	}
	path := eventsPath(w.dir, w.state.Key)
	for _, e := range events {
		appendLine(path, e, eventsFileMax, 1)
	}
}

// lastEvents reads the last n events of the files of the events.
func lastEvents(dir, key string, n int) []Event {
	if dir == "" {
		return []Event{}
	}
	path := eventsPath(dir, key)
	var out []Event
	for _, p := range []string{path + ".1", path} {
		f, err := os.Open(p)
		if err != nil {
			continue
		}
		sc := bufio.NewScanner(f)
		for sc.Scan() {
			var e Event
			if json.Unmarshal(sc.Bytes(), &e) == nil && e.Text != "" {
				out = append(out, e)
			}
		}
		f.Close()
	}
	if len(out) > n {
		out = out[len(out)-n:]
	}
	if out == nil {
		out = []Event{}
	}
	return out
}

// mark starts a moment at a sign, when no moment waits (w.mu is locked).
func (w *watcher) mark(events []Event) {
	if w.pending != nil {
		return
	}
	for _, e := range events {
		if sign(e.Text) {
			w.pending = &Kept{T: e.T, Why: e.Text}
			return
		}
	}
}

// keepDue keeps the moment that waits, when its time came or when force
// is true.
func (w *watcher) keepDue(now time.Time, force bool) {
	w.mu.Lock()
	p := w.pending
	if p == nil || (!force && now.Before(time.UnixMilli(p.T).Add(keepAfter))) {
		w.mu.Unlock()
		return
	}
	w.pending = nil
	w.mu.Unlock()
	k, ok := keepMoment(w.dir, w.state.Key, *p)
	if !ok {
		return
	}
	w.mu.Lock()
	w.state.Kept = append(w.state.Kept, k)
	if n := len(w.state.Kept); n > keptMax {
		w.state.Kept = w.state.Kept[n-keptMax:]
	}
	w.mu.Unlock()
}

// keptPrefix gives the first part of the names of the files of a moment.
func keptPrefix(key string, t int64) string {
	return "kept-" + time.UnixMilli(t).UTC().Format("20060102-150405") + "-" + key + "-"
}

// keepMoment copies the records of a moment, and removes the oldest
// moments after keptMax.
func keepMoment(dir, key string, k Kept) (Kept, bool) {
	if dir == "" {
		return k, false
	}
	if free := freeSpace(dir); free >= 0 && free < keepFree {
		return k, false
	}
	from := time.UnixMilli(k.T).Add(-keepBefore)
	var names []string
	caps := captureList(dir, key)
	var recent []string
	for _, c := range caps {
		if info, err := os.Stat(filepath.Join(dir, c.name)); err == nil && !info.ModTime().Before(from) {
			recent = append(recent, c.name)
		}
	}
	if len(recent) > keptMaxCaptures {
		recent = recent[len(recent)-keptMaxCaptures:]
	}
	names = append(names, recent...)
	sample := "watch-" + key + ".jsonl"
	if info, err := os.Stat(filepath.Join(dir, sample)); err == nil && info.ModTime().After(from) {
		names = append(names, sample)
	}
	if info, err := os.Stat(filepath.Join(dir, sample+".1")); err == nil && info.ModTime().After(from) {
		names = append(names, sample+".1")
	}
	names = append(names, filepath.Base(eventsPath(dir, key)))
	prefix := keptPrefix(key, k.T)
	for _, name := range names {
		n, err := copyFile(filepath.Join(dir, name), filepath.Join(dir, prefix+name))
		if err == nil {
			k.Files++
			k.Bytes += n
		}
	}
	if k.Files == 0 {
		return k, false
	}
	appendLine(filepath.Join(dir, prefix+"why.json"), k, 1<<20, 1)
	pruneKept(dir, key)
	return k, true
}

func copyFile(from, to string) (int64, error) {
	in, err := os.Open(from)
	if err != nil {
		return 0, err
	}
	defer in.Close()
	out, err := os.OpenFile(to, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		return 0, err
	}
	n, err := io.Copy(out, in)
	if cerr := out.Close(); err == nil {
		err = cerr
	}
	return n, err
}

// keptMoments gives the moments of a key in the folder, oldest first, by
// the first part of their names.
func keptMoments(dir, key string) []string {
	entries, _ := os.ReadDir(dir)
	seen := map[string]bool{}
	var out []string
	for _, e := range entries {
		name := e.Name()
		if !strings.HasPrefix(name, "kept-") {
			continue
		}
		rest := strings.TrimPrefix(name, "kept-")
		if len(rest) < 16 || !strings.HasPrefix(rest[15:], "-"+key+"-") {
			continue
		}
		stamp := rest[:15]
		if !seen[stamp] {
			seen[stamp] = true
			out = append(out, stamp)
		}
	}
	sort.Strings(out)
	return out
}

// readKept reads the moments of a key that the folder has, oldest first.
func readKept(dir, key string) []Kept {
	out := []Kept{}
	for _, stamp := range keptMoments(dir, key) {
		data, err := os.ReadFile(filepath.Join(dir, fmt.Sprintf("kept-%s-%s-why.json", stamp, key)))
		if err != nil {
			continue
		}
		var k Kept
		if json.Unmarshal([]byte(strings.TrimSpace(string(data))), &k) == nil {
			out = append(out, k)
		}
	}
	if len(out) > keptMax {
		out = out[len(out)-keptMax:]
	}
	return out
}

// pruneKept removes the oldest moments of a key after keptMax.
func pruneKept(dir, key string) {
	moments := keptMoments(dir, key)
	if len(moments) <= keptMax {
		return
	}
	old := map[string]bool{}
	for _, s := range moments[:len(moments)-keptMax] {
		old[s] = true
	}
	entries, _ := os.ReadDir(dir)
	for _, e := range entries {
		name := e.Name()
		if strings.HasPrefix(name, "kept-") && len(name) > 20 && old[name[5:20]] &&
			strings.HasPrefix(name[20:], "-"+key+"-") {
			os.Remove(filepath.Join(dir, name))
		}
	}
}
