package main

// The changes of a station: the AC outlets, the DC outlets and the speed
// of the AC charge. A change goes on the session of the station on the
// home network, between two reads (monitor.go). The hub then reads the
// station again: only a new value of the field tells that the change
// worked. pecron-monitor tells that an F5000LFP can take a write and not
// change (docs/known-pecron-api-quirks.md): the hub then tells
// "unchanged".

import (
	"errors"
	"time"
)

// The parts that a change can set, and the field of each. No other field
// can change: the hub writes nothing else.
var controlFields = map[string]string{
	"ac":     "ac_switch_hm",
	"dc":     "dc_switch_hm",
	"charge": "ac_charging_power_ios",
}

// The errors of a change, as codes for the app.
var (
	errNoPart     = errors.New("nopart")    // the station has no such field
	errBadValue   = errors.New("value")     // a value that the part does not take
	errOffline    = errors.New("offline")   // no session to the station in time
	errBusy       = errors.New("busy")      // too many changes wait
	errUnchanged  = errors.New("unchanged") // the station took it, but the field did not change
	errUnknown    = errors.New("unknown")   // the station did not tell the field again
	errNotWritten = errors.New("refused")   // the station refused it, or gave no result
)

// The waits of a change.
var (
	writeTimeout = 8 * time.Second
	checkWait    = time.Second
	checkReads   = 3
	jobWait      = 30 * time.Second
)

// Writer sets a field of a station (station.go).
type Writer interface {
	Write(id int, v any, timeout time.Duration) error
}

// job is one change for the session of a station.
type job struct {
	part  string
	value any // bool, or int
	done  chan error
}

// controlValue checks the value of a part: a bool for the outlets, and a
// speed from 0 to 100 % in steps of 10 for the charge (as the app of
// Pecron).
func controlValue(part string, on *bool, value *float64) (any, error) {
	switch part {
	case "ac", "dc":
		if on == nil {
			return nil, errBadValue
		}
		return *on, nil
	case "charge":
		if value == nil || *value < 0 || *value > 100 || float64(int(*value)) != *value || int(*value)%10 != 0 {
			return nil, errBadValue
		}
		return int(*value), nil
	}
	return nil, errNoPart
}

// fieldID gives the id of a field in the data model of the station, or 0.
func fieldID(n *Names, code string) int {
	if n != nil {
		for id, c := range n.Top {
			if c == code {
				return id
			}
		}
	}
	for id, c := range defaultTop {
		if c == code {
			return id
		}
	}
	return 0
}

// control asks the session of a station for a change, and waits for its
// end. The station must have told the field in a read: the hub changes
// no field that the station does not have.
func (h *Hub) control(key, part string, value any) error {
	code, ok := controlFields[part]
	if !ok {
		return errNoPart
	}
	h.mu.Lock()
	s, known := h.states[key]
	has := known && s.Fields != nil && s.Fields[code] != nil
	jobs := h.jobs[key]
	h.mu.Unlock()
	if !known {
		return errNoPart
	}
	if !has {
		if !s.Live {
			return errOffline
		}
		return errNoPart
	}
	j := job{part: part, value: value, done: make(chan error, 1)}
	select {
	case jobs <- j:
	default:
		return errBusy
	}
	select {
	case err := <-j.done:
		return err
	case <-time.After(jobWait):
		return errOffline
	}
}

// apply does a change on the session r, and reads the station again
// until the field has the new value. It tells if the session can go on.
func (h *Hub) apply(d DeviceConfig, r Reader, j job) bool {
	code := controlFields[j.part]
	w, ok := r.(Writer)
	id := fieldID(d.Names, code)
	if !ok || id == 0 {
		j.done <- errNoPart
		return true
	}
	// A station that tells a switch as a number (0 or 1) gets a number.
	value := j.value
	h.mu.Lock()
	_, number := h.states[d.DeviceKey].Fields[code].(float64)
	h.mu.Unlock()
	if b, ok := value.(bool); ok && number {
		value = 0
		if b {
			value = 1
		}
	}
	if err := w.Write(id, value, writeTimeout); err != nil {
		if errors.Is(err, errRefused) || errors.Is(err, errNoResult) {
			j.done <- errNotWritten
			return true
		}
		j.done <- errOffline
		return false // the link broke
	}
	told := false
	for n := 0; n < checkReads; n++ {
		time.Sleep(checkWait)
		fields, err := r.Read(readTimeout)
		if err != nil {
			j.done <- errUnknown
			return false
		}
		if len(fields) == 0 {
			continue
		}
		h.record(d.DeviceKey, fields, time.Now())
		v, ok := fields[code]
		if !ok {
			continue
		}
		told = true
		if same(v, j.value) {
			j.done <- nil
			return true
		}
	}
	if told {
		j.done <- errUnchanged
	} else {
		j.done <- errUnknown
	}
	return true
}

// same tells if a value of a read is the value of a change.
func same(read, want any) bool {
	switch w := want.(type) {
	case bool:
		switch r := read.(type) {
		case bool:
			return r == w
		case float64:
			return (r != 0) == w
		}
		return false
	case int:
		f, ok := read.(float64)
		return ok && f == float64(w)
	}
	return false
}
