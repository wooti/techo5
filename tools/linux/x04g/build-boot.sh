#!/usr/bin/env bash
# build-boot.sh: build the x04g boot image. It holds the unit's stock kernel, copied unchanged from its
# backup, and the techo5 initramfs that tools/linux/init-x04g and tools/linux/mkimage.py make for the
# other boards, with the x04g's apks and vendor files.
#
#   tools/linux/x04g/build-boot.sh [-o out.img] [-k authorized_keys]
#
# The initramfs carries slotctl and bootctl, so it boots a store on super (p24) through slotctl next;
# without slotctl its store branch would stay in rescue. The header is kept as the stock one has it
# (--keep-id: the stock id field at 576 is not the mkbootimg formula's, and nothing on the unit verifies
# it; vbmeta is inert and the bootloader is unlocked), with the standalone DTB block carried through
# (--dtb-block-from), so the bootloader sees the stock layout.
#
# The rescue's own Wi-Fi does not come up: the modules load, but the CONSYS co-processor is never
# initialized, so wlan0 does not appear. The WMT daemons and their bionic runtime that fix that do not
# fit the 16 MiB boot partition next to the stock kernel. Rescue access is the UART (TP30/TP29, 921600
# 8N1) and the USB serial gadget. The Wi-Fi comes up in the root filesystem slot, with the bring-up script.
#
# Needs python3, the unit's stock boot image (KERNEL_IMAGE, default ~/backups/x04g/boot.raw.img; check it
# against its backup's SHA256SUMS first), inputs/ (tools/fetch-inputs.py and inputs/apks-x04g), the
# vendor tarball from extract-vendor.py (inputs/vendor-x04g.tar.gz), and a rescue public key (-k, default
# inputs/techo5-x04g-rescue.pub; -k /dev/null or an empty file builds without one).
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
INPUTS=${TECHO5_INPUTS:-$ROOT/inputs}
KERNEL_IMAGE=${KERNEL_IMAGE:-$HOME/backups/x04g/boot.raw.img}
KEYS=${KEYS:-$INPUTS/techo5-x04g-rescue.pub}
OUT=
while [ $# -gt 0 ]; do
	case "$1" in
	-o) OUT=$2; shift 2;;
	-k) KEYS=$2; shift 2;;
	*) echo "build-boot: unknown argument $1" >&2; exit 1;;
	esac
done
[ -n "$OUT" ] || OUT=$ROOT/bin/techo5-x04g-boot.img
[ -f "$KERNEL_IMAGE" ] || { echo "build-boot: no $KERNEL_IMAGE (the verified backup's boot image)" >&2; exit 1; }
mini=$(ls "$INPUTS"/alpine-minirootfs-*-armv7.tar.gz | head -1)
[ -n "$mini" ] || { echo "build-boot: no alpine-minirootfs in $INPUTS (tools/fetch-inputs.py)" >&2; exit 1; }
for f in "$INPUTS"/apks/dropbear-*.apk "$INPUTS"/apks/iw-*.apk \
	 "$INPUTS"/apks/wireless-tools-*.apk "$INPUTS"/apks/wireless-tools-libs-*.apk \
	 "$INPUTS"/apks/dbus-libs-*.apk "$INPUTS"/apks/pcsc-lite-libs-*.apk \
	 "$INPUTS"/apks-x04g/wpa_supplicant-2.11-*.apk "$INPUTS"/apks-x04g/libnl3-3.11.0-*.apk \
	 "$INPUTS"/busybox.static; do
	[ -e "$f" ] || { echo "build-boot: missing $f (tools/fetch-inputs.py)" >&2; exit 1; }
done
# The unit's own modules and firmware, from tools/linux/x04g/extract-vendor.py.
vendor_tgz=$INPUTS/vendor-x04g.tar.gz
[ -f "$vendor_tgz" ] ||
	{ echo "build-boot: no $vendor_tgz (made by tools/linux/x04g/extract-vendor.py from your own super backup)" >&2; exit 1; }
V=$(mktemp -d)
trap 'rm -rf "$V"' EXIT
tar -xzf "$vendor_tgz" --no-same-owner -C "$V" --strip-components=1 vendor

echo "== building $OUT"
key=()
if [ -s "$KEYS" ]; then
	key=(--copy "$KEYS=/root/.ssh/authorized_keys")
else
	echo "== no rescue key ($KEYS): the rescue takes keys from userdata only"
fi
python3 "$ROOT/tools/linux/mkimage.py" \
	--kernel-image "$KERNEL_IMAGE" \
	--rootfs "$mini" \
	--init "$ROOT/tools/linux/init-x04g" \
	--add "$INPUTS/busybox.static=bin/busybox.static" \
	--apk "$(echo "$INPUTS"/apks/dropbear-*.apk)" \
	--apk "$(echo "$INPUTS"/apks/iw-*.apk)" \
	--apk "$(echo "$INPUTS"/apks/wireless-tools-3*.apk)" \
	--apk "$(echo "$INPUTS"/apks/wireless-tools-libs-*.apk)" \
	--apk "$(echo "$INPUTS"/apks/dbus-libs-*.apk)" \
	--apk "$(echo "$INPUTS"/apks/pcsc-lite-libs-*.apk)" \
	--apk "$(echo "$INPUTS"/apks-x04g/wpa_supplicant-2.11-*.apk)" \
	--apk "$(echo "$INPUTS"/apks-x04g/libnl3-3.11.0-*.apk)" \
	--add "$ROOT/tools/linux/techo5-lib.sh=lib/techo5-lib.sh" \
	--add "$ROOT/tools/linux/rootfs/etc/mdev.conf=etc/mdev.conf" \
	--add "$ROOT/tools/linux/slotctl=usr/local/sbin/slotctl" \
	--add "$ROOT/tools/linux/bootctl=usr/local/sbin/bootctl" \
	--add "$V/lib/modules/wmt_drv.ko=vendor/lib/modules/wmt_drv.ko" \
	--add "$V/lib/modules/wmt_chrdev_wifi.ko=vendor/lib/modules/wmt_chrdev_wifi.ko" \
	--add "$V/lib/modules/wlan_drv_gen2.ko=vendor/lib/modules/wlan_drv_gen2.ko" \
	--add "$V/firmware/WIFI_RAM_CODE_8167=vendor/firmware/WIFI_RAM_CODE_8167" \
	--add "$V/firmware/WMT_SOC.cfg=vendor/firmware/WMT_SOC.cfg" \
	--add "$V/firmware/ROMv2_lm_patch_1_0_hdr.bin=vendor/firmware/ROMv2_lm_patch_1_0_hdr.bin" \
	--add "$V/firmware/ROMv2_lm_patch_1_1_hdr.bin=vendor/firmware/ROMv2_lm_patch_1_1_hdr.bin" \
	${key[@]+"${key[@]}"} \
	--keep-id \
	--dtb-block-from "$KERNEL_IMAGE" \
	--max-size 16777216 \
	-o "$OUT"
echo "== built: $OUT ($(du -h "$OUT" | cut -f1))"
echo "== sha256: $(sha256sum "$OUT" | cut -d' ' -f1)"
