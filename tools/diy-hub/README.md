# diy-hub

The home hub of DIY. A small program at home reads my devices on the home
network, with no cloud, and shows them on a page of the home network. With
a pairing code, it also sends their state, sealed, to DIY, so that I see
them in my DIY house from anywhere. The design is in
[`docs/design.md`](../../docs/design.md) ("The home hub").

Today the hub reads Pecron power stations. I use it for my F5000LFP and my
two E3600LFPs. It runs on my router, a GL.iNet Flint 2 (OpenWrt, ARM64),
but it runs on any Linux computer of the home network.

The hub changes a device only when I ask in DIY: the AC outlets, the DC
outlets and the speed of the AC charge of a station (`control.go`), or by
a rule that I set in DIY (`rules.go`). It writes no other setting.

## What each model gives

The Pecron app and the Pecron cloud get new numbers only when a station
sends them. An E3600LFP sends about each 20 minutes. The local link
(TCP port 6607) asks the station directly.

| Model | Local link | Source |
|---|---|---|
| F5000LFP | No data. A write does not change the station. My station sent nothing in 3 minutes after the login (hub 0.4.3, 21 December 2026) | [known quirks](https://github.com/attractify-logan/pecron-monitor/blob/main/docs/known-pecron-api-quirks.md) |
| E3600LFP | Not known. Early tests got only the settings, no power | [pecron-monitor #30](https://github.com/attractify-logan/pecron-monitor/issues/30) |

The page of the hub shows all the fields that each station sends, under
"All fields from the station". `diy-hub read` shows them in the terminal.

An F5000LFP can accept the login and then send no data
([pecron-monitor #129](https://github.com/attractify-logan/pecron-monitor/issues/129),
[known quirks](https://github.com/attractify-logan/pecron-monitor/blob/main/docs/known-pecron-api-quirks.md)).
The hub waits 0.5 seconds after the login, asks again after 1 second, and
then opens a new link. The problem of the station tells what the station
sent: no answer, empty parts, or parts that its key does not open.

## The scan of the network

The screen of the hub in DIY (on the model of the router) has the key
Scan. The hub reads the DHCP leases and the clients of the Wi-Fi of the
router (`scan.go`), and never connects to a device for it. It knows a
station of Pecron by its device key, which is its MAC address: the
stations that it reads, and the stations of the last sign-in (15
minutes). It keeps the last scan (40 devices at most) in memory, and
sends it in its sealed state.

## The watch from the router

The hub can watch a device from the router, with no link to the device.
In DIY, sign in on the card "Home hub" and select "Watch" next to the
device. The device needs no key. Each 30 seconds the hub records:

- The Wi-Fi of the device: its signal, its speed, its bytes, and its time
  on the Wi-Fi (hostapd on ubus, else `iw`, else `iwinfo`).
- Its address (the DHCP leases).
- Its connections through the router (`/proc/net/nf_conntrack`): the host,
  the port, the state, and the bytes when the router counts them. A
  connection that is open with no new bytes for 3 minutes is "quiet".
- The lines of the log of the router that name the device (`logread`).

The hub also keeps a capture of the packets of the device, in the pcap
format (open it with Wireshark). It reads the frames from and to the MAC
address of the device on the interface of its network. The acceleration
of the network of the router can send the packets of a connection with
no help of the processor, so the capture can have only the first packets
of a connection.

The records go to `/root/diy-hub` (`data_dir`), on the storage of the
router, so they stay after a restart:

- `watch-<MAC>.jsonl`: one look on each line, 4 MiB and 14 older files
  (about 10 days).
- `events-<MAC>.jsonl`: one change on each line, 2 MiB and one older
  file.
- `capture-<MAC>-<n>.pcap`: the packets, 12 files of 8 MiB at most.
- `kept-<time>-<MAC>-...`: a copy of the records of each odd moment. When
  the device leaves the Wi-Fi or joins it again, when its address
  changes, or when a connection carries no data, the hub waits 30
  minutes. Then it copies the captures of the hour before (3 files at
  most), the looks and the events. The rotation does not remove these
  copies. The hub keeps 20 moments, and keeps none when the storage has
  less than 512 MiB free.

I do not have to look at the watch: the records stay. The page of the hub
on the home network lists them for download. DIY shows the last look, the
last changes and the odd moments.

I use the watch to find why my F5000LFP stops sending its numbers to the
Pecron cloud while the app shows it online.

## How it works

1. DIY sets up the hub. After the pairing, the card "Home hub" in DIY
   sends a sign-in to the hub, sealed with the pairing code (`command.go`).
   The hub signs in to the Pecron account one time. It gets the key of
   the local link of each station (`getAuthKey`) and the names of its
   fields (the data model of the product), and DIY shows the stations. The
   stations that I select in DIY go to `/etc/diy-hub.json` (mode 0600).
   The hub keeps no password. It keeps the token of the sign-in in its
   memory for 15 minutes, and no token in its config. `diy-hub setup`
   does the sign-in in a terminal.

   Some accounts do not have `getAuthKey` (the cloud answers 404), so no
   station gives its key. For such a station, DIY shows **Make a new
   key**: the hub asks the cloud for a new key (`regenerateAuthKey`) in
   the 15 minutes after the sign-in. The old key of the station stops.
   The hub asks only when I tap the key, one station at a time.
2. `diy-hub serve` finds the address of each station in the DHCP leases
   of the router: the device key of a station is its MAC address. It
   opens a TCP session to port 6607, logs in with the key, and asks for
   the state each 5 seconds. After an empty answer, it opens a new
   session.
3. The page of the hub (port 8787) gets each change as a server-sent
   event.
4. The hub seals the state of its stations with the pairing code
   (AES-256-GCM) and sends it to the relay of DIY. It sends each 5
   seconds while a page of DIY looks, else each 30 seconds. The relay
   cannot read it and keeps it in memory only.

The protocol of the stations comes from
[pecron-monitor](https://github.com/attractify-logan/pecron-monitor) (MIT
license): `protocol.py`, `local_transport.py` and `cloud_api.py`.

## Install on the router

The package `diy-hub_<version>_all.ipk` has the program (for ARM64) and
its service. On a GL.iNet router:

1. Open the admin panel (`http://192.168.8.1`), then **System >
   Advanced Settings**, and go to LuCI. If LuCI is not installed, the
   panel shows a button that installs it.
2. In LuCI, open **System > Software**, tap **Upload Package…**, select
   the file, and tap **Upload**, then **Install**.
3. Open `http://192.168.8.1:8787` on a phone or a computer of the home
   network. The firewall of the router does not let the internet open
   this port.
4. On that page, tap **Open DIY**: DIY pairs with the hub.
5. In DIY, add the hub to the room of the router: open the room, tap
   **Item**, and pick **Home hub**. The hub is a device in the room, as
   the other devices. Its panel has the card "Home hub".
6. On that card, under **Add devices from an account**, type the email and the password of the Pecron account, tap
   **Find devices**, select the stations, and tap **Link to the hub**.
   For a station with no key, tap **Make a new key** first.

The package starts the service, and starts it again at each boot. The
firmware of the router must use opkg (OpenWrt 24.10 and before, and the
GL.iNet firmware that is not "op25"). The config stays after a firmware
upgrade (`/etc/sysupgrade.conf`), but the package does not: install it
again after an upgrade.

With SSH, `opkg install /tmp/diy-hub_<version>_all.ipk` does the same as
step 2.

The link of **Open DIY** has the pairing code after `#`, which the
browser does not send to DIY. Keep the link private: it is the key of
the hub. **Make a new link** makes a new code; the devices that you
paired before then stop seeing the hub.

The page answers only a name of the home network (an address of the
LAN, a name with no dot, or a name in `.lan`, `.local` or `.home.arpa`),
so that a site on the internet cannot read it through the browser. A new
link and an update accept only a request of JSON from the page itself.

## Updates

The hub updates itself once in a day: 15 minutes after it starts, then
each 24 hours. It also updates when I ask: **Check for updates** on its
page, or **Update the hub** in the card "Home hub" of DIY. The second goes
through the relay: the relay tells the hub in its next answer
(`update: true`), in 30 seconds at most.

To stop the updates of the day, set `"auto_update": false` in
`/etc/diy-hub.json` and restart the hub
(`/etc/init.d/diy-hub restart`). A request still updates the hub.

The hub then reads the releases of `sntran/DIY` on GitHub, and takes the
newest release `diy-hub-v<version>` with a higher version than its own (no
draft, no prerelease). It downloads `diy-hub-linux-arm64` over HTTPS and
checks its SHA-256 with the file `SHA256SUMS` of the release. It runs
`diy-hub version` on the new file before it puts it in place, keeps the old
program as `/usr/bin/diy-hub.old`, and stops. The service starts the new
program.

The relay can only ask the hub to look: the hub takes a program only from
a release of the repository. So the hub trusts the GitHub account that
makes the releases. A release comes from the workflow "diy-hub release"
(`.github/workflows/diy-hub.yml`), which I start in GitHub with the
version.

If a new program does not start, put the old one back with SSH:
`mv /usr/bin/diy-hub.old /usr/bin/diy-hub && /etc/init.d/diy-hub restart`.

A build with no version (`dev`) does not update itself.

## Another address of the app

`diy-hub pair -site https://…` sends the state to a different address of
the app, for example the preview of a branch; restart the service after
it (`/etc/init.d/diy-hub restart`).

To see the log: `logread -e diy-hub`.

## Config

`/etc/diy-hub.json`:

| Key | Default | What |
|---|---|---|
| `listen` | `:8787` | The address of the page |
| `interval_seconds` | `5` | The time between two reads (2 or more) |
| `leases_file` | `/tmp/dhcp.leases` | The DHCP leases of the router |
| `site` | (empty: `https://diy.mkfifo.com`) | The app that gets the sealed state |
| `pairing_code` | (made at the first start) | The key of the seal; with none, nothing goes out |
| `devices[].ip` | (from the leases) | A fixed address of a station |
| `watch` | (none) | The devices that the hub watches from the router (`key`: the MAC address) |
| `data_dir` | `/root/diy-hub` | The folder of the records and the captures of the watch |

## Build and test

```sh
go test -race -cover ./...
CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -trimpath -ldflags "-s -w -X main.version=0.2.0" -o diy-hub-linux-arm64 .
sh openwrt/build-ipk.sh 0.2.0 diy-hub-linux-arm64 .
```

A build for a test of a preview of the app gives its address:
`-X main.DefaultSite=https://feat-home-hub-diy.mkfifo.workers.dev`.

The tests use a fake station that follows the protocol of pecron-monitor,
and a fake relay with the checks of `relay.js`. They do not replace a
check with a real station.
