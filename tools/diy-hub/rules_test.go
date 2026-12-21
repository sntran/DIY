package main

import (
	"encoding/json"
	"os"
	"testing"
	"time"
)

func num(v float64) *float64 { return &v }

// The rules of the charge by the power out, as the rules of the app of
// Pecron of the person (four ranges).
func chargeRules(key string) []Rule {
	return []Rule{
		{ID: "r1", Key: key, On: true, When: "output", Max: num(1300), For: 30, Part: "charge", Value: 30},
		{ID: "r2", Key: key, On: true, When: "output", Min: num(1300), Max: num(2000), For: 30, Part: "charge", Value: 20},
		{ID: "r3", Key: key, On: true, When: "output", Min: num(2000), Max: num(2800), For: 30, Part: "charge", Value: 10},
		{ID: "r4", Key: key, On: true, When: "output", Min: num(2800), Part: "charge", Value: 0},
	}
}

func TestCheckRules(t *testing.T) {
	keys := []string{"K"}
	if checkRules(chargeRules("K"), keys) != nil {
		t.Fatal("good rules")
	}
	good := Rule{ID: "a", Key: "K", When: "battery", Max: num(10), Part: "ac", Value: 0}
	if checkRules([]Rule{good}, keys) != nil {
		t.Fatal("good rule")
	}
	bad := func(change func(*Rule)) Rule { r := good; change(&r); return r }
	for i, r := range []Rule{
		bad(func(r *Rule) { r.ID = "" }), bad(func(r *Rule) { r.Key = "X" }), bad(func(r *Rule) { r.When = "x" }),
		bad(func(r *Rule) { r.Max = nil }), bad(func(r *Rule) { r.Min = num(20) }), bad(func(r *Rule) { r.For = -1 }),
		bad(func(r *Rule) { r.For = maxFor + 1 }), bad(func(r *Rule) { r.Value = 2 }),
		bad(func(r *Rule) { r.Part = "charge"; r.Value = 15 }), bad(func(r *Rule) { r.Part = "ups" }),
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
		Rule{ID: "low", Key: "K", On: true, When: "battery", Max: num(10), Part: "ac", Value: 0},
		Rule{ID: "off", Key: "K", On: false, When: "battery", Max: num(100), Part: "dc", Value: 1},
		Rule{ID: "dc", Key: "K", On: true, When: "solar", Min: num(100), Part: "dc", Value: 1})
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
	rules := []map[string]any{{"id": "x", "key": "5037CD3A3B91", "on": true, "when": "output", "max": 1000,
		"part": "charge", "value": 0}}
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
	if len(cfg.Rules) != 1 || cfg.Rules[0].Value != 0 {
		t.Fatalf("%s", data)
	}
	// A rule that is not complete: the hub keeps its rules.
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "rules", "id": "r2",
		"rules": []map[string]any{{"id": "y", "key": "5037CD3A3B91", "when": "output", "part": "charge"}}})})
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
	h.setRules([]Rule{{ID: "a", Key: "K", On: true, When: "battery", Max: num(10), Part: "ac", Value: 0}})
	h.states["K"].Fields = map[string]any{"battery_percentage": 5.0, "ac_switch_hm": true}
	if h.runRules(DeviceConfig{DeviceKey: "K"}, brokenWriter{writeErr: errOffline}) {
		t.Fatal("a broken link goes on")
	}
	if st := h.ruleStates(); st[0].Error != "offline" {
		t.Fatalf("%+v", st)
	}
}
