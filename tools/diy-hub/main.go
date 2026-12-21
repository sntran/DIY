// Command diy-hub is the home hub of DIY (docs/design.md, "The home
// hub"). It runs on a computer of the home network, for example the
// router, and reads each Pecron station over the home Wi-Fi. It shows the
// stations on a page of the home network, and the page does the setup.
// With a pairing code, it also sends their state, sealed, to the app,
// which shows it from anywhere.
//
//	diy-hub serve  # read the stations, serve the page, send the state
//	diy-hub setup  # the setup in a terminal, in place of the page
//	diy-hub read   # read each station one time and show all its fields
//	diy-hub pair   # show the link that pairs the app with this hub
package main

import (
	"bufio"
	"context"
	"embed"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"os/exec"
	"os/signal"
	"strings"
	"syscall"
	"time"
)

var version = "dev"

//go:embed web
var webFiles embed.FS

func main() {
	log.SetFlags(log.LstdFlags)
	if len(os.Args) < 2 {
		usage()
		os.Exit(2)
	}
	cmd, args := os.Args[1], os.Args[2:]
	var err error
	switch cmd {
	case "setup":
		err = runSetup(args)
	case "serve":
		err = runServe(args)
	case "read":
		err = runRead(args)
	case "pair":
		err = runPair(args)
	case "version":
		fmt.Println(version)
	default:
		usage()
		os.Exit(2)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "diy-hub:", err)
		os.Exit(1)
	}
}

func usage() {
	fmt.Fprintln(os.Stderr, `Usage:
  diy-hub setup [-config FILE] [-region na|eu]
  diy-hub serve [-config FILE]
  diy-hub read  [-config FILE]
  diy-hub pair  [-config FILE] [-new] [-site URL]
  diy-hub version`)
}

const configPath = "/etc/diy-hub.json"

func runSetup(args []string) error {
	fl := flag.NewFlagSet("setup", flag.ExitOnError)
	path := fl.String("config", configPath, "the file of the config")
	region := fl.String("region", "na", "the region of the Pecron account: na or eu")
	fl.Parse(args)
	r, ok := Regions[*region]
	if !ok {
		return fmt.Errorf("unknown region %q", *region)
	}
	return setup(bufio.NewReader(os.Stdin), os.Stdout, *path, r, nil)
}

// setup signs in, gets the key and the names of each station, and writes
// the config.
func setup(in *bufio.Reader, out io.Writer, path string, r Region, client *http.Client) error {
	fmt.Fprintln(out, "This signs in to your Pecron account one time, to get the key of each")
	fmt.Fprintln(out, "station. The program keeps the keys, not your password.")
	fmt.Fprint(out, "Email of the Pecron account: ")
	email, _ := in.ReadString('\n')
	email = strings.TrimSpace(email)
	fmt.Fprint(out, "Password (it does not show): ")
	password, err := readSecret(in)
	fmt.Fprintln(out)
	if err != nil {
		return err
	}
	old, _ := loadConfig(path)
	cfg, results, _, err := fetchConfig(r, email, password, client, old)
	password = ""
	for _, res := range results {
		if res.OK {
			fmt.Fprintf(out, "  %s (%s, %s): OK\n", res.Name, res.Model, res.Key)
		} else {
			fmt.Fprintf(out, "  %s (%s): %s\n", res.Name, res.Key, res.Note)
		}
	}
	if err != nil {
		return err
	}
	if err := saveConfig(path, cfg); err != nil {
		return err
	}
	fmt.Fprintf(out, "Saved %d stations in %s. Now run: diy-hub read\n", len(cfg.Devices), path)
	return nil
}

// Result tells what the setup got for one station.
type Result struct {
	Name  string `json:"name"`
	Model string `json:"model"`
	Key   string `json:"key"`
	OK    bool   `json:"ok"`
	Note  string `json:"note,omitempty"`
}

// fetchConfig signs in to the cloud and makes a new config with the key
// of each station. It also gives the sign-in and the stations with no key
// (session), for a new key (command.go).
func fetchConfig(r Region, email, password string, client *http.Client, old *Config) (*Config, []Result, *session, error) {
	cloud, err := SignIn(r, email, password, client)
	password = ""
	if err != nil {
		return nil, nil, nil, err
	}
	devices, err := cloud.Devices()
	if err != nil {
		return nil, nil, nil, err
	}
	if len(devices) == 0 {
		return nil, nil, nil, errors.New("the Pecron account has no station")
	}
	cfg := defaultConfig()
	if old != nil {
		cfg.Listen, cfg.Interval, cfg.Leases, cfg.Site, cfg.Code = old.Listen, old.Interval, old.Leases, old.Site, old.Code
	}
	if cfg.Code == "" {
		if cfg.Code, err = NewCode(); err != nil {
			return nil, nil, nil, err
		}
	}
	sess := &session{cloud: cloud, names: map[string]*Names{}, old: old}
	var results []Result
	for _, d := range devices {
		res := Result{Name: d.Name, Model: d.Product, Key: d.DeviceKey}
		key, err := cloud.AuthKey(d.ProductKey, d.DeviceKey)
		if err != nil {
			res.Note = "no key: " + err.Error()
			sess.missing = append(sess.missing, d)
			results = append(results, res)
			continue
		}
		dc, note := sess.station(d, key)
		res.OK, res.Note = true, note
		cfg.Devices = append(cfg.Devices, dc)
		results = append(results, res)
	}
	if len(cfg.Devices) == 0 {
		return nil, results, sess, errors.New("no station gave a key")
	}
	return cfg, results, sess, nil
}

// session is a sign-in to the cloud: its client (with the token), the
// stations with no key, the data models that it read, and the old config.
type session struct {
	cloud   *Cloud
	missing []CloudDevice
	names   map[string]*Names
	old     *Config
}

// station makes the config of a station with its key. The note tells when
// the hub has no data model of the station.
func (s *session) station(d CloudDevice, key string) (DeviceConfig, string) {
	note := ""
	if s.names[d.ProductKey] == nil {
		if n, err := s.cloud.Names(d.ProductKey); err == nil {
			s.names[d.ProductKey] = n
		} else {
			note = "no data model; the hub uses the known names"
		}
	}
	dc := DeviceConfig{Name: d.Name, Model: d.Product, ProductKey: d.ProductKey,
		DeviceKey: d.DeviceKey, AuthKey: key, Names: s.names[d.ProductKey]}
	if s.old != nil {
		for _, o := range s.old.Devices {
			if o.DeviceKey == d.DeviceKey {
				dc.IP = o.IP
			}
		}
	}
	return dc, note
}

// pairLink is the link that pairs the app with the hub. The code is
// after "#": a browser does not send it to the app.
func pairLink(cfg *Config) string {
	return cfg.site() + "/settings#hub=" + cfg.Code
}

func runPair(args []string) error {
	fl := flag.NewFlagSet("pair", flag.ExitOnError)
	path := fl.String("config", configPath, "the file of the config")
	fresh := fl.Bool("new", false, "make a new code: the devices that you paired before stop seeing the hub")
	site := fl.String("site", "", "the address of the app (for example a preview of a branch)")
	fl.Parse(args)
	return pair(*path, *fresh, *site, os.Stdout)
}

func pair(path string, fresh bool, site string, out io.Writer) error {
	cfg, err := openConfig(path)
	if err != nil {
		return err
	}
	if site != "" && strings.TrimRight(site, "/") != cfg.site() {
		if !strings.HasPrefix(site, "https://") {
			return errors.New("the address of the app must start with https://")
		}
		cfg.Site = strings.TrimRight(site, "/")
		if err := saveConfig(path, cfg); err != nil {
			return err
		}
	}
	if cfg.Code == "" || fresh {
		if cfg.Code, err = NewCode(); err != nil {
			return err
		}
		if err := saveConfig(path, cfg); err != nil {
			return err
		}
	}
	fmt.Fprintln(out, "Open this link on your phone to see the hub in DIY from anywhere.")
	fmt.Fprintln(out, "Keep it private: it is the key of your hub.")
	fmt.Fprintln(out, pairLink(cfg))
	return nil
}

func saveConfig(path string, cfg *Config) error {
	data, _ := json.MarshalIndent(cfg, "", "  ")
	if err := os.WriteFile(path, data, 0o600); err != nil {
		return err
	}
	return os.Chmod(path, 0o600)
}

// readSecret reads a line with no echo when the input is a terminal.
func readSecret(in *bufio.Reader) (string, error) {
	if tty, err := os.Open("/dev/tty"); err == nil {
		defer tty.Close()
		off := exec.Command("stty", "-echo")
		off.Stdin = tty
		if off.Run() == nil {
			defer func() {
				on := exec.Command("stty", "echo")
				on.Stdin = tty
				on.Run()
			}()
		}
	}
	line, err := in.ReadString('\n')
	if err != nil && err != io.EOF {
		return "", err
	}
	return strings.TrimRight(line, "\r\n"), nil
}

func runRead(args []string) error {
	fl := flag.NewFlagSet("read", flag.ExitOnError)
	path := fl.String("config", configPath, "the file of the config")
	fl.Parse(args)
	cfg, err := loadConfig(*path)
	if err != nil {
		return err
	}
	if len(cfg.Devices) == 0 {
		return errors.New("the config has no station: do the setup on the page of the hub")
	}
	for _, d := range cfg.Devices {
		fmt.Printf("== %s (%s, %s)\n", d.Name, d.Model, d.DeviceKey)
		ip := d.IP
		if ip == "" {
			ip = leaseIP(cfg.Leases, d.DeviceKey)
		}
		if ip == "" {
			fmt.Println("   The router has no address for this station.")
			continue
		}
		s, err := Dial(hostPort(ip), d.AuthKey, d.Names, 10*time.Second)
		if err != nil {
			fmt.Printf("   %s: no link: %v\n", ip, err)
			continue
		}
		fields, err := s.Read(10 * time.Second)
		s.Close()
		if err != nil {
			fmt.Printf("   %s: the read failed: %v\n", ip, err)
			continue
		}
		data, _ := json.MarshalIndent(fields, "   ", "  ")
		fmt.Printf("   %s: %d fields\n   %s\n", ip, len(fields), data)
	}
	return nil
}

func runServe(args []string) error {
	fl := flag.NewFlagSet("serve", flag.ExitOnError)
	path := fl.String("config", configPath, "the file of the config")
	fl.Parse(args)
	cfg, err := openConfig(*path)
	if err != nil {
		return err
	}
	a := newApp(*path)
	if err := a.start(cfg); err != nil {
		return err
	}
	srv := &http.Server{Addr: cfg.Listen, Handler: a.handler()}
	stop := make(chan struct{})
	defer close(stop)
	go a.autoUpdates(stop)
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	go func() {
		<-ctx.Done()
		a.close()
		sctx, c := context.WithTimeout(context.Background(), 3*time.Second)
		defer c()
		srv.Shutdown(sctx)
	}()
	log.Printf("diy-hub %s: page on %s", version, cfg.Listen)
	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}
