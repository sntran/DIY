package main

// The rules of a person: the hub changes parts of a station when its
// conditions hold, for example the speed of the AC charge by the power
// out, as the screen Automation of an F5000LFP (If, Then). The station
// checks its own rules once a minute; the hub checks after each read. The person sets the rules in DIY (the command
// "rules", command.go). The hub keeps them in its config, and checks
// them after each read of the station, on the home network: a rule does
// not wait for a cloud.
//
// For each part of a station, the first rule that matches sets it. A
// rule can wait (For): its conditions must hold for that time first, so that a
// short change of the power does not make the part go up and down. A
// rule that sets a lower speed of the charge, or turns a part off, does
// not wait: it makes the load on the station less. After a change that
// did not work, the hub tries that part again only after failGap.

import (
	"errors"
	"slices"
	"time"
	_ "time/tzdata" // the time zones of the rules, also on a router with none
)

// Rule is one rule of a person, as the screen Automation of an F5000LFP
// shows it: if all its conditions hold, then all its tasks.
type Rule struct {
	ID   string `json:"id"`
	Key  string `json:"key"` // the device key of the station
	On   bool   `json:"on"`  // the rule works
	If   []Cond `json:"if"`
	Then []Task `json:"then"`
	For  int    `json:"for,omitempty"` // seconds that the conditions must hold
	// The time zone of the person (IANA), for a condition of time.
	TZ string `json:"tz,omitempty"`
}

// Cond is a condition: a number of ruleNumbers in a range, or a time of
// the day (When "time": At, "15:04", on Days, 0 for Sunday; no days for
// each day). A time holds for its minute.
type Cond struct {
	When string   `json:"when"`
	Min  *float64 `json:"min,omitempty"`
	Max  *float64 `json:"max,omitempty"`
	At   string   `json:"at,omitempty"`
	Days []int    `json:"days,omitempty"`
}

// Task is a change of a part: ac, dc (1 or 0), or charge (%).
type Task struct {
	Part  string  `json:"part"`
	Value float64 `json:"value"`
}

// The numbers that a condition can look at: the same as the page of the
// app (push.go).
var ruleNumbers = map[string][]string{
	"battery": {"battery_percentage", "host_packet_data_jdb.host_packet_electric_percentage"},
	"input":   {"total_input_power"},
	"output":  {"total_output_power"},
	"ac_out":  {"ac_data_output_hm.ac_output_power"},
	"dc_out":  {"dc_data_output_hm.dc_output_power"},
	"solar":   {"dc_data_input_hm.dc_input_power"},
	"grid":    {"ac_data_input_hm.ac_input_power", "ac_data_input_hm.ac_power"},
}

// The most rules, conditions and tasks, the longest wait of a rule, and
// the waits of the hub.
var (
	maxRules = 24
	maxParts = 4 // conditions, and tasks, of one rule
	maxFor   = 3600
	ruleGap  = 10 * time.Second // between two changes of a part by the rules
	failGap  = time.Minute      // after a change that did not work
)

var errRules = errors.New("rules")

// checkRules checks the rules of a command, for the stations of the hub.
func checkRules(rules []Rule, keys []string) error {
	if len(rules) > maxRules {
		return errRules
	}
	ids := map[string]bool{}
	for _, r := range rules {
		if r.ID == "" || len(r.ID) > 32 || ids[r.ID] || !slices.Contains(keys, r.Key) ||
			len(r.If) == 0 || len(r.If) > maxParts || len(r.Then) == 0 || len(r.Then) > maxParts ||
			r.For < 0 || r.For > maxFor {
			return errRules
		}
		if _, err := time.LoadLocation(r.TZ); err != nil {
			return errRules
		}
		ids[r.ID] = true
		for _, c := range r.If {
			if !c.valid() {
				return errRules
			}
		}
		parts := map[string]bool{}
		for _, t := range r.Then {
			if parts[t.Part] || t.check() != nil {
				return errRules
			}
			parts[t.Part] = true
		}
	}
	return nil
}

func (c Cond) valid() bool {
	if c.When == "time" {
		if _, err := time.Parse("15:04", c.At); err != nil || len(c.Days) > 7 || c.Min != nil || c.Max != nil {
			return false
		}
		for _, d := range c.Days {
			if d < 0 || d > 6 {
				return false
			}
		}
		return true
	}
	return ruleNumbers[c.When] != nil && c.At == "" && len(c.Days) == 0 && (c.Min != nil || c.Max != nil) &&
		(c.Min == nil || c.Max == nil || *c.Min < *c.Max)
}

func (t Task) check() error {
	var on *bool
	var value *float64
	if t.Part == "charge" {
		value = &t.Value
	} else if t.Value == 0 || t.Value == 1 {
		b := t.Value == 1
		on = &b
	}
	_, err := controlValue(t.Part, on, value)
	return err
}

// matches tells if all the conditions of a rule hold, with the fields of
// the station, at a time.
func (r Rule) matches(fields map[string]any, now time.Time) bool {
	loc, err := time.LoadLocation(r.TZ)
	if err != nil {
		return false
	}
	for _, c := range r.If {
		if c.When == "time" {
			t := now.In(loc)
			if t.Format("15:04") != c.At || (len(c.Days) > 0 && !slices.Contains(c.Days, int(t.Weekday()))) {
				return false
			}
			continue
		}
		n := number(fields, ruleNumbers[c.When]...)
		if n == nil || (c.Min != nil && *n < *c.Min) || (c.Max != nil && *n >= *c.Max) {
			return false
		}
	}
	return true
}

// value gives the value of a task, as a change takes it.
func (t Task) value() any {
	if t.Part == "charge" {
		return int(t.Value)
	}
	return t.Value == 1
}

// less tells if a value of a part makes the load on the station less: a
// lower speed of the charge, or a part that goes off.
func less(want, now any) bool {
	switch w := want.(type) {
	case int:
		n, ok := now.(float64)
		return ok && float64(w) < n
	case bool:
		return !w
	}
	return false
}

// RuleState is what the hub tells about a rule: when it last matched, and
// the end of its last change.
type RuleState struct {
	ID      string `json:"id"`
	Active  bool   `json:"active"`            // it sets its part now
	Changed int64  `json:"changed,omitempty"` // Unix milliseconds of its last change
	Error   string `json:"error,omitempty"`   // of its last change
}

// ruleBook keeps the rules and their states. The watchers read it.
type ruleBook struct {
	rules  []Rule
	since  map[string]time.Time // the start of the match of each rule
	states map[string]*RuleState
	last   map[string]time.Time // the last change of each part (key/part)
	failed map[string]time.Time // the last change that did not work
}

func newRuleBook(rules []Rule) *ruleBook {
	return &ruleBook{rules: slices.Clone(rules), since: map[string]time.Time{}, states: map[string]*RuleState{},
		last: map[string]time.Time{}, failed: map[string]time.Time{}}
}

// setRules gives the hub new rules. The states of the rules that stay,
// stay.
func (h *Hub) setRules(rules []Rule) {
	h.mu.Lock()
	defer h.mu.Unlock()
	old := h.book
	h.book = newRuleBook(rules)
	if old != nil {
		for _, r := range rules {
			if s, ok := old.states[r.ID]; ok {
				h.book.states[r.ID] = s
			}
		}
		h.book.last, h.book.failed = old.last, old.failed
	}
}

// ruleStates gives the states of the rules, in the order of the rules.
func (h *Hub) ruleStates() []RuleState {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.book == nil {
		return nil
	}
	out := []RuleState{}
	for _, r := range h.book.rules {
		s := RuleState{ID: r.ID}
		if st := h.book.states[r.ID]; st != nil {
			s = *st
		}
		out = append(out, s)
	}
	return out
}

// change is a change that the rules ask for.
type change struct {
	rule  string
	part  string
	value any
}

// due gives the changes that the rules of a station ask for now, with
// the fields of its last read. For each part, the first rule that matches
// sets it.
func (h *Hub) due(key string, now time.Time) []change {
	h.mu.Lock()
	defer h.mu.Unlock()
	b := h.book
	s := h.states[key]
	if b == nil || s == nil || s.Fields == nil {
		return nil
	}
	var out []change
	done := map[string]bool{}
	for _, r := range b.rules {
		st := b.states[r.ID]
		if st == nil {
			st = &RuleState{ID: r.ID}
			b.states[r.ID] = st
		}
		st.Active = false
		if r.Key != key || !r.On || !r.matches(s.Fields, now) {
			delete(b.since, r.ID)
			continue
		}
		if _, ok := b.since[r.ID]; !ok {
			b.since[r.ID] = now
		}
		held := now.Sub(b.since[r.ID]) >= time.Duration(r.For)*time.Second
		for _, t := range r.Then {
			if done[t.Part] {
				continue // a rule before it sets the part
			}
			current := s.Fields[controlFields[t.Part]]
			want := t.value()
			if current == nil {
				continue // the station does not tell the part
			}
			if !less(want, current) && !held {
				continue // its conditions must hold for longer
			}
			done[t.Part] = true
			st.Active = true
			if same(current, want) {
				continue
			}
			at := key + "/" + t.Part
			if now.Sub(b.failed[at]) < failGap || (now.Sub(b.last[at]) < ruleGap && !less(want, current)) {
				continue
			}
			b.last[at] = now
			out = append(out, change{rule: r.ID, part: t.Part, value: want})
		}
	}
	return out
}

// ruled keeps the end of a change of a rule.
func (h *Hub) ruled(key string, c change, err error, now time.Time) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.book == nil {
		return
	}
	st := h.book.states[c.rule]
	if st == nil {
		return
	}
	st.Changed, st.Error = now.UnixMilli(), ""
	if err != nil {
		st.Error = err.Error()
		h.book.failed[key+"/"+c.part] = now
	}
}

// runRules does the changes of the rules of a station on its session. It
// tells if the session can go on.
func (h *Hub) runRules(d DeviceConfig, r Reader) bool {
	for _, c := range h.due(d.DeviceKey, time.Now()) {
		j := job{part: c.part, value: c.value, done: make(chan error, 1)}
		goOn := h.apply(d, r, j)
		h.ruled(d.DeviceKey, c, <-j.done, time.Now())
		if !goOn {
			return false
		}
	}
	return true
}
