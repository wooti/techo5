#!/usr/bin/env python3
"""Copies a Mi Smart Clock's whole storage over adb, before TECHO5 goes on it, and checks every
partition against the clock's own checksums:
    python backup.py C:\\path\\to\\a-new-folder
The clock must be running Android with root over adb: either "Rooted debugging" (adb root) or su.
Android is stopped and its storage made read-only for the copy, so the clock looks frozen until it is
restarted. Nothing on it is changed. The folder is private: it holds the clock's identity and your data."""
import hashlib
import os
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

ADB = os.environ.get('ADB', 'adb').split('|')
DISK = '/dev/block/mmcblk0'
SIZES = {'boot': 16777216, 'super': 1610612736}
RAW = ('boot', 'super', 'recovery', 'vbmeta', 'vbmeta_system', 'vbmeta_vendor', 'dtbo')
su = False


def wrap(command):
    return "su -c '%s'" % command if su else command


def adb(*args, timeout=60):
    return subprocess.run(ADB + list(args), capture_output=True, text=True, timeout=timeout)


def shell(command, timeout=60):
    """Runs a command as root on the clock. It must hold no single quotes: su takes it in some."""
    assert "'" not in command
    return adb('shell', wrap(command), timeout=timeout).stdout.replace('\r', '')


def get_root():
    global su
    if len([l for l in adb('devices').stdout.splitlines() if l.endswith('\tdevice')]) != 1:
        sys.exit('Need exactly one device in "adb devices". Is USB debugging on and allowed?')
    adb('root')
    time.sleep(3)
    adb('wait-for-device')
    if shell('id -u').strip() == '0':
        return
    su = True
    if shell('id -u').strip() != '0':
        sys.exit('No root. Turn on "Rooted debugging" in Developer options (LineageOS), or allow su (Magisk).')


def partitions():
    """name -> (device, first byte, bytes), from the clock."""
    out = {}
    for line in shell('for l in /dev/block/by-name/*; do d=$(readlink -f $l); b=${d##*/}; '
                      '[ -f /sys/class/block/$b/start ] && echo ${l##*/} $b '
                      '$(cat /sys/class/block/$b/start) $(cat /sys/class/block/$b/size); done').splitlines():
        f = line.split()
        if len(f) == 4 and f[1].startswith('mmcblk0p'):
            out[f[0]] = (f[1], int(f[2]) * 512, int(f[3]) * 512)
    return out


def copy(device, path):
    with open(path, 'wb') as f:
        r = subprocess.run(ADB + ['exec-out', wrap('dd if=%s bs=1048576 2>/dev/null' % device)], stdout=f)
    if r.returncode:
        sys.exit('Copying %s failed.' % device)


def digest(path, start=0, size=None, to=None):
    h, left = hashlib.sha256(), os.path.getsize(path) - start if size is None else size
    with open(path, 'rb') as f:
        f.seek(start)
        while left:
            b = f.read(min(left, 1 << 22))
            if not b:
                return 'short'
            h.update(b)
            if to:
                to.write(b)
            left -= len(b)
    return h.hexdigest()


def main(folder):
    if os.path.exists(folder) and os.listdir(folder):
        sys.exit('%s is not empty. Give a new folder, one for each clock.' % folder)
    get_root()
    parts = partitions()
    for name, size in SIZES.items():
        if name not in parts or parts[name][2] != size:
            sys.exit('%s is not the size this port expects (%s): is this an X04G? Stopping.' % (name, parts.get(name)))
    total = int(shell('cat /sys/class/block/mmcblk0/size')) * 512
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, 'getprop.txt'), 'w', encoding='utf-8') as f:
        f.write(shell('getprop'))

    print('Stopping Android and making its storage read-only')
    shell('stop; sleep 3; sync; echo 1 > /proc/sys/kernel/sysrq; echo u > /proc/sysrq-trigger; sleep 3')
    if [l for l in shell('mount').splitlines() if ' /data ' in l and '(rw' in l]:
        print('   /data is still writable: a partition may differ below. If so, restart the clock and try again.')

    print('Copying %.1f GB (several minutes; keep the cable in)' % (total / 1e9))
    full = os.path.join(folder, 'mmcblk0-full.img')
    copy(DISK, full)
    for b in ('boot0', 'boot1'):
        copy(DISK + b, os.path.join(folder, b + '.img'))
    if os.path.getsize(full) != total:
        sys.exit('The copy is %d bytes, not %d: it was cut short. Delete the folder and try again.'
                 % (os.path.getsize(full), total))

    print('Comparing every partition with the clock')

    def compare(item):
        name, (dev, start, size) = item
        theirs = shell('sha256sum /dev/block/%s' % dev, timeout=600).split()
        return name, theirs[:1] == [digest(full, start, size)]

    items = dict(parts)
    with ThreadPoolExecutor(3) as pool:
        results = list(pool.map(compare, items.items()))
    for b in ('boot0', 'boot1'):
        theirs = shell('sha256sum %s%s' % (DISK, b)).split()
        results.append((b, theirs[:1] == [digest(os.path.join(folder, b + '.img'))]))
    bad = [n for n, ok in results if not ok]
    print('   %d of %d match' % (len(results) - len(bad), len(results)))
    if bad:
        sys.exit('DIFFERENT: %s. This is not a good backup: do not flash the clock.' % ', '.join(bad))

    sums = []
    for name in RAW:
        if name in parts:
            with open(os.path.join(folder, name + '.raw.img'), 'wb') as f:
                sums.append((digest(full, parts[name][1], parts[name][2], f), name + '.raw.img'))
    sums += [(digest(os.path.join(folder, n)), n) for n in ('mmcblk0-full.img', 'boot0.img', 'boot1.img')]
    with open(os.path.join(folder, 'SHA256SUMS'), 'w', newline='\n') as f:
        f.writelines('%s  %s\n' % s for s in sums)
    print('Backup complete and verified: %s\nKeep a second copy on another drive.' % folder)


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(os.path.abspath(sys.argv[1]))
