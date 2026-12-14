#!/usr/bin/env bash
# build-images.sh: build the x04g boot and store images for one unit, from that unit's own backup.
#
#   tools/linux/x04g/build-images.sh -b <backup dir> [-o <out dir>] [-k <ssh public key>]
#
# <backup dir> holds the unit's stock boot.raw.img and super.raw.img (docs/install-x04g.md, step 1).
# The kernel in the boot image is that boot image's, byte for byte, and the Wi-Fi and Bluetooth files
# are taken out of that super image (extract-vendor.py): they are Xiaomi's and MediaTek's, so the
# images this makes are for this unit only and are never published.
#
# Everything else comes from the public repositories (tools/fetch-inputs.py, with checksums). The
# build itself runs in a Linux container (Dockerfile here) unless this already is Linux with the tools:
# set X04G_NATIVE=1 to build on the host.
#
# Writes <out dir>/techo5-x04g-boot.img and <out dir>/techo5-x04g-super.img, and prints their sha256.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
BACKUP=
OUT=$ROOT/bin
KEY=/dev/null
while [ $# -gt 0 ]; do
	case "$1" in
	-b) BACKUP=$2; shift 2;;
	-o) OUT=$2; shift 2;;
	-k) KEY=$2; shift 2;;
	*) echo "build-images: unknown argument $1" >&2; exit 1;;
	esac
done
[ -f "$BACKUP/boot.raw.img" ] && [ -f "$BACKUP/super.raw.img" ] ||
	{ echo "build-images: -b needs a folder holding boot.raw.img and super.raw.img" >&2; exit 1; }
[ -e "$KEY" ] || { echo "build-images: no key file $KEY" >&2; exit 1; }
mkdir -p "$OUT" "$ROOT/inputs"
cd "$ROOT"

echo "== public inputs"
python3 tools/fetch-inputs.py --device show
mkdir -p inputs/apks-x04g
python3 - <<'PY'
import importlib.util, sys
sys.path.insert(0, 'tools')
spec = importlib.util.spec_from_file_location('fi', 'tools/fetch-inputs.py')
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
for f in ('wpa_supplicant-2.11-r4.apk', 'libnl3-3.11.0-r0.apk'):
	m.get_apk(f, 'inputs/apks-x04g')
PY

echo "== this unit's Wi-Fi and Bluetooth files, from its own backup"
python3 -I tools/linux/x04g/extract-vendor.py "$BACKUP/super.raw.img" --out inputs/vendor-x04g.tar.gz
cp "$BACKUP/boot.raw.img" inputs/stock-boot.img
cp "$KEY" inputs/techo5-x04g-rescue.pub

build='
set -e
git config --global --add safe.directory /src
[ ! -e /usr/bin/newuidmap ] || mv /usr/bin/newuidmap /usr/bin/newuidmap.off
tools/linux/x04g/build-rootfs.sh -o bin/x04g-rootfs.tar.gz
KERNEL_IMAGE=/src/inputs/stock-boot.img tools/linux/x04g/build-boot.sh -o bin/x04g-boot.img
tools/linux/x04g/mkstore.sh -r bin/x04g-rootfs.tar.gz -o bin/x04g-super.img -s 120M -S good
'
if [ "${X04G_NATIVE:-}" = 1 ]; then
	echo "== building on this host"
	bash -c "$build"
else
	command -v docker >/dev/null || { echo "build-images: needs docker (or X04G_NATIVE=1 on a Linux host with the tools)" >&2; exit 1; }
	echo "== building in a container"
	docker build -q -t techo5-x04g-build "$HERE" >/dev/null
	docker run --rm --privileged -v "$ROOT":/src -w /src -e HOME=/tmp -e WORK=/tmp/x04g-build \
		-e GOFLAGS=-buildvcs=false -e GOTOOLCHAIN=auto techo5-x04g-build bash -c "$build"
fi
mv "$ROOT/bin/x04g-boot.img" "$OUT/techo5-x04g-boot.img"
mv "$ROOT/bin/x04g-super.img" "$OUT/techo5-x04g-super.img"
rm -f "$ROOT/bin/x04g-rootfs.tar.gz"
echo "== built"
for f in techo5-x04g-boot.img techo5-x04g-super.img; do
	echo "   $(shasum -a 256 "$OUT/$f" 2>/dev/null || sha256sum "$OUT/$f")"
done
