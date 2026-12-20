package main

import "fmt"

// The names (TSL codes) of the fields of the local link. Pecron gives the
// names of each model in its data model (TSL), which the setup keeps in
// the config. These tables are the names of pecron-monitor (protocol.py),
// for a field that the data model of the model does not give.
var defaultTop = map[int]string{
	1:   "battery_percentage",
	2:   "remain_time",
	3:   "remain_charging_time",
	4:   "total_input_power",
	5:   "total_output_power",
	27:  "ups_status_hm",
	28:  "dc_data_input_hm",
	29:  "ac_data_input_hm",
	30:  "dc_data_output_hm",
	31:  "ac_data_output_hm",
	32:  "ac_output_voltage_io",
	33:  "ac_output_frequency_io",
	35:  "host_packet_data_jdb",
	36:  "charging_pack_data_jdb",
	37:  "device_status_hm",
	38:  "dc_switch_hm",
	39:  "add_bat_status_hm",
	40:  "ac_switch_hm",
	47:  "battery_temp",
	48:  "charging_plate_temp",
	49:  "inverter_temp",
	50:  "ac_charging_power_ios",
	100: "high_frequency_reporting",
}

var defaultParts = map[string]map[int]string{
	"host_packet_data_jdb": {
		1: "host_packet_electric_percentage",
		2: "host_packet_voltage",
		3: "host_packet_current",
		4: "host_packet_temp",
		5: "host_packet_status",
	},
	"ac_data_output_hm": {
		1: "ac_output_hz",
		2: "ac_output_voltage",
		3: "ac_output_pf",
		4: "ac_output_power",
	},
	"dc_data_output_hm": {1: "dc_output_power"},
	"ac_data_input_hm":  {1: "ac_power"},
	"dc_data_input_hm":  {1: "dc_input_power"},
	"charging_pack_data_jdb": {
		1: "charging_pack_num",
		2: "charging_pack_status",
		3: "charging_pack_voltage",
		4: "charging_pack_current",
		5: "charging_pack_temp",
		6: "charging_pack_battery",
	},
}

// Names gives the name of each field of one model.
type Names struct {
	Top   map[int]string            `json:"top,omitempty"`
	Parts map[string]map[int]string `json:"parts,omitempty"`
}

func (n *Names) top(id int) string {
	if n != nil {
		if name, ok := n.Top[id]; ok {
			return name
		}
	}
	if name, ok := defaultTop[id]; ok {
		return name
	}
	return fmt.Sprintf("field_%d", id)
}

func (n *Names) part(parent string, id int) string {
	if n != nil {
		if name, ok := n.Parts[parent][id]; ok {
			return name
		}
	}
	if name, ok := defaultParts[parent][id]; ok {
		return name
	}
	return fmt.Sprintf("field_%d", id)
}

// decode makes a map of the fields: a name gives a number, a bool, a
// text, a map (a struct), or a list of maps (a struct of structs, for
// example the packs). A later field with the same name replaces an
// earlier one.
func decode(fields []field, names *Names) map[string]any {
	out := map[string]any{}
	i := 0
	for i < len(fields) {
		f := fields[i]
		name := names.top(f.id)
		var v any
		v, i = value(fields, i, name, names)
		out[name] = v
	}
	return out
}

// value reads the field at i (and its parts), and gives its value and the
// index after it.
func value(fields []field, i int, name string, names *Names) (any, int) {
	f := fields[i]
	switch f.kind {
	case kindBool:
		return f.b, i + 1
	case kindNumber:
		return f.num, i + 1
	case kindBytes:
		return string(f.bytes), i + 1
	}
	// A struct: its parts are the next f.count fields.
	j := i + 1
	obj := map[string]any{}
	var list []any
	for n := 0; n < f.count && j < len(fields); n++ {
		part := fields[j]
		if part.kind == kindStruct {
			var v any
			v, j = value(fields, j, name, names)
			list = append(list, v)
			continue
		}
		var v any
		v, j = value(fields, j, "", names)
		obj[names.part(name, part.id)] = v
	}
	if list != nil {
		return list, j
	}
	return obj, j
}
