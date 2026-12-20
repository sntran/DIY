#!/bin/sh
# Installs diy-hub on an OpenWrt router with an ARM64 processor (for
# example a GL.iNet Flint 2). Run it on the router, as root:
#
#   sh install.sh
#
# It downloads the program, checks it, and installs the service. Then run
# "diy-hub setup" one time, and start the service.
set -eu

VERSION="0.1.0"
URL="https://github.com/sntran/diy/releases/download/diy-hub-v${VERSION}/diy-hub-linux-arm64"
SHA256="92044ae5db8d6e69f04aa2488648c62dbc3f659b4fe3b6c76bf3093c0c13e9fb"

case "$(uname -m)" in
	aarch64) ;;
	*) echo "This router has a $(uname -m) processor. The program is for aarch64." >&2; exit 1 ;;
esac

tmp="/tmp/diy-hub.new"
if command -v curl >/dev/null 2>&1; then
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
