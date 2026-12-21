// Command diy-hub is the home hub of DIY (docs/design.md, "The home
// hub"). It runs on a computer of the home network, for example the
// router, and reads each Pecron station over the home Wi-Fi. It shows the
// stations on a page of the home network. With a pairing code, it also
// sends their state, sealed, to the app, which shows it from anywhere.
//
//	diy-hub setup  # one time: sign in to Pecron, keep the keys of the devices
//	diy-hub read   # read each station one time and show all its fields
//	diy-hub pair   # show the link that pairs the app with this hub
//	diy-hub serve  # read the stations, serve the page, send the state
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
	"io/fs"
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

const defaultConfig = "/etc/diy-hub.json"

func runSetup(args []string) error {
	fl := flag.NewFlagSet("setup", flag.ExitOnError)
	path := fl.String("config", defaultConfig, "the file of the config")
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
	cloud, err := SignIn(r, email, password, client)
	password = ""
	if err != nil {
		return err
	}
	devices, err := cloud.Devices()
	if err != nil {
		return err
	}
	if len(devices) == 0 {
		return errors.New("the account has no station")
	}
	old, _ := loadConfig(path)
	cfg := &Config{Listen: ":8787", Interval: 5}
	if old != nil {
		cfg.Listen, cfg.Interval, cfg.Leases, cfg.Site, cfg.Code = old.Listen, old.Interval, old.Leases, old.Site, old.Code
	}
	if cfg.Code == "" {
		if cfg.Code, err = NewCode(); err != nil {
			return err
		}
	}
	namesOf := map[string]*Names{}
	for _, d := range devices {
		key, err := cloud.AuthKey(d.ProductKey, d.DeviceKey)
		if err != nil {
			fmt.Fprintf(out, "  %s (%s): no key: %v\n", d.Name, d.DeviceKey, err)
			continue
		}
		if namesOf[d.ProductKey] == nil {
			if n, err := cloud.Names(d.ProductKey); err == nil {
				namesOf[d.ProductKey] = n
			} else {
				fmt.Fprintf(out, "  %s: no data model (%v); the program uses the known names\n", d.Name, err)
			}
		}
		dc := DeviceConfig{Name: d.Name, Model: d.Product, ProductKey: d.ProductKey,
			DeviceKey: d.DeviceKey, AuthKey: key, Names: namesOf[d.ProductKey]}
		if old != nil {
			for _, o := range old.Devices {
				if o.DeviceKey == d.DeviceKey {
					dc.IP = o.IP
				}
			}
		}
		cfg.Devices = append(cfg.Devices, dc)
		fmt.Fprintf(out, "  %s (%s, %s): OK\n", d.Name, d.Product, d.DeviceKey)
	}
	if len(cfg.Devices) == 0 {
		return errors.New("no station gave a key")
	}
	if err := saveConfig(path, cfg); err != nil {
		return err
	}
	fmt.Fprintf(out, "Saved %d stations in %s. Now run: diy-hub read\n", len(cfg.Devices), path)
	return nil
}

// pairLink is the link that pairs the app with the hub. The code is
// after "#": a browser does not send it to the app.
func pairLink(cfg *Config) string {
	return strings.TrimRight(cfg.Site, "/") + "/settings#hub=" + cfg.Code
}

func runPair(args []string) error {
	fl := flag.NewFlagSet("pair", flag.ExitOnError)
	path := fl.String("config", defaultConfig, "the file of the config")
	fresh := fl.Bool("new", false, "make a new code: the devices that you paired before stop seeing the hub")
	site := fl.String("site", "", "the address of the app (for example a preview of a branch)")
	fl.Parse(args)
	return pair(*path, *fresh, *site, os.Stdout)
}

func pair(path string, fresh bool, site string, out io.Writer) error {
	cfg, err := loadConfig(path)
	if err != nil {
		return err
	}
	if site != "" && site != cfg.Site {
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
	path := fl.String("config", defaultConfig, "the file of the config")
	fl.Parse(args)
	cfg, err := loadConfig(*path)
	if err != nil {
		return err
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
	path := fl.String("config", defaultConfig, "the file of the config")
	fl.Parse(args)
	cfg, err := loadConfig(*path)
	if err != nil {
		return err
	}
	hub := newHub(cfg.Devices)
	stop := make(chan struct{})
	for _, d := range cfg.Devices {
		go watch(cfg, d, hub, dialStation, stop)
	}
	if cfg.Code != "" {
		k, err := KeysOf(cfg.Code)
		if err != nil {
			return err
		}
		go push(&http.Client{Timeout: 20 * time.Second}, cfg.Site, k, hub, cfg.interval(), stop)
		log.Printf("sending the sealed state to %s", cfg.Site)
	}
	srv := &http.Server{Addr: cfg.Listen, Handler: handler(hub, cfg)}
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	go func() {
		<-ctx.Done()
		close(stop)
		sctx, c := context.WithTimeout(context.Background(), 3*time.Second)
		defer c()
		srv.Shutdown(sctx)
	}()
	log.Printf("diy-hub %s: %d stations, page on %s", version, len(cfg.Devices), cfg.Listen)
	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

// handler serves the page, the state (/state), the changes (/events) and
// the link that pairs the app (/pair).
func handler(hub *Hub, cfg *Config) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /pair", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		link := ""
		if cfg.Code != "" {
			link = pairLink(cfg)
		}
		json.NewEncoder(w).Encode(map[string]string{"link": link})
	})
	static, _ := fs.Sub(webFiles, "web")
	mux.Handle("GET /", http.FileServerFS(static))
	mux.HandleFunc("GET /state", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		w.Write(hub.snapshot())
	})
	mux.HandleFunc("GET /events", func(w http.ResponseWriter, r *http.Request) {
		flusher, ok := w.(http.Flusher)
		if !ok {
			http.Error(w, "no streaming", http.StatusInternalServerError)
			return
		}
		w.Header().Set("Content-Type", "text/event-stream")
		w.Header().Set("Cache-Control", "no-store")
		ch := hub.subscribe()
		defer hub.unsubscribe(ch)
		fmt.Fprintf(w, "data: %s\n\n", hub.snapshot())
		flusher.Flush()
		ping := time.NewTicker(25 * time.Second)
		defer ping.Stop()
		for {
			select {
			case <-r.Context().Done():
				return
			case data := <-ch:
				fmt.Fprintf(w, "data: %s\n\n", data)
				flusher.Flush()
			case <-ping.C:
				fmt.Fprint(w, ": ping\n\n")
				flusher.Flush()
			}
		}
	})
	return mux
}
