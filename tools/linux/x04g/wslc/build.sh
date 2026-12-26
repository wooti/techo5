#!/bin/bash
# The container half of build.ps1: builds both images for one clock. ../build-images.sh does the same
# with Docker, but needs --privileged, which WSLC does not have; here the container is already root, so
# the scripts' --inner halves run directly instead of through unshare. It builds a Linux-side clone of
# the last commit, so file modes, links and line endings are the repository's, not Windows'.
#
#   /src     this repository (read only)      /backup  the clock's backup (read only)
#   /out     where the images go              VERSION  the version to stamp
set -euo pipefail
export HOME=/tmp GOFLAGS=-buildvcs=false GOTOOLCHAIN=auto
umask 022
git config --global --add safe.directory '*'
git clone -q /src /work; cd /work
(cd echod && go vet -tags x04g ./internal/layout && go test -tags x04g ./internal/layout ./internal/hardware/buttons ./internal/hardware/speaker)
mkdir -p inputs/apks-x04g bin
python3 tools/fetch-inputs.py --device show
python3 - <<'PY'
import importlib.util, sys
sys.path.insert(0, 'tools')
spec = importlib.util.spec_from_file_location('fi', 'tools/fetch-inputs.py')
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
for f in ('wpa_supplicant-2.11-r4.apk', 'libnl3-3.11.0-r0.apk'):
    m.get_apk(f, 'inputs/apks-x04g')
PY
python3 tools/linux/x04g/extract-vendor.py /backup/super.raw.img --out inputs/vendor-x04g.tar.gz
cp /backup/boot.raw.img inputs/stock-boot.img
KERNEL_IMAGE=/work/inputs/stock-boot.img bash tools/linux/x04g/build-boot.sh -k /dev/null -o /work/bin/techo5-x04g-boot.img
bash tools/linux/x04g/build-rootfs.sh --inner -o /work/bin/rootfs.tar.gz -V "$VERSION" -w /tmp/b
bash tools/linux/x04g/mkstore.sh --inner -r /work/bin/rootfs.tar.gz -o /work/bin/techo5-x04g-super.img -w /tmp/s -s 120M -S good
cp bin/techo5-x04g-boot.img bin/techo5-x04g-super.img /out/
echo "built $VERSION from $(git rev-parse --short HEAD)"
