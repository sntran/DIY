#!/bin/sh
# Installs pecron-live on an OpenWrt router with an ARM64 processor (for
# example a GL.iNet Flint 2). Run it on the router, as root:
#
#   sh install.sh
#
# It downloads the program, checks it, and installs the service. Then run
# "pecron-live setup" one time, and start the service.
set -eu

VERSION="0.1.0"
URL="https://github.com/sntran/diy/releases/download/pecron-live-v${VERSION}/pecron-live-linux-arm64"
SHA256="9854f555635dc34b476df3b412b35546f74905b942a3766741a1ae54b25a4f54"

case "$(uname -m)" in
	aarch64) ;;
	*) echo "This router has a $(uname -m) processor. The program is for aarch64." >&2; exit 1 ;;
esac

tmp="/tmp/pecron-live.new"
if command -v curl >/dev/null 2>&1; then
	curl -fsSL -o "$tmp" "$URL"
else
	wget -q -O "$tmp" "$URL"
fi
echo "$SHA256  $tmp" | sha256sum -c -
install -m 0755 "$tmp" /usr/bin/pecron-live 2>/dev/null || { cp "$tmp" /usr/bin/pecron-live; chmod 0755 /usr/bin/pecron-live; }
rm -f "$tmp"

# The service (the same as pecron-live.init).
cat > /etc/init.d/pecron-live <<'INIT'
#!/bin/sh /etc/rc.common
# The service of pecron-live on OpenWrt (procd). It starts at boot and
# starts again when it stops.

START=95
STOP=10
USE_PROCD=1

start_service() {
	procd_open_instance
	procd_set_param command /usr/bin/pecron-live serve -config /etc/pecron-live.json
	procd_set_param respawn 3600 5 0
	procd_set_param stdout 1
	procd_set_param stderr 1
	procd_close_instance
}
INIT
chmod 0755 /etc/init.d/pecron-live

# Keep the program and its config after a firmware upgrade.
for f in /usr/bin/pecron-live /etc/init.d/pecron-live /etc/pecron-live.json; do
	grep -qxF "$f" /etc/sysupgrade.conf 2>/dev/null || echo "$f" >> /etc/sysupgrade.conf
done

echo "Installed pecron-live $VERSION."
echo "Next: pecron-live setup"
echo "Then: pecron-live read"
echo "Then: /etc/init.d/pecron-live enable && /etc/init.d/pecron-live start"
