#!/bin/sh
# Installs diy-hub on an OpenWrt router with an ARM64 processor (for
# example a GL.iNet Flint 2). Run it on the router, as root:
#
#   sh install.sh             # downloads the program from the release
#   sh install.sh FILE        # uses a copy of the program on the router
#
# It checks the program, and installs the service. Then run "diy-hub
# setup" one time, and start the service.
set -eu

VERSION="0.1.0"
URL="https://github.com/sntran/DIY/releases/download/diy-hub-v${VERSION}/diy-hub-linux-arm64"
SHA256="47e542ca3aa94422ccc962ae3578d24e88c79851ba156cff8baa5b06a71945a2"

case "$(uname -m)" in
	aarch64) ;;
	*) echo "This router has a $(uname -m) processor. The program is for aarch64." >&2; exit 1 ;;
esac

tmp="/tmp/diy-hub.new"
if [ -n "${1:-}" ]; then
	cp "$1" "$tmp"
elif command -v curl >/dev/null 2>&1; then
	curl -fsSL -o "$tmp" "$URL"
else
	wget -q -O "$tmp" "$URL"
fi
echo "$SHA256  $tmp" | sha256sum -c -
install -m 0755 "$tmp" /usr/bin/diy-hub 2>/dev/null || { cp "$tmp" /usr/bin/diy-hub; chmod 0755 /usr/bin/diy-hub; }
rm -f "$tmp"

# The service (the same as diy-hub.init).
cat > /etc/init.d/diy-hub <<'INIT'
#!/bin/sh /etc/rc.common
# The service of diy-hub on OpenWrt (procd). It starts at boot and
# starts again when it stops.

START=95
STOP=10
USE_PROCD=1

start_service() {
	procd_open_instance
	procd_set_param command /usr/bin/diy-hub serve -config /etc/diy-hub.json
	procd_set_param respawn 3600 5 0
	procd_set_param stdout 1
	procd_set_param stderr 1
	procd_close_instance
}
INIT
chmod 0755 /etc/init.d/diy-hub

# Keep the program and its config after a firmware upgrade.
for f in /usr/bin/diy-hub /etc/init.d/diy-hub /etc/diy-hub.json; do
	grep -qxF "$f" /etc/sysupgrade.conf 2>/dev/null || echo "$f" >> /etc/sysupgrade.conf
done

echo "Installed diy-hub $VERSION."
echo "Next: diy-hub setup"
echo "Then: diy-hub read"
echo "Then: /etc/init.d/diy-hub enable && /etc/init.d/diy-hub start"
