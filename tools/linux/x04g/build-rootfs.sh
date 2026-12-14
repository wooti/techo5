#!/usr/bin/env bash
# build-rootfs.sh: build the minimal x04g root filesystem tarball on the host.
#
#   tools/linux/x04g/build-rootfs.sh [-o out.tar.gz] [-V version] [-w workdir]
#
# This is not deploy-rootfs.sh --out: that needs qemu-user binfmt (to run the packages' armv7 trigger
# scripts on this host) and the release's optional binaries (shairport-sync, nqptp, ffmpeg, tailscaled).
# The x04g image leaves those out. The layout mirrors mkrootfs.sh's (the same overlays, the same state
# symlinks, the same tarball), so slotctl install and the initramfs's store branch
# (tools/linux/init-x04g) take it unchanged. The differences:
#
#   - apk runs with --no-scripts, because without qemu no trigger can run. Nothing in the minimal set
#     needs one: the CA bundle ships in the minirootfs, and there are no font caches or service
#     registrations to make. The package database is still written, so `apk add` works on the unit later.
#   - The wake word models are the same as the other Linux images: boot.sh copies stock files to
#     userdata at first boot and leaves existing models alone.
#   - The unit's own vendor tree comes in as inputs/vendor-x04g.tar.gz (made by extract-vendor.py): the
#     WMT modules and CONSYS firmware, and the three WMT daemons with the bionic runtime they run under.
#     They are Xiaomi's and MediaTek's, so the image is for that unit and is never published.
#   - The daemon is built with the x04g tag. Untagged screen builds can still detect the board from
#     T5_BOARD=x04g in device.conf.
#
# Needs go, tar, gzip, unshare (user namespaces), an armv7 C cross-compiler (WMT_CC, default
# arm-linux-gnueabi-gcc) and network for the Alpine packages. TECHO5_INPUTS (default inputs/) holds the
# minirootfs and the apks. tools/linux/x04g/build-images.sh runs this in a container.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
INPUTS=${TECHO5_INPUTS:-$ROOT/inputs}
GO=${GO:-go}
VERSION=${VERSION:-}
WORK=${WORK:-$HOME/techo5-x04g-build}
OUT=
INNER=
while [ $# -gt 0 ]; do
	case "$1" in
	-o) OUT=$2; shift 2;;
	-V) VERSION=$2; shift 2;;
	-w) WORK=$2; shift 2;;
	--inner) INNER=1; shift;;
	*) echo "build-rootfs: unknown argument $1" >&2; exit 1;;
	esac
done

# The version is stamped into the daemon like deploy-rootfs.sh's: 0.0.0-dev ranks
# below every release (update.ValidVersion), so an unstamped build never offers an
# update it could not serve.
[ -n "$VERSION" ] || VERSION="0.0.0-dev.$(git -C "$ROOT" rev-parse --short HEAD).$(date +%Y%m%d%H%M)"
[ -n "$OUT" ] || OUT=$ROOT/bin/techo5-x04g-rootfs-$VERSION.tar.gz

say() { echo "build-rootfs: $*"; }

if [ -z "$INNER" ]; then
	map=--map-auto; command -v newuidmap >/dev/null || map=
	exec unshare -Ur $map bash "$0" --inner -o "$OUT" -V "$VERSION" -w "$WORK"
fi

# --- The daemon and the probes, armv7 (the image's userspace is 32-bit ARM everywhere).
export GOOS=linux GOARCH=arm GOARM=7 CGO_ENABLED=0
pkg=github.com/HuskerMinion/techo5/echod/internal/layout
commit=$(git -C "$ROOT" rev-parse --short HEAD)
date=${BUILD_DATE:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}
say "building echod $VERSION ($commit)"
mkdir -p "$WORK/bin"
(cd "$ROOT/echod" && "$GO" build -tags x04g -trimpath \
	-ldflags "-s -w -X $pkg.Version=$VERSION -X $pkg.GitCommit=$commit -X $pkg.BuildDate=$date" \
	-o "$WORK/bin/techo5" ./cmd/echod)
# audioprobe lives in the daemon's module so it shares the daemon's ALSA code; fbprobe
# the root module's. Both are for the console: the sound card's PCM matrix and the panel read-out.
(cd "$ROOT/echod" && "$GO" build -trimpath -ldflags "-s -w" -o "$WORK/bin/audioprobe" ./cmd/audioprobe)
(cd "$ROOT" && "$GO" build -trimpath -ldflags "-s -w" -o "$WORK/bin/fbprobe" ./cmd/fbprobe)
unset GOOS GOARCH GOARM CGO_ENABLED

R=$WORK/root
rm -rf "$R"
mkdir -p "$R"
mini=$(ls "$INPUTS"/alpine-minirootfs-*-armv7.tar.gz | head -1)
[ "$(ls "$INPUTS"/alpine-minirootfs-*-armv7.tar.gz | wc -l)" -eq 1 ] ||
	{ echo "build-rootfs: more than one alpine-minirootfs-*-armv7.tar.gz in $INPUTS" >&2; exit 1; }
say "base: $(basename "$mini")"
# --no-same-owner: the namespace maps only this user (no newuidmap here), so the
# archive's other group ids (shadow's 42 and the like) cannot be set; the final tar
# forces root:root over everything anyway, and mkstore.sh's unpack relies on that.
tar -xzf "$mini" --no-same-owner -C "$R"
cp /etc/resolv.conf "$R/etc/resolv.conf"

# --- Packages: the minimal set off the repositories (packages-rootfs.txt trimmed to
# what boot.sh and the daemon actually need on this unit), then the pinned wpa_supplicant
# pair the unit's Wi-Fi runs with (the same 2.11 the boot image's rescue carries; inputs/apks-x04g,
# checksum-checked where fetch-inputs.py took them). apk resolves the wpa pair's
# dependencies (dbus-libs, pcsc-lite-libs, libssl3) from the repositories.
APK=$INPUTS/apk.static
pkgs="dropbear dropbear-scp iw wireless-tools wireless-regdb e2fsprogs e2fsprogs-extra tzdata alsa-utils iptables iptables-legacy"
say "apk add: $pkgs"
"$APK" --root "$R" --arch armv7 --no-cache --no-scripts add $pkgs
say "apk add (local): $(ls "$INPUTS"/apks-x04g/*.apk | xargs -n1 basename | tr '\n' ' ')"
"$APK" --root "$R" --arch armv7 --no-cache --no-scripts add "$INPUTS"/apks-x04g/*.apk
"$APK" --root "$R" --arch armv7 info -v | sort > "$R/etc/techo5-packages"

# --- The unit's own vendor tree: the WMT modules and CONSYS firmware, kept in the store
# at /store/vendor by boot.sh on the first boot. Development images only (mkrootfs.sh,
# VENDOR_TGZ): it is the chip makers' and Xiaomi's, not ours to publish.
vendor=$INPUTS/vendor-x04g.tar.gz
[ -f "$vendor" ] || { echo "build-rootfs: no $vendor (the unit's WMT modules, firmware and runtime: tools/linux/x04g/extract-vendor.py makes it from your own super backup)" >&2; exit 1; }
say "vendor tree: $(basename "$vendor")"
tar -xzf "$vendor" --no-same-owner -C "$R" vendor
wifi_in=$WORK/wifi-in
rm -rf "$wifi_in"; mkdir -p "$wifi_in"
tar -xzf "$vendor" --no-same-owner -C "$wifi_in" wifi
WIFI_MODULE=$(sed -n 's/^WIFI_MODULE=//p' "$HERE/overlay/etc/techo5/device.conf" | tr -d '\r"')
[ -e "$R$WIFI_MODULE" ] || { echo "build-rootfs: vendor tree has no $WIFI_MODULE" >&2; exit 1; }

# --- Our binaries and scripts (mkrootfs.sh's install list, trimmed to the minimal set).
install -d "$R/usr/local/bin" "$R/usr/local/sbin" "$R/lib"
for b in techo5 audioprobe fbprobe; do
	install -m 755 "$WORK/bin/$b" "$R/usr/local/bin/$b"
done
install -m 755 "$ROOT/tools/linux/slotctl" "$R/usr/local/sbin/slotctl"
install -m 755 "$ROOT/tools/linux/bootctl" "$R/usr/local/sbin/bootctl"
install -m 644 "$ROOT/tools/linux/techo5-lib.sh" "$R/lib/techo5-lib.sh"

# The standard set from fetch-inputs.py, including the default Alexa model.
for model in alexa okay_nabu hey_jarvis hey_mycroft; do
	for ext in json tflite; do
		[ -s "$INPUTS/models/$model.$ext" ] ||
			{ echo "build-rootfs: missing models/$model.$ext; populate inputs with tools/fetch-inputs.py" >&2; exit 1; }
	done
done
install -d "$R/usr/share/techo5/models"
for model in "$INPUTS"/models/*.tflite; do
	case "${model##*/}" in terminator.tflite) continue ;; esac
	install -m 644 "$model" "${model%.tflite}.json" "$R/usr/share/techo5/models/"
done

# --- The CONSYS Wi-Fi bring-up: the script (tools/linux/x04g-wifi-bringup.sh), the three WMT daemons,
# and the minimal 32-bit armv7 bionic runtime they run under (inputs/vendor-x04g.tar.gz, from
# extract-vendor.py). The daemons are Android bionic ELF32 ARM binaries whose interpreter is
# /system/bin/linker; the imported linker runs them with LD_LIBRARY_PATH at the imported libs (the
# bring-up script's android() wrapper).
say "Wi-Fi bring-up: daemons + bionic runtime"
install -d "$R/usr/lib/techo5/wifi/bin" "$R/usr/lib/techo5/wifi/system/bin" "$R/usr/lib/techo5/wifi/system/lib"
install -m 755 "$ROOT/tools/linux/x04g-wifi-bringup.sh" "$R/usr/lib/techo5/wifi/bringup.sh"
install -m 755 "$wifi_in"/wifi/bin/* "$R/usr/lib/techo5/wifi/bin/"
install -m 755 "$wifi_in"/wifi/system/bin/linker "$R/usr/lib/techo5/wifi/system/bin/linker"
install -m 644 "$wifi_in"/wifi/system/lib/*.so "$R/usr/lib/techo5/wifi/system/lib/"
"${WMT_CC:-arm-linux-gnueabi-gcc}" -march=armv7-a -O2 -fPIC -ffreestanding \
	-fno-stack-protector -nostdlib -shared -Wl,--no-undefined \
	-Wl,-soname,libtecho5-wmt-properties.so -o "$R/usr/lib/techo5/wifi/system/lib/libtecho5-wmt-properties.so" \
	"$HERE/wmt-properties.c"

# --- Overlays: the repo's rootfs, then the board's (device.conf), as deploy-rootfs.sh
# stacks DEVICE_OVERLAY. Linux checkouts are LF already, so no CRLF pass over them.
say "overlay"
cp -r "$ROOT/tools/linux/rootfs/." "$R/"
cp -r "$HERE/overlay/." "$R/"
chmod 755 "$R"/etc/techo5/*.sh "$R"/usr/local/sbin/*
find "$R/etc/techo5" "$R/usr/local/sbin" "$R/lib/techo5-lib.sh" -type f -exec sed -i 's/\r$//' {} + 2>/dev/null || true

# --- State that must survive an image change lives on userdata (mkrootfs.sh's fixes).
rm -rf "$R/etc/dropbear"
ln -s /data/techo5-linux/dropbear "$R/etc/dropbear"
rm -f "$R/etc/resolv.conf"
ln -s /run/resolv.conf "$R/etc/resolv.conf"
rm -f "$R/etc/hosts"
ln -s /run/hosts "$R/etc/hosts"
rm -rf "$R/root/.ssh"
ln -s /data/techo5-linux/state/ssh "$R/root/.ssh"
sed -i 's|^root:[^:]*:|root:*:|' "$R/etc/shadow"
# Clock: the zone is the unit's, not the image's (echod writes it from Home Assistant);
# boot.sh creates the links from default-timezone on a unit that has none yet.
echo UTC > "$R/etc/techo5/default-timezone"
rm -f "$R/etc/localtime" "$R/etc/timezone"
ln -s /data/techo5-linux/state/localtime "$R/etc/localtime"
ln -s /data/techo5-linux/state/timezone "$R/etc/timezone"

# A package script or trigger that apk ran without /dev mounted leaves a regular file at
# $R/dev/null; clear /dev so the archive carries an empty directory.
rm -rf "$R/dev"
mkdir -p "$R/store" "$R/data" "$R/run" "$R/proc" "$R/sys" "$R/dev" "$R/tmp" "$R/newroot"
chmod 1777 "$R/tmp"

# The daemon's version line: the daemon cannot be run here (no qemu), so the line is
# written from the stamp the build put in it, which is the same string `techo5 --version` says.
echo "techo5 rootfs $VERSION built $(date -u '+%Y-%m-%dT%H:%MZ'), daemon $VERSION ($commit, $date)" > "$R/etc/techo5-release"

say "packing"
rm -f "$OUT"
mkdir -p "$(dirname "$OUT")"
# Root-owned, numerically: the unit unpacks it with busybox tar as root.
tar -czf "$OUT" --owner=0 --group=0 --numeric-owner -C "$R" .
say "$OUT: $(du -h "$OUT" | cut -f1) ($(du -sh "$R" | cut -f1) unpacked)"
say "sha256: $(sha256sum "$OUT" | cut -d' ' -f1)"
