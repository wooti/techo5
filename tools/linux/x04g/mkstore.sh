#!/bin/bash
# mkstore.sh: the techo5-store image for the super partition (p24, 1.5 GiB) of the Xiaomi Mi Smart
# Clock (x04g): two slots on one ext4 filesystem, as slotctl has it.
#
#   mkstore.sh -r <rootfs.tar.gz> -o <super.img> [-w <workdir>] [-s <size>] [-S <slot a state>]
#
# The unit boots from the boot partition (p7): the stock 4.14 kernel (kept byte-identical)
# plus the techo5 initramfs (tools/linux/init-x04g), which mounts this filesystem at
# /store and pivots into the active slot (slotctl next). The image therefore carries no
# /init and no rescue environment of its own (the initramfs is the rescue). The image is built small
# (120 MiB fits one fastboot transfer) and boot.sh grows the filesystem to the partition on first boot
# (STORE_GROW in device.conf).
#
# What it makes:
#   /.techo5-store        the store marker, naming the board (board=x04g): slotctl then
#                         installs only an x04g rootfs into the other slot
#   /active               a
#   /slots/a              the root filesystem, from <rootfs.tar.gz>
#   /slots/a.state        "trial 3" by default: the first boot takes a try, and the slot
#                         commits once the daemon has run five minutes (etc/techo5/boot.sh);
#                         -S good installs it already committed
#
# <rootfs.tar.gz> comes from tools/linux/x04g/build-rootfs.sh (or deploy-rootfs.sh with
# DEVICE_OVERLAY=tools/linux/x04g/overlay, where that is runnable).
#
# Host side: e2fsprogs (mke2fs, e2fsck) and a user namespace (unshare -Ur) so the files
# are root-owned without sudo. Nothing from the image is run, so no qemu is needed.
# The filesystem has the feature set athena's store uses, which MediaTek vendor kernels mount.
set -euo pipefail
# Modes come from the repo, not the host's umask (Ubuntu's default 002 gives group write).
umask 022

HERE=$(cd "$(dirname "$0")" && pwd)
ROOTFS=; OUT=; WORK=$HOME/techo5-x04g-store; SIZE=1536M; STATE="trial 3"
INNER=
while [ $# -gt 0 ]; do
	case "$1" in
	-r) ROOTFS=$2; shift 2;;
	-o) OUT=$2; shift 2;;
	-w) WORK=$2; shift 2;;
	-s) SIZE=$2; shift 2;;
	-S) STATE=$2; shift 2;;
	--inner) INNER=1; shift;;
	*) echo "mkstore: unknown argument $1" >&2; exit 1;;
	esac
done
[ -n "$ROOTFS" ] && [ -n "$OUT" ] || {
	echo "usage: mkstore.sh -r rootfs.tar.gz -o super.img [-w workdir] [-s size] [-S 'good'|'trial N']" >&2; exit 1; }
case "$STATE" in good|"trial "[0-9]) ;; *) echo "mkstore: slot state must be good or 'trial N'" >&2; exit 1;; esac
say() { echo "mkstore: $*"; }

if [ -z "$INNER" ]; then
	map=--map-auto; command -v newuidmap >/dev/null || map=
	# Files owned by root in the image without sudo.
	exec unshare -Ur $map bash "$0" --inner -r "$ROOTFS" -o "$OUT" -w "$WORK" -s "$SIZE" -S "$STATE"
fi

R=$WORK/root
S=$WORK/slot-a
rm -rf "$WORK"
mkdir -p "$R/slots" "$S"

say "slot a from $(basename "$ROOTFS")"
tar -xzf "$ROOTFS" -C "$S"
for f in sbin/init usr/local/bin/techo5 etc/techo5/boot.sh etc/inittab store; do
	[ -e "$S/$f" ] || [ -L "$S/$f" ] || { echo "mkstore: not a techo5 rootfs: $f missing" >&2; exit 1; }
done
grep -qx 'T5_BOARD=x04g' "$S/etc/techo5/device.conf" 2>/dev/null ||
	{ echo "mkstore: the rootfs has no x04g device.conf (build it with tools/linux/x04g/build-rootfs.sh)" >&2; exit 1; }
mv "$S" "$R/slots/a"

say "store: marker, active, state"
echo board=x04g > "$R/.techo5-store"
echo a > "$R/active"
printf '%s\n' "$STATE" > "$R/slots/a.state"

# Size: the contents plus room for slot b's files and the store's own writes; inodes
# likewise. -s says the size; the default fills the partition (super is 1610612736
# bytes = 1536 MiB), which is what leaves room for the second slot.
used=$(du -s --block-size=1M "$R" | cut -f1)
files=$(find "$R" | wc -l)
inodes=$(( files * 13 / 10 + 4096 ))
say "contents ${used} MiB, $files entries; image $SIZE, $inodes inodes"
mkdir -p "$(dirname "$OUT")"
rm -f "$OUT"
# lazy_itable_init=0: every inode table is written and marked zeroed, as in athena's store, so the flash
# is predictable and no kernel has to zero it later.
mke2fs -q -t ext4 -b 4096 -I 256 -N "$inodes" -L techo5-store -m 0 \
	-O none,ext_attr,resize_inode,dir_index,filetype,extent,sparse_super,large_file,huge_file,uninit_bg,dir_nlink,extra_isize \
	-E root_owner=0:0,lazy_itable_init=0 -d "$R" "$OUT" "$SIZE"
e2fsck -fn "$OUT" >/dev/null
say "fsck clean; $(dumpe2fs -h "$OUT" 2>/dev/null | grep -E '^Filesystem features' | tr -s ' ')"
say "$OUT: $(du -h --apparent-size "$OUT" | cut -f1) apparent, $(du -h "$OUT" | cut -f1) on disk"
