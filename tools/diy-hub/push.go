package main

// The hub sends the state of its stations, sealed, to the relay of the
// app (docs/design.md, "The home hub"). A page of the app that has the
// pairing code opens it. The relay tells if a page read the state a short
// time ago: then the hub sends at each read of the stations, else each
// idleGap.

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"strings"
	"time"
)

// DefaultSite is the app. A build for a test can give the address of a
// preview: go build -ldflags "-X main.DefaultSite=https://...".
var DefaultSite = "https://diy.mkfifo.com"

var (
	// The time between two states when no page looks.
	idleGap = 30 * time.Second
	// A station with no data for this time is not online.
	staleAfter = time.Minute
)

// station is a station as the page of the app reads it: the same parts
// as the relay of Pecron (DIY.Pecron), and more parts that the app can use
// later. The switches are "on" or "off", as the relay of Pecron gives
// them, and the speed of the AC charge is in % (control.go).
type station struct {
	ID      string   `json:"id"`
	Name    string   `json:"name"`
	Model   string   `json:"model"`
	Online  bool     `json:"online"`
	Battery *float64 `json:"battery"`
	Input   *float64 `json:"input"`
	Output  *float64 `json:"output"`
	Solar   *float64 `json:"solar,omitempty"`
	Grid    *float64 `json:"grid,omitempty"`
	ACOut   *float64 `json:"ac_out,omitempty"`
	DCOut   *float64 `json:"dc_out,omitempty"`
	Volts   *float64 `json:"volts,omitempty"`
	AC      *string  `json:"ac,omitempty"`
	DC      *string  `json:"dc,omitempty"`
	Charge  *float64 `json:"charge,omitempty"`
	Updated int64    `json:"updated,omitempty"`
	// Why the hub cannot read the station now, in words (monitor.go).
	Problem string `json:"problem,omitempty"`
}

// stations gives the state of the stations for the app.
func (h *Hub) stations(now time.Time) []station {
	h.mu.Lock()
	defer h.mu.Unlock()
	out := make([]station, 0, len(h.order))
	for _, key := range h.order {
		s := h.states[key]
		f := s.Fields
		out = append(out, station{
			ID:      s.Key,
			Name:    s.Name,
			Model:   s.Model,
			Online:  s.Live && s.Updated > 0 && now.Sub(time.UnixMilli(s.Updated)) < staleAfter,
			Battery: number(f, "battery_percentage", "host_packet_data_jdb.host_packet_electric_percentage"),
			Input:   number(f, "total_input_power"),
			Output:  number(f, "total_output_power"),
			Solar:   number(f, "dc_data_input_hm.dc_input_power"),
			Grid:    number(f, "ac_data_input_hm.ac_input_power", "ac_data_input_hm.ac_power"),
			ACOut:   number(f, "ac_data_output_hm.ac_output_power"),
			DCOut:   number(f, "dc_data_output_hm.dc_output_power"),
			Volts:   number(f, "host_packet_data_jdb.host_packet_voltage"),
			AC:      onOff(f["ac_switch_hm"]),
			DC:      onOff(f["dc_switch_hm"]),
			Charge:  number(f, "ac_charging_power_ios"),
			Updated: s.Updated,
			Problem: s.Problem,
		})
	}
	return out
}

// relayAnswer is the answer of the relay: if a page read the state a
// short time ago, and if a page of DIY asked the hub to update.
type relayAnswer struct {
	Watched  bool     `json:"watched"`
	Update   bool     `json:"update"`
	Commands []string `json:"commands"`
}

// pushHooks are the parts of the app that the push uses: the part "hub"
// of the state, and what to do with an ask for an update and with the
// commands of the pages. Each can be nil.
type pushHooks struct {
	info     func() map[string]any
	ask      func()
	commands func([]string)
}

// sendState seals the state and sends it.
func sendState(client *http.Client, site string, k *Keys, h *Hub, now time.Time, info func() map[string]any) (relayAnswer, error) {
	var answer relayAnswer
	state := map[string]any{"v": 1, "t": now.UnixMilli(), "stations": h.stations(now)}
	if info != nil {
		state["hub"] = info()
	}
	plain, err := json.Marshal(state)
	if err != nil {
		return answer, err
	}
	sealed, err := k.Seal(plain)
	if err != nil {
		return answer, err
	}
	req, err := http.NewRequest("POST", strings.TrimRight(site, "/")+"/hub/"+k.Home, bytes.NewReader(sealed))
	if err != nil {
		return answer, err
	}
	req.Header.Set("Authorization", "Bearer "+k.Write)
	req.Header.Set("Content-Type", "application/octet-stream")
	resp, err := client.Do(req)
	if err != nil {
		return answer, err
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
	if resp.StatusCode != http.StatusOK {
		return answer, fmt.Errorf("the relay answered %d: %s", resp.StatusCode, strings.TrimSpace(string(data)))
	}
	json.Unmarshal(data, &answer)
	return answer, nil
}

// push sends the state until stop closes: at each read of the stations
// while a page looks, else each idleGap. After an error, it waits idleGap.
// When a page of DIY asked for an update, it calls ask. The commands of
// the pages go to commands.
func push(client *http.Client, site string, k *Keys, h *Hub, every time.Duration, stop <-chan struct{}, hooks pushHooks) {
	failing := false
	for {
		answer, err := sendState(client, site, k, h, time.Now(), hooks.info)
		wait := idleGap
		switch {
		case err != nil:
			if !failing {
				log.Printf("the state did not go to %s: %v", site, err)
			}
			failing = true
		default:
			if failing {
				log.Printf("the state goes to %s again", site)
			}
			failing = false
			if answer.Watched {
				wait = every
			}
			if answer.Update && hooks.ask != nil {
				hooks.ask()
			}
			if len(answer.Commands) > 0 && hooks.commands != nil {
				hooks.commands(answer.Commands)
				// A command changes the state: the page sees it soon.
				wait = min(wait, every)
			}
		}
		select {
		case <-stop:
			return
		case <-time.After(wait):
		}
	}
}

// onOff gives the state of a switch, or nil: a station tells a switch as
// a bool, or as a number (0 or 1).
func onOff(v any) *string {
	var on bool
	switch v := v.(type) {
	case bool:
		on = v
	case float64:
		on = v != 0
	default:
		return nil
	}
	s := "off"
	if on {
		s = "on"
	}
	return &s
}
