#!/usr/bin/env python3
"""Take the Mi Smart Clock's Wi-Fi and Bluetooth files out of its own stock `super` backup.

    python3 tools/linux/x04g/extract-vendor.py x04g-backup/super.raw.img
    python3 tools/linux/x04g/extract-vendor.py super.raw.img --out inputs/vendor-x04g.tar.gz
    python3 tools/linux/x04g/extract-vendor.py super.raw.img --list

The firmware, kernel modules and Android runtime the Wi-Fi and Bluetooth bring-up uses are Xiaomi's and
MediaTek's, so the repository and its releases do not carry them. They are on the unit: the stock `super`
partition holds the `vendor` and `system` volumes as an Android dynamic-partition image. This reads that
image (nothing else, and only for reading) and writes the few files the build needs into a tarball laid
out as the build wants them: vendor/ (the modules and firmware, which the store keeps), and wifi/ (the
three WMT daemons and the bionic runtime they run under).

Standard library only. The image is untrusted input: sizes are checked before anything is read, and
only the files named below are ever written out, to names fixed here, never to names the image gives.
"""
import argparse
import hashlib
import io
import os
import struct
import sys
import tarfile

LP_GEOMETRY = 4096
LP_METADATA = LP_GEOMETRY * 3
LP_HEADER_MAGIC = 0x414C5030
LP_GEOMETRY_MAGIC = 0x616C4467
MAX_FILE = 16 << 20

# (volume, path in that volume, path in the tarball). The Android runtime is the system volume's: the
# stock Android 10 keeps its bionic in the flattened runtime APEX.
FILES = [
    ('vendor', '/lib/modules/wmt_drv.ko', 'vendor/lib/modules/wmt_drv.ko'),
    ('vendor', '/lib/modules/wmt_chrdev_wifi.ko', 'vendor/lib/modules/wmt_chrdev_wifi.ko'),
    ('vendor', '/lib/modules/wlan_drv_gen2.ko', 'vendor/lib/modules/wlan_drv_gen2.ko'),
    ('vendor', '/lib/modules/bt_drv.ko', 'vendor/lib/modules/bt_drv.ko'),
    ('vendor', '/firmware/WMT_SOC.cfg', 'vendor/firmware/WMT_SOC.cfg'),
    ('vendor', '/firmware/ROMv2_lm_patch_1_0_hdr.bin', 'vendor/firmware/ROMv2_lm_patch_1_0_hdr.bin'),
    ('vendor', '/firmware/ROMv2_lm_patch_1_1_hdr.bin', 'vendor/firmware/ROMv2_lm_patch_1_1_hdr.bin'),
    ('vendor', '/firmware/WIFI_RAM_CODE_8167', 'vendor/firmware/WIFI_RAM_CODE_8167'),
    ('vendor', '/bin/wmt_launcher', 'wifi/bin/wmt_launcher'),
    ('vendor', '/bin/wmt_loader', 'wifi/bin/wmt_loader'),
    ('vendor', '/bin/wlan_assistant', 'wifi/bin/wlan_assistant'),
    ('system', '/system/apex/com.android.runtime.release/bin/linker', 'wifi/system/bin/linker'),
    ('system', '/system/apex/com.android.runtime.release/lib/bionic/libc.so', 'wifi/system/lib/libc.so'),
    ('system', '/system/apex/com.android.runtime.release/lib/bionic/libdl.so', 'wifi/system/lib/libdl.so'),
    ('system', '/system/apex/com.android.runtime.release/lib/bionic/libm.so', 'wifi/system/lib/libm.so'),
    ('system', '/system/lib/libbase.so', 'wifi/system/lib/libbase.so'),
    ('system', '/system/lib/libc++.so', 'wifi/system/lib/libc++.so'),
    ('system', '/system/lib/libcutils.so', 'wifi/system/lib/libcutils.so'),
    ('system', '/system/lib/liblog.so', 'wifi/system/lib/liblog.so'),
    ('system', '/system/lib/vndk-29/libnl.so', 'wifi/system/lib/libnl.so'),
]


# Where a generic system image (LineageOS 20) in place of the stock system keeps the runtime APEX.
ALTERNATES = {
    '/system/apex/com.android.runtime.release/': '/system/system_ext/apex/com.android.runtime/',
    '/system/lib/vndk-29/': '/system/system_ext/apex/com.android.vndk.v29/lib/',
}


class Bad(Exception):
    pass


def logical_volumes(f, size):
    f.seek(LP_GEOMETRY)
    g = f.read(52)
    if len(g) < 52 or struct.unpack('<I', g[:4])[0] != LP_GEOMETRY_MAGIC:
        raise Bad('not an Android super image (no LP geometry)')
    f.seek(LP_METADATA)
    h = f.read(256)
    magic, _, _, hsize = struct.unpack('<IHHI', h[:12])
    if magic != LP_HEADER_MAGIC:
        raise Bad('no LP metadata header')
    tables = []
    for i in range(4):
        tables.append(struct.unpack('<III', h[0x50 + 12 * i:0x50 + 12 * i + 12]))
    tbl_size = struct.unpack('<I', h[44:48])[0]
    if tbl_size > 1 << 20:
        raise Bad('implausible LP table size')
    f.seek(LP_METADATA + hsize)
    body = f.read(tbl_size)
    parts, exts = [], []
    for off, n, esz in (tables[0],):
        for i in range(n):
            r = body[off + i * esz:][:esz]
            parts.append((r[:36].split(b'\0')[0].decode('ascii', 'replace'),) + struct.unpack('<III', r[40:52]))
    off, n, esz = tables[1]
    for i in range(n):
        r = body[off + i * esz:][:esz]
        ns, tt, td, bi = struct.unpack('<QIQI', r[:24])
        if tt != 0:
            raise Bad('unexpected LP extent type')
        if (td + ns) * 512 > size:
            raise Bad('an LP extent runs past the end of the image')
        exts.append((td * 512, ns * 512))
    vols = {}
    for name, first, num, _grp in parts:
        base = name[:-2] if name.endswith(('_a', '_b')) else name
        vols.setdefault(base, []).append(exts[first:first + num])
    return {k: v[0] for k, v in vols.items()}


class Volume:
    """One logical partition: a list of (offset in the image, length) extents read as one device."""

    def __init__(self, f, extents):
        self.f, self.extents = f, extents
        self.size = sum(n for _, n in extents)

    def read(self, pos, n):
        out = b''
        for off, ln in self.extents:
            if pos >= ln:
                pos -= ln
                continue
            take = min(n, ln - pos)
            self.f.seek(off + pos)
            out += self.f.read(take)
            n -= take
            pos = 0
            if n == 0:
                break
        return out


class Ext4:
    def __init__(self, vol):
        self.v = vol
        sb = vol.read(1024, 1024)
        if struct.unpack('<H', sb[56:58])[0] != 0xEF53:
            raise Bad('volume is not ext4 (erofs and others are not read here)')
        self.block = 1024 << struct.unpack('<I', sb[24:28])[0]
        if self.block > 65536:
            raise Bad('implausible ext4 block size')
        self.ipg = struct.unpack('<I', sb[40:44])[0]
        self.isize = struct.unpack('<H', sb[88:90])[0]
        feat_incompat = struct.unpack('<I', sb[96:100])[0]
        self.desc = struct.unpack('<H', sb[254:256])[0] if feat_incompat & 0x80 else 32
        self.desc = self.desc or 32
        first = 2 if self.block == 1024 else 1
        self.gd = vol.read(first * self.block, 1 << 20)

    def inode(self, n):
        g, i = divmod(n - 1, self.ipg)
        d = self.gd[g * self.desc:][:self.desc]
        table = struct.unpack('<I', d[8:12])[0]
        if self.desc >= 64:
            table |= struct.unpack('<I', d[40:44])[0] << 32
        return self.v.read(table * self.block + i * self.isize, self.isize)

    def blocks(self, ino):
        mode, size_lo = struct.unpack('<HxxI', ino[:8])[0], struct.unpack('<I', ino[4:8])[0]
        flags = struct.unpack('<I', ino[32:36])[0]
        size = size_lo | (struct.unpack('<I', ino[108:112])[0] << 32)
        iblock = ino[40:100]
        if not flags & 0x80000:
            raise Bad('file uses block maps, which are not read here')
        return mode, size, self._extents(iblock, 0)

    def _extents(self, node, depth_seen):
        magic, entries, _max, depth = struct.unpack('<HHHH', node[:8])
        if magic != 0xF30A or depth_seen > 5:
            raise Bad('bad extent tree')
        out = []
        for k in range(entries):
            e = node[12 + 12 * k:][:12]
            if depth == 0:
                lblk, ln, hi, lo = struct.unpack('<IHHI', e)
                ln = ln - 32768 if ln > 32768 else ln
                out.append((lblk, ln, (hi << 32) | lo))
            else:
                _lblk, lo, hi, _ = struct.unpack('<IIHH', e)
                child = self.v.read(((hi << 32) | lo) * self.block, self.block)
                out.extend(self._extents(child, depth_seen + 1))
        return out

    def read_file(self, ino, limit=MAX_FILE):
        mode, size, ext = self.blocks(ino)
        if size > limit:
            raise Bad('file larger than the limit')
        data = bytearray(size)
        for lblk, ln, pblk in ext:
            start = lblk * self.block
            if start >= size:
                continue
            chunk = self.v.read(pblk * self.block, min(ln * self.block, size - start + self.block))
            data[start:start + len(chunk)] = chunk[:size - start]
        return mode, bytes(data)

    def lookup(self, path, depth=0):
        if depth > 8:
            raise Bad('too many symbolic links')
        cur = 2
        parts = [p for p in path.split('/') if p]
        for idx, name in enumerate(parts):
            ino = self.inode(cur)
            mode, data = self.read_file(ino, 1 << 24)
            if mode & 0xF000 != 0x4000:
                raise Bad('%s: not a directory' % name)
            nxt = None
            pos = 0
            while pos + 8 <= len(data):
                inum, rec, nlen = struct.unpack('<IHB', data[pos:pos + 7])
                if rec < 8:
                    break
                if inum and data[pos + 8:pos + 8 + nlen] == name.encode():
                    nxt = inum
                    break
                pos += rec
            if nxt is None:
                raise FileNotFoundError(path)
            cur = nxt
            child = self.inode(cur)
            if struct.unpack('<H', child[:2])[0] & 0xF000 == 0xA000:
                size = struct.unpack('<I', child[4:8])[0]
                target = child[40:40 + size] if size < 60 else self.read_file(child, 4096)[1]
                target = target.decode()
                rest = '/'.join(parts[idx + 1:])
                base = target if target.startswith('/') else '/'.join(parts[:idx] + [target])
                return self.lookup(base + ('/' + rest if rest else ''), depth + 1)
        return self.inode(cur)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('super_image', help="the unit's stock super partition, backed up raw (docs/install-x04g.md)")
    ap.add_argument('--out', default='inputs/vendor-x04g.tar.gz', help='tarball to write (default %(default)s)')
    ap.add_argument('--list', action='store_true', help='read and print the files with their sha256; write nothing')
    args = ap.parse_args()
    try:
        with open(args.super_image, 'rb') as f:
            size = os.fstat(f.fileno()).st_size
            vols = logical_volumes(f, size)
            fs = {}
            got = []
            for vol, src, dst in FILES:
                if vol not in vols:
                    raise Bad('the image has no %s volume' % vol)
                if vol not in fs:
                    fs[vol] = Ext4(Volume(f, vols[vol]))
                try:
                    try:
                        ino = fs[vol].lookup(src)
                    except FileNotFoundError:
                        other = next((new + src[len(old):] for old, new in ALTERNATES.items()
                                      if src.startswith(old)), None)
                        if other is None:
                            raise
                        ino = fs[vol].lookup(other)
                        print('note: %s taken from %s' % (src, other), file=sys.stderr)
                    mode, data = fs[vol].read_file(ino)
                except FileNotFoundError:
                    raise Bad('%s is not in the %s volume: is this the Mi Smart Clock\'s own image?' % (src, vol))
                if mode & 0xF000 != 0x8000 or not data:
                    raise Bad('%s is not a plain file' % src)
                got.append((dst, data, 0o755 if dst.startswith('wifi/bin/') or dst.endswith('/linker') else 0o644))
    except (Bad, OSError, struct.error) as e:
        sys.exit('extract-vendor: %s' % e)
    for dst, data, _ in got:
        print('%s  %s' % (hashlib.sha256(data).hexdigest(), dst))
    if args.list:
        return
    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    with tarfile.open(args.out, 'w:gz') as t:
        for dst, data, mode in got:
            ti = tarfile.TarInfo(dst)
            ti.size, ti.mode, ti.mtime = len(data), mode, 0
            t.addfile(ti, io.BytesIO(data))
    print('wrote %s (%d files)' % (args.out, len(got)))


if __name__ == '__main__':
    main()
