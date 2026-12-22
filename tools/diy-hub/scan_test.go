package main

import (
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func TestScanNetwork(t *testing.T) {
	f, dir := useRouter(t)
	leases := filepath.Join(dir, "leases")
	os.WriteFile(leases, []byte("1700000000 50:37:cd:3a:3b:91 192.168.8.50 * *\n"+
		"1700000000 aa:bb:cc:dd:ee:02 192.168.8.20 pixel-9 01:aa\n"+
		"1700000000 aa:bb:cc:dd:ee:03 192.168.8.10 nas *\n"+
		"short line\n"+
		"1700000000 bad 192.168.8.99 x *\n"), 0o600)
	known := []DeviceConfig{{Name: "Home F5000", Model: "F5000LFP", DeviceKey: "5037CD3A3B91"},
		{Name: "Again", DeviceKey: "5037cd3a3b91"}, {Name: "Away", DeviceKey: "AABBCCDDEE99"}}

	// hostapd: the clients of each interface, with their signal.
	f.set("ubus list hostapd.*", "hostapd.phy0-ap0\nhostapd.phy1-ap0\nhostapd.bad\n")
	f.set("ubus call hostapd.phy0-ap0 get_clients", `{"clients":{"50:37:CD:3A:3B:91":{"signal":-58},"aa:bb:cc:dd:ee:02":{}}}`)
	f.set("ubus call hostapd.phy1-ap0 get_clients", `{"clients":{"aa:bb:cc:dd:ee:04":{"signal":-70}}}`)
	f.set("ubus call hostapd.bad get_clients", `not json`)
	list := scanNetwork(leases, known)
	if len(list) != 4 {
		t.Fatalf("%+v", list)
	}
	f5000 := list[0]
	if f5000.Key != "5037cd3a3b91" || f5000.DeviceKey != "5037CD3A3B91" || f5000.MAC != "50:37:cd:3a:3b:91" || f5000.Maker != "pecron" ||
		f5000.Name != "Home F5000" || f5000.Model != "F5000LFP" || !f5000.Wifi || *f5000.Signal != -58 ||
		f5000.Host != "" || f5000.IP != "192.168.8.50" {
		t.Fatalf("%+v", f5000)
	}
	// Then the Wi-Fi, by address (a client with no lease has no address,
	// and comes last), then the rest.
	if list[1].Host != "pixel-9" || list[1].Signal != nil || list[2].Key != "aabbccddee04" || list[2].IP != "" ||
		list[3].Host != "nas" || list[3].Wifi {
		t.Fatalf("%+v", list)
	}
	defer func(n int) { maxScan = n }(maxScan)
	maxScan = 2
	if len(scanNetwork(leases, known)) != 2 {
		t.Fatal("maxScan")
	}
	maxScan = 40

	// iw, when ubus has no hostapd.
	f.set("ubus list hostapd.*", "")
	f.set("iw dev", "phy#0\n\tInterface phy0-ap0\n\tInterface phy1-ap0\n")
	f.set("iw dev phy0-ap0 station dump", "Station 50:37:cd:3a:3b:91 (on phy0-ap0)\n\tsignal:  \t-61 [-61] dBm\nStation aa:bb:cc:dd:ee:05 (on phy0-ap0)\n")
	list = scanNetwork(leases, nil)
	if list[0].Key != "5037cd3a3b91" || *list[0].Signal != -61 || list[0].Maker != "" || list[1].Key != "aabbccddee05" || list[1].Signal != nil {
		t.Fatalf("%+v", list)
	}

	// iwinfo, when iw has no interface.
	f.set("iw dev", "phy#0\n")
	f.set("iwinfo", "phy0-ap0  ESSID: \"Home\"\n          Access Point: 00:11\nphy1-ap0  ESSID: \"Home\"\n")
	f.set("iwinfo phy0-ap0 assoclist", "50:37:CD:3A:3B:91  -55 dBm / -95 dBm (SNR 40)  10 ms ago\n\tRX: 72.2 MBit/s\nNo station connected\n")
	list = scanNetwork(leases, nil)
	if list[0].Key != "5037cd3a3b91" || *list[0].Signal != -55 {
		t.Fatalf("%+v", list)
	}

	// No source of the Wi-Fi, and no leases.
	delete(f.outs, "iwinfo")
	delete(f.outs, "iw dev")
	if list = scanNetwork(filepath.Join(dir, "none"), nil); len(list) != 0 {
		t.Fatalf("%+v", list)
	}
}

func TestScanCommand(t *testing.T) {
	f, dir := useRouter(t)
	f.set("ubus list hostapd.*", "hostapd.phy0-ap0\n")
	f.set("ubus call hostapd.phy0-ap0 get_clients", `{"clients":{"50:37:CD:3A:3B:91":{"signal":-58}}}`)
	fc := &fakeCloud{}
	cloud := httptest.NewServer(fc.handler(t))
	defer cloud.Close()
	a, _, _ := newTestApp(t, cloud)
	cfg, _ := a.current()
	cfg.Leases = filepath.Join(dir, "leases")
	os.WriteFile(cfg.Leases, []byte("1700000000 50:37:cd:3a:3b:91 192.168.8.50 * *\n1700000000 aa:bb:cc:dd:ee:01 192.168.8.51 * *\n"), 0o600)
	k, _ := KeysOf(cfg.Code)

	// Before a scan, the state has none.
	if _, ok := a.info()["scan"]; ok {
		t.Fatal("a scan before the command")
	}
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "scan", "id": "s1"})})
	if s := setupOf(t, a); s.Cmd != "scan" || s.State != "done" {
		t.Fatalf("%+v", s)
	}
	scan := a.info()["scan"].(*ScanState)
	if scan.T == 0 || len(scan.Devices) != 2 || scan.Devices[0].Maker != "" {
		t.Fatalf("%+v", scan)
	}

	// After a sign-in, the hub knows the stations of the account; after a
	// link and a watch, the scan tells them.
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "sign_in", "id": "s2", "maker": "pecron",
		"region": "na", "email": "me@example.com", "password": "secret"})})
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "scan", "id": "s3"})})
	scan = a.info()["scan"].(*ScanState)
	if d := scan.Devices[0]; d.Maker != "pecron" || d.Name == "" || d.Linked || d.Watched {
		t.Fatalf("%+v", d)
	}
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "link", "id": "s4", "keys": []string{"5037CD3A3B91"}})})
	a.commands(k, []string{sealed(t, k, map[string]any{"cmd": "watch", "id": "s5", "keys": []string{"5037CD3A3B91"}})})
	scan = a.info()["scan"].(*ScanState)
	if d := scan.Devices[0]; !d.Linked || !d.Watched {
		t.Fatalf("%+v", d)
	}
}
