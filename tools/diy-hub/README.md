# diy-hub

The home hub of DIY. A small program at home reads my devices on the home
network, with no cloud, and shows them on a page of the home network. With
a pairing code, it also sends their state, sealed, to DIY, so that I see
them in my DIY house from anywhere. The design is in
[`docs/design.md`](../../docs/design.md) ("The home hub").

Today the hub reads Pecron power stations. I use it for my F5000LFP and my
two E3600LFPs. It runs on my router, a GL.iNet Flint 2 (OpenWrt, ARM64),
but it runs on any Linux computer of the home network.

The hub only reads. It sends no command that changes a setting of a
device.

## What each model gives

The Pecron app and the Pecron cloud get new numbers only when a station
sends them. An E3600LFP sends about each 20 minutes. The local link
(TCP port 6607) asks the station directly.

| Model | Local link | Source |
|---|---|---|
| F5000LFP | Battery, power in and out, AC and DC parts | [pecron-monitor #129](https://github.com/attractify-logan/pecron-monitor/issues/129) |
| E3600LFP | Not known. Early tests got only the settings, no power | [pecron-monitor #30](https://github.com/attractify-logan/pecron-monitor/issues/30) |

The page of the hub shows all the fields that each station sends, under
"All fields from the station". `diy-hub read` shows them in the terminal.

## How it works

1. `diy-hub setup` signs in to the Pecron account one time. It gets the
   key of the local link of each station (`getAuthKey`) and the names of
   its fields (the data model of the product). It also makes the pairing
   code of the hub. It writes all to `/etc/diy-hub.json` (mode 0600). It
   keeps no password and no token. It never asks for a new key of a
   station (`regenerateAuthKey`), because a new key can stop the link of
   the Pecron app.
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

Copy the program to the router from a computer of the home network (the
file `diy-hub-linux-arm64`; `-O` is for the SSH server of OpenWrt). The
password is the password of the admin panel of the router:

```sh
scp -O diy-hub-linux-arm64 root@192.168.8.1:/tmp/diy-hub
```

Then, on the router (`ssh root@192.168.8.1`):

```sh
curl -fsSL https://raw.githubusercontent.com/sntran/DIY/feat/home-hub/tools/diy-hub/openwrt/install.sh | sh -s -- /tmp/diy-hub
diy-hub setup      # the email and the password of the Pecron account
diy-hub read       # one read of each station: check the numbers
/etc/init.d/diy-hub enable
/etc/init.d/diy-hub start
```

The script checks the SHA-256 of the program before it installs it.
With no file, it downloads the program from the release
`diy-hub-v0.1.0` of the repository.

Then open `http://192.168.8.1:8787` on a phone of the home network. The
firewall of the router does not let the internet open this port.

To see the hub in DIY from anywhere, tap "See it in DIY from anywhere" on
that page. Or run `diy-hub pair`, and open its link on the phone. The
link has the pairing code after `#`, which the browser does not send to
DIY. Keep the code private: it is the key of the hub. `diy-hub pair -new`
makes a new code; the devices that you paired before then stop seeing
the hub. `diy-hub pair -site https://…` sends the state to a different
address of the app, for example the preview of a branch; restart the
service after it.

To see the log: `logread -e diy-hub`.

## Config

`/etc/diy-hub.json`:

| Key | Default | What |
|---|---|---|
| `listen` | `:8787` | The address of the page |
| `interval_seconds` | `5` | The time between two reads (2 or more) |
| `leases_file` | `/tmp/dhcp.leases` | The DHCP leases of the router |
| `site` | `https://diy.mkfifo.com` | The app that gets the sealed state |
| `pairing_code` | (from the setup) | The key of the seal; with none, nothing goes out |
| `devices[].ip` | (from the leases) | A fixed address of a station |

## Build and test

```sh
go test -race -cover ./...
CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -trimpath -ldflags "-s -w -X main.version=0.1.0" -o diy-hub-linux-arm64 .
```

The tests use a fake station that follows the protocol of pecron-monitor,
and a fake relay with the checks of `relay.js`. They do not replace a
check with a real station.
