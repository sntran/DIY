# pecron-live

A live page for Pecron power stations. A small program reads each station
over the home Wi-Fi, with no cloud, and shows a web page on the home
network. The page updates every 5 seconds.

I use it for my F5000LFP and my two E3600LFPs. It runs on my router, a
GL.iNet Flint 2 (OpenWrt, ARM64), but it runs on any Linux computer of the
home network.

The program only reads. It sends no command that changes a setting of a
station.

## What each model gives

The Pecron app and the Pecron cloud get new numbers only when a station
sends them. An E3600LFP sends about each 20 minutes. The local link
(TCP port 6607) asks the station directly.

| Model | Local link | Source |
|---|---|---|
| F5000LFP | Battery, power in and out, AC and DC parts | [pecron-monitor #129](https://github.com/attractify-logan/pecron-monitor/issues/129) |
| E3600LFP | Not known. Early tests got only the settings, no power | [pecron-monitor #30](https://github.com/attractify-logan/pecron-monitor/issues/30) |

The page shows all the fields that each station sends, under "All fields
from the station". Use `pecron-live read` to see them in the terminal.

## How it works

1. `pecron-live setup` signs in to the Pecron account one time. It gets
   the key of the local link of each station (`getAuthKey`) and the names
   of its fields (the data model of the product). It writes them to
   `/etc/pecron-live.json` (mode 0600). It keeps no password and no
   token. It never asks for a new key (`regenerateAuthKey`), because a new
   key can stop the link of the Pecron app.
2. `pecron-live serve` finds the address of each station in the DHCP
   leases of the router: the device key of a station is its MAC address.
   It opens a TCP session to port 6607, logs in with the key, and asks for
   the state each 5 seconds. After an empty answer, it opens a new
   session.
3. The page (port 8787) gets each change as a server-sent event.

The protocol comes from
[pecron-monitor](https://github.com/attractify-logan/pecron-monitor) (MIT
license): `protocol.py`, `local_transport.py` and `cloud_api.py`.

## Install on the router

Connect to the router with SSH (`ssh root@192.168.8.1`, with the password
of the admin panel). Then:

```sh
curl -fsSL https://raw.githubusercontent.com/sntran/diy/feat/pecron-live/tools/pecron-live/openwrt/install.sh | sh
pecron-live setup      # the email and the password of the Pecron account
pecron-live read       # one read of each station: check the numbers
/etc/init.d/pecron-live enable
/etc/init.d/pecron-live start
```

Then open `http://192.168.8.1:8787` on a phone or a computer of the home
network. The firewall of the router does not let the internet open this
port.

To see the log: `logread -e pecron-live`.

## Config

`/etc/pecron-live.json`:

| Key | Default | What |
|---|---|---|
| `listen` | `:8787` | The address of the page |
| `interval_seconds` | `5` | The time between two reads (2 or more) |
| `leases_file` | `/tmp/dhcp.leases` | The DHCP leases of the router |
| `devices[].ip` | (from the leases) | A fixed address of a station |

## Build and test

```sh
go test -race -cover ./...
CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -trimpath -ldflags "-s -w -X main.version=0.1.0" -o pecron-live-linux-arm64 .
```

The tests use a fake station that follows the protocol of pecron-monitor.
They do not replace a check with a real station.
