package main

import (
	"encoding/json"
	"os"
	"slices"
	"testing"
	"time"
)

func num(v float64) *float64 { return &v }

// rule makes a rule with one condition of a number and one task.
func rule(id, key string, on bool, when string, min, max *float64, wait int, part string, value float64) Rule {
	return Rule{ID: id, Key: key, On: on, If: []Cond{{When: when, Min: min, Max: max}},
		Then: []Task{{Part: part, Value: value}}, For: wait}
}

// The rules of the charge by the power out, as the rules of the station of
// the person (four ranges).
func chargeRules(key string) []Rule {
	return []Rule{
		rule("r1", key, true, "output", nil, num(1300), 30, "charge", 30),
		rule("r2", key, true, "output", num(1300), num(2000), 30, "charge", 20),
		rule("r3", key, true, "output", num(2000), num(2800), 30, "charge", 10),
		rule("r4", key, true, "output", num(2800), nil, 0, "charge", 0),
	}
}

func TestCheckRules(t *testing.T) {
	keys := []string{"K"}
	if checkRules(chargeRules("K"), keys) != nil {
		t.Fatal("good rules")
	}
	good := Rule{ID: "a", Key: "K", TZ: "America/Chicago",
		If:   []Cond{{When: "battery", Max: num(10)}, {When: "time", At: "21:00", Days: []int{0, 6}}},
		Then: []Task{{Part: "ac", Value: 0}, {Part: "charge", Value: 30}}}
	if checkRules([]Rule{good}, keys) != nil {
		t.Fatal("good rule")
	}
	bad := func(change func(*Rule)) Rule {
		r := good
		r.If = slices.Clone(good.If)
		r.Then = slices.Clone(good.Then)
		change(&r)
		return r
	}
	for i, r := range []Rule{
		bad(func(r *Rule) { r.ID = "" }), bad(func(r *Rule) { r.Key = "X" }), bad(func(r *Rule) { r.If[0].When = "x" }),
		bad(func(r *Rule) { r.If[0].Max = nil }), bad(func(r *Rule) { r.If[0].Min = num(20) }),
		bad(func(r *Rule) { r.If[0].At = "21:00" }), bad(func(r *Rule) { r.For = -1 }),
		bad(func(r *Rule) { r.For = maxFor + 1 }), bad(func(r *Rule) { r.Then[0].Value = 2 }),
		bad(func(r *Rule) { r.Then[1].Value = 15 }), bad(func(r *Rule) { r.Then[0].Part = "ups" }),
		bad(func(r *Rule) { r.Then[1].Part = "ac" }), bad(func(r *Rule) { r.If = nil }), bad(func(r *Rule) { r.Then = nil }),
		bad(func(r *Rule) { r.If = append(r.If, r.If...); r.If = append(r.If, r.If[0]) }),
		bad(func(r *Rule) { r.If[1].At = "25:00" }), bad(func(r *Rule) { r.If[1].Days = []int{7} }),
		bad(func(r *Rule) { r.If[1].Days = []int{0, 1, 2, 3, 4, 5, 6, 0} }), bad(func(r *Rule) { r.If[1].Min = num(1) }),
		bad(func(r *Rule) { r.TZ = "Mars/Base" }),
		bad(func(r *Rule) { r.ID = "123456789012345678901234567890123" }),
	} {
		if checkRules([]Rule{r}, keys) == nil {
			t.Fatalf("bad rule %d: %+v", i, r)
		}
	}
	if checkRules([]Rule{good, good}, keys) == nil {
		t.Fatal("two ids")
	}
	many := make([]Rule, maxRules+1)
	if checkRules(many, keys) == nil {
		t.Fatal("too many")
	}
}

func TestDue(t *testing.T) {
	defer func(d time.Duration) { ruleGap = d }(ruleGap)
	h := newHub([]DeviceConfig{{DeviceKey: "K"}, {DeviceKey: "L"}})
	if h.due("K", time.Now()) != nil || h.ruleStates() != nil {
		t.Fatal("no rules")
	}
	rules := append(chargeRules("K"),
		rule("low", "K", true, "battery", nil, num(10), 0, "ac", 0),
		rule("off", "K", false, "battery", nil, num(100), 0, "dc", 1),
		rule("dc", "K", true, "solar", num(100), nil, 0, "dc", 1))
	h.setRules(rules)
	at := time.Unix(1000, 0)
	set := func(f map[string]any) {
		h.mu.Lock()
		h.states["K"].Fields = f
		h.mu.Unlock()
	}
	if h.due("K", at) != nil {
		t.Fatal("no fields")
	}
	// A load of 2500 W, and the charge at 0 %: the charge goes up to 10 %
	// only after 30 s. The station tells no DC: no rule of the DC.
	set(map[string]any{"total_output_power": 2500.0, "ac_charging_power_ios": 0.0, "battery_percentage": 50.0,
		"ac_switch_hm": true})
	if c := h.due("K", at); len(c) != 0 {
		t.Fatalf("%+v", c)
	}
	if c := h.due("K", at.Add(31*time.Second)); len(c) != 1 || c[0].rule != "r3" || c[0].value != 10 {
		t.Fatalf("%+v", c)
	}
	h.ruled("K", change{rule: "r3", part: "charge"}, nil, at.Add(31*time.Second))
	// A spike of 3200 W: 0 % at once, also in the gap after a change.
	set(map[string]any{"total_output_power": 3200.0, "ac_charging_power_ios": 10.0, "battery_percentage": 50.0})
	if c := h.due("K", at.Add(32*time.Second)); len(c) != 1 || c[0].rule != "r4" || c[0].value != 0 {
		t.Fatalf("%+v", c)
	}
	h.ruled("K", change{rule: "r4", part: "charge"}, errUnchanged, at.Add(32*time.Second))
	// A change that did not work: the part waits failGap.
	if c := h.due("K", at.Add(40*time.Second)); len(c) != 0 {
		t.Fatalf("%+v", c)
	}
	st := h.ruleStates()
	if len(st) != len(rules) || st[3].ID != "r4" || !st[3].Active || st[3].Error != "unchanged" || st[2].Active || st[2].Changed == 0 {
		t.Fatalf("%+v", st)
	}
	// The part has its value: no change. A low battery turns the AC off.
	set(map[string]any{"total_output_power": 3200.0, "ac_charging_power_ios": 0.0, "battery_percentage": 5.0,
		"ac_switch_hm": true, "dc_switch_hm": false, "dc_data_input_hm": map[string]any{"dc_input_power": 50.0}})
	if c := h.due("K", at.Add(2*time.Minute)); len(c) != 1 || c[0].rule != "low" || c[0].value != false {
		t.Fatalf("%+v", c)
	}
	// More solar: the DC goes on, after the gap of the rules.
	set(map[string]any{"total_output_power": 3200.0, "ac_charging_power_ios": 0.0, "battery_percentage": 5.0,
		"ac_switch_hm": false, "dc_switch_hm": false, "dc_data_input_hm": map[string]any{"dc_input_power": 300.0}})
	if c := h.due("K", at.Add(2*time.Minute)); len(c) != 1 || c[0].rule != "dc" || c[0].value != true {
		t.Fatalf("%+v", c)
	}
	if c := h.due("K", at.Add(2*time.Minute+time.Second)); len(c) != 0 {
		t.Fatalf("%+v", c)
	}
	// The rules of a station do not change the other station.
	h.states["L"].Fields = map[string]any{"ac_switch_hm": true}
	if c := h.due("L", at); len(c) != 0 {
		t.Fatalf("%+v", c)
	}
	// New rules keep the states of the rules that stay.
	h.setRules(rules[3:4])
	if st := h.ruleStates(); len(st) != 1 || st[0].Error != "unchanged" {
		t.Fatalf("%+v", st)
	}
	h.ruled("K", change{rule: "gone"}, nil, at)
	h.book = nil
	h.ruled("K", change{rule: "r4"}, nil, at)
	if less("x", 1.0) || less(10, true) {
		t.Fatal("less")
	}
}

func TestRulesCommand(t *testing.T) {
	defer func(d time.Duration) { ruleGap = d }(ruleGap)
	ruleGap = 0
	fake := newFakeStation(t, append([][]byte{join(f5000Parts()[0], numberField(50, 30, 0))}, f5000Parts()[1:]...)...)
	a, k := controlApp(t, fake, nil)
	// The fake tells 354 W out: the first rule sets 30 % (it is 30 %), so
	// a rule of 0 % under 1000 W changes it.
	rules := []map[string]any{{"id": "x", "key": "5037CD3A3B91", "on": true,
		"if": []map[string]any{{"when": "output", "max": 1000}}, "then": []map[string]any{{"part": "charge", "value": 0}}}}
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "rules", "id": "r1", "rules": rules})})
	if s := setupOf(t, a); s.State != "done" {
		t.Fatalf("%+v", s)
	}
	waitFor(t, func() bool { c := a.hub.stations(time.Now())[0].Charge; return c != nil && *c == 0 })
	waitFor(t, func() bool { st := a.hub.ruleStates(); return len(st) == 1 && st[0].Changed > 0 })
	info := a.info()
	if got := info["rules"].([]Rule); len(got) != 1 || got[0].ID != "x" {
		t.Fatalf("%+v", info)
	}
	// The config keeps the rules.
	data, _ := os.ReadFile(a.path)
	var cfg Config
	json.Unmarshal(data, &cfg)
	if len(cfg.Rules) != 1 || cfg.Rules[0].Then[0].Value != 0 {
		t.Fatalf("%s", data)
	}
	// A rule that is not complete: the hub keeps its rules.
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "rules", "id": "r2",
		"rules": []map[string]any{{"id": "y", "key": "5037CD3A3B91", "if": []map[string]any{{"when": "output"}}}}})})
	if s := setupOf(t, a); s.State != "failed" || len(a.info()["rules"].([]Rule)) != 1 {
		t.Fatalf("%+v", s)
	}
	// A config that the hub cannot write.
	a.mu.Lock()
	a.path = t.TempDir() + "/no/c.json"
	a.mu.Unlock()
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "rules", "id": "r3", "rules": []map[string]any{}})})
	if s := setupOf(t, a); s.State != "failed" {
		t.Fatalf("%+v", s)
	}
}

func TestRunRulesBreak(t *testing.T) {
	h := newHub([]DeviceConfig{{DeviceKey: "K"}})
	h.setRules([]Rule{rule("a", "K", true, "battery", nil, num(10), 0, "ac", 0)})
	h.states["K"].Fields = map[string]any{"battery_percentage": 5.0, "ac_switch_hm": true}
	if h.runRules(DeviceConfig{DeviceKey: "K"}, brokenWriter{writeErr: errOffline}) {
		t.Fatal("a broken link goes on")
	}
	if st := h.ruleStates(); st[0].Error != "offline" {
		t.Fatalf("%+v", st)
	}
}

func TestTimeRules(t *testing.T) {
	h := newHub([]DeviceConfig{{DeviceKey: "K"}})
	// At 21:00 on weekdays in Chicago, the charge goes to 40 % and the DC
	// goes off; the battery must be under 80 %.
	h.setRules([]Rule{{ID: "night", Key: "K", On: true, TZ: "America/Chicago",
		If:   []Cond{{When: "time", At: "21:00", Days: []int{1, 2, 3, 4, 5}}, {When: "battery", Max: num(80)}},
		Then: []Task{{Part: "charge", Value: 40}, {Part: "dc", Value: 0}}}})
	h.states["K"].Fields = map[string]any{"battery_percentage": 50.0, "ac_charging_power_ios": 10.0, "dc_switch_hm": true}
	monday := time.Date(2026, 12, 21, 21, 0, 30, 0, time.FixedZone("CST", -6*3600))
	c := h.due("K", monday)
	if len(c) != 2 || c[0].part != "charge" || c[0].value != 40 || c[1].part != "dc" || c[1].value != false {
		t.Fatalf("%+v", c)
	}
	// Another minute, a Sunday, and a full battery: no match.
	for _, at := range []time.Time{monday.Add(time.Minute), monday.AddDate(0, 0, 6)} {
		if c := h.due("K", at.Add(time.Hour)); len(c) != 0 {
			t.Fatalf("%v: %+v", at, c)
		}
	}
	h.states["K"].Fields["battery_percentage"] = 90.0
	if c := h.due("K", monday.AddDate(0, 0, 1)); len(c) != 0 {
		t.Fatalf("%+v", c)
	}
	// Each day when there are no days, and a time zone that is not known.
	r := Rule{TZ: "", If: []Cond{{When: "time", At: "03:00"}}}
	if !r.matches(nil, time.Date(2026, 12, 25, 3, 0, 0, 0, time.UTC)) {
		t.Fatal("each day")
	}
	r.TZ = "Mars/Base"
	if r.matches(nil, time.Date(2026, 12, 25, 3, 0, 0, 0, time.UTC)) {
		t.Fatal("bad zone")
	}
}
