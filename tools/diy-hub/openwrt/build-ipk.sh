#!/bin/sh
# Makes the OpenWrt package of diy-hub, for the "Upload Package" button
# of LuCI (System > Software) or for opkg:
#
#   sh openwrt/build-ipk.sh VERSION BINARY OUT_DIR
#
# BINARY is the program for linux/arm64. The package is a gzip tar with
# debian-binary, control.tar.gz and data.tar.gz, as OpenWrt makes it.
set -eu

version="$1"
binary="$2"
# The full path of the output folder: the package is made in another folder.
out="$(mkdir -p "$3" && cd "$3" && pwd)"
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/data/usr/bin" "$work/data/etc/init.d" "$work/control"
cp "$binary" "$work/data/usr/bin/diy-hub"
cp "$here/diy-hub.init" "$work/data/etc/init.d/diy-hub"
chmod 0755 "$work/data/usr/bin/diy-hub" "$work/data/etc/init.d/diy-hub"

size="$(wc -c < "$binary" | tr -d ' ')"
cat > "$work/control/control" <<CONTROL
Package: diy-hub
Version: $version
Architecture: all
Installed-Size: $size
Maintainer: Son Tran-Nguyen
Section: utils
Description: The home hub of DIY. It reads Pecron power stations on the
 home network, shows them on a page (port 8787), and sends their state,
 sealed, to DIY.
CONTROL
for f in preinst postinst prerm; do
	cp "$here/$f" "$work/control/$f"
	chmod 0755 "$work/control/$f"
done
echo "2.0" > "$work/debian-binary"

opts="--owner=0 --group=0 --numeric-owner --sort=name --mtime=@0"
(cd "$work/data" && tar $opts -czf "$work/data.tar.gz" ./)
(cd "$work/control" && tar $opts -czf "$work/control.tar.gz" ./)
pkg="$out/diy-hub_${version}_all.ipk"
(cd "$work" && tar $opts -czf "$pkg" ./debian-binary ./data.tar.gz ./control.tar.gz)
echo "$pkg"
