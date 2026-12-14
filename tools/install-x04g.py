#!/usr/bin/env python3
"""Install TECHO5 on a Xiaomi Mi Smart Clock (X04G, product mico_x04g) from its bootloader's fastboot.

    python3 tools/install-x04g.py --backup ~/backups/x04g --name Bedroom
    python3 tools/install-x04g.py --backup ~/backups/x04g --dry-run
    python3 tools/install-x04g.py --backup ~/backups/x04g --boot my-boot.img --super my-super.img

Only the boot and super partitions are written. Android's userdata is left as it is (TECHO5's settings
live there, and so do the SSH keys and the Wi-Fi network of an earlier install), and so is everything
else on the eMMC. Each step is checked before the next:

  1. checks   fastboot reaches exactly one unit (or --serial's); it says mico_x04g and unlocked; the
              boot and super partitions are the sizes this installer knows
  2. backup   the unit's own stock boot and super, in --backup, read back and checked against their
              SHA256SUMS. fastboot cannot read a partition, so the backup is made before, from Android
              with root adb (docs/install-x04g.md, step 1). Without it nothing is written
  3. images   the boot and store images for this unit: --boot and --super, or built from the backup by
              tools/linux/x04g/build-images.sh. The boot image's kernel must be byte for byte the
              backup's, the store an ext4 techo5 store. They hold this unit's own Xiaomi and MediaTek
              Wi-Fi and Bluetooth files, taken from its backup, so they are for this unit and are never
              shared
  4. confirm  says exactly what is overwritten and how to go back, and asks once
  5. write    fastboot flash boot, fastboot flash super, fastboot reboot
  6. start    waits for TECHO5's USB serial console, then reads the slot and the network from it, and
              writes --name

--dry-run runs every check, builds nothing, and prints every command that would write.

Needs Python 3, fastboot and adb (Android platform tools), and for building the images Docker (or a Linux
host with the tools: tools/linux/x04g/README.md). Windows, Linux and macOS.
"""
import argparse
import hashlib
import os
import shlex
import struct
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from techo5lib import (CONSOLE_TECHO5, Console, Fastboot, ask_name, confirm, default_dir, fail,  # noqa: E402
                       list_consoles, need, note, repo_root, run_main, step, wait_for)

PRODUCT = 'mico_x04g'
BOOT_SIZE = 16 * 1024 * 1024
SUPER_SIZE = 1536 * 1024 * 1024
STORE_LABEL = b'techo5-store'


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for block in iter(lambda: f.read(1 << 20), b''):
            h.update(block)
    return h.hexdigest()


def getvar(fb, name):
    code, out = fb.run('getvar', name, timeout=20)
    for line in out.splitlines():
        if line.startswith(name + ':'):
            return line[len(name) + 1:].strip()
    return ''


def number(text):
    try:
        return int(text, 16)
    except ValueError:
        return None


def pick_fastboot(given, exe):
    """The serial of the unit in fastboot: the one given, or the only one there."""
    try:
        r = subprocess.run([exe, 'devices'], stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
    except subprocess.TimeoutExpired:
        fail('fastboot did not answer in 30 s')
    units = [l.split()[0] for l in r.stdout.decode('utf-8', 'replace').splitlines() if l.split()[1:2] == ['fastboot']]
    if given:
        if given not in units:
            fail('%s is not in fastboot (fastboot sees: %s)' % (given, ', '.join(units) or 'nothing'))
        return given
    if not units:
        fail('no unit in fastboot. Enter recovery (hold Volume Down + Mute + Volume Up while connecting USB),\n'
             '   press Mute then Volume Up at "No command", and choose Reboot to bootloader '
             '(docs/install-x04g.md, step 2)')
    if len(units) > 1:
        fail('several units are in fastboot; pass --serial with one of: %s' % ', '.join(units))
    return units[0]


def check_unit(fb):
    step('checks')
    product = getvar(fb, 'product')
    if product != PRODUCT:
        fail('this is %r, not a %s: this installer is only for the Mi Smart Clock' % (product, PRODUCT))
    note('product %s' % product)
    if getvar(fb, 'unlocked') != 'yes':
        fail('the bootloader is locked (fastboot getvar unlocked is not yes); docs/install-x04g.md, step 3')
    note('bootloader unlocked')
    for part, want in (('boot', BOOT_SIZE), ('super', SUPER_SIZE)):
        got = number(getvar(fb, 'partition-size:' + part))
        if got != want:
            fail('the %s partition is %s bytes, not %d: a layout this installer does not know, and it '
                 'writes nothing to one' % (part, got, want))
    note('boot is 16 MiB and super 1.5 GiB, as expected')


def check_backup(folder):
    step('backup')
    sums = os.path.join(folder, 'SHA256SUMS')
    if not os.path.exists(sums):
        fail('no backup: %s has no SHA256SUMS. Make one from Android with root adb first '
             '(docs/install-x04g.md, step 1); fastboot cannot read a partition' % folder)
    want = {}
    for line in open(sums):
        f = line.split()
        if len(f) == 2:
            want[f[1].lstrip('*')] = f[0]
    for name, size in (('boot.raw.img', BOOT_SIZE), ('super.raw.img', SUPER_SIZE)):
        path = os.path.join(folder, name)
        if name not in want or not os.path.exists(path):
            fail('the backup in %s has no %s' % (folder, name))
        if os.path.getsize(path) != size:
            fail('%s is %d bytes, not %d: a partial or wrong backup' % (path, os.path.getsize(path), size))
        if sha256_file(path) != want[name]:
            fail('%s does not match its SHA256SUMS' % path)
        note('%s: %d bytes, checksum verified' % (name, size))
    return os.path.join(folder, 'boot.raw.img')


def boot_kernel(path):
    """The kernel inside an Android boot image: the bytes the header's kernel size says, after the header page."""
    with open(path, 'rb') as f:
        head = f.read(2048)
        if head[:8] != b'ANDROID!':
            fail('%s is not an Android boot image' % path)
        size, = struct.unpack('<I', head[8:12])
        page, = struct.unpack('<I', head[36:40])
        f.seek(page)
        return f.read(size)


def check_images(boot, super_, backup_boot):
    step('images')
    for path in (boot, super_):
        if not os.path.exists(path):
            fail('%s is not there' % path)
    if os.path.getsize(boot) > BOOT_SIZE:
        fail('the boot image is larger than the boot partition')
    if boot_kernel(boot) != boot_kernel(backup_boot):
        fail("the boot image's kernel is not the one in your backup: this unit's kernel has to stay as it is "
             '(build the images from this backup: tools/linux/x04g/build-images.sh)')
    note('boot image: %d bytes, kernel is the backup\'s, byte for byte' % os.path.getsize(boot))
    if os.path.getsize(super_) > SUPER_SIZE:
        fail('the store image is larger than the super partition')
    with open(super_, 'rb') as f:
        f.seek(1024)
        sb = f.read(1024)
    if struct.unpack('<H', sb[56:58])[0] != 0xEF53 or not sb[120:136].startswith(STORE_LABEL):
        fail('%s is not a techo5 store (ext4 labeled %s)' % (super_, STORE_LABEL.decode()))
    note('store image: %d bytes, an ext4 techo5 store' % os.path.getsize(super_))


def build_images(backup, out, key, dry):
    script = os.path.join(repo_root(), 'tools', 'linux', 'x04g', 'build-images.sh')
    cmd = ['bash', script, '-b', backup, '-o', out] + (['-k', key] if key else [])
    if dry:
        note('would build the images: %s' % ' '.join(shlex.quote(c) for c in cmd))
        return None
    note('building the images from your backup (a few minutes; Docker runs the Linux build)')
    if subprocess.run(cmd).returncode != 0:
        fail('building the images failed')
    return os.path.join(out, 'techo5-x04g-boot.img'), os.path.join(out, 'techo5-x04g-super.img')


def flash(fb, what, path):
    note('fastboot flash %s %s' % (what, path))
    code, out = fb.run('flash', what, path, timeout=600)
    if code != 0 or 'FAILED' in out.replace('Fetching', ''):
        # fastboot 37 first tries to read the partition, which this bootloader refuses; that is not a failure
        bad = [l for l in out.splitlines() if 'FAILED' in l and 'Fetching' not in l]
        if code != 0 or bad:
            fail('flashing %s failed: %s' % (what, out[-400:]))


def wifi_address(console, seconds=90, sleep=time.sleep, clock=time.time):
    """The address wlan0 gets, waiting for it: a saved network takes a minute or so to join after the
    daemon starts. Empty when none came."""
    end = clock() + seconds
    while True:
        ip = (console.run("ip -4 addr show wlan0 | sed -n 's/.*inet \\([0-9.]*\\).*/\\1/p'") or '').strip()
        if ip or clock() >= end:
            return ip
        sleep(5)


def watch(known, serial, minutes, name):
    step('start')
    note('waiting for the unit to start TECHO5 (the Mi logo stays for about a minute)')
    deadline = time.time() + minutes * 60
    console = Console(serial, CONSOLE_TECHO5)
    while time.time() < deadline:
        if [p for p in list_consoles(CONSOLE_TECHO5) if p not in known]:
            break
        time.sleep(5)
    else:
        fail('no TECHO5 console after %d minutes. Check the screen and docs/install-x04g.md, step 6; '
             'the backup in your backup folder puts Android back' % minutes)
    note('the console is up')
    wait_for('the system to come up', 240, lambda: bool((console.run('cat /run/techo5/slot') or '').strip()), 5)
    slot = (console.run('cat /run/techo5/slot') or '').strip()
    note('slot %s' % slot)
    if name:
        console.run('echo %s > /data/techo5-linux/state/name' % shlex.quote(name))
        note('name set to %s' % name)
    ip = wifi_address(console)
    if ip:
        note('Wi-Fi: joined, %s' % ip)
    else:
        note('Wi-Fi: no network yet. A unit with no saved network starts its setup on the screen: pick one there')


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--backup', required=True, help="the folder with the unit's stock boot.raw.img, super.raw.img "
                    'and SHA256SUMS (docs/install-x04g.md, step 1)')
    ap.add_argument('--boot', help='a boot image you built (default: built from the backup)')
    ap.add_argument('--super', dest='super_image', help='a store image you built (default: built from the backup)')
    ap.add_argument('--name', help='the name Home Assistant shows, e.g. Bedroom')
    ap.add_argument('--serial', help='the unit in fastboot, when several are connected')
    ap.add_argument('--ssh-key', help='an SSH public key the rescue environment accepts (used when building)')
    ap.add_argument('--dry-run', action='store_true', help='run every check and print what would be written; '
                    'writes nothing')
    ap.add_argument('--force', action='store_true', help='do not ask before writing')
    ap.add_argument('--no-watch', action='store_true', help='reboot the unit and stop; do not wait for it')
    ap.add_argument('--work', default=default_dir('TECHO5_WORK', 'build'), help='where built images go')
    ap.add_argument('--fastboot', default='fastboot')
    a = ap.parse_args(argv)
    need(a.fastboot, 'install Android platform tools')

    serial = pick_fastboot(a.serial, a.fastboot)
    fb = Fastboot(serial, a.fastboot)
    check_unit(fb)
    backup_boot = check_backup(os.path.abspath(a.backup))
    name = ask_name(a.name, 'Mi Smart Clock') if a.name is not None else None

    boot, super_ = a.boot, a.super_image
    if bool(boot) != bool(super_):
        fail('give both --boot and --super, or neither')
    if not boot:
        built = build_images(os.path.abspath(a.backup), os.path.abspath(a.work), a.ssh_key, a.dry_run)
        if built is None:
            note('dry run: stopping before the images exist')
            print('\nwould write: fastboot flash boot <boot image>; fastboot flash super <store image>; fastboot reboot')
            return
        boot, super_ = built
    check_images(boot, super_, backup_boot)

    step('confirm')
    plan = ['fastboot flash boot %s' % boot, 'fastboot flash super %s' % super_, 'fastboot reboot']
    if a.dry_run:
        print('\nwould write:')
        for p in plan:
            print('   ' + p)
        print('nothing was written')
        return
    confirm(a.force, ["This overwrites the unit's boot and super partitions (Android's kernel and system).",
                      'Userdata and everything else stay. To go back to Android:',
                      'fastboot flash boot %s/boot.raw.img; fastboot flash super %s/super.raw.img'
                      % (a.backup, a.backup)], word='INSTALL')

    step('write')
    known = set(list_consoles(CONSOLE_TECHO5))
    flash(fb, 'boot', boot)
    flash(fb, 'super', super_)
    code, out = fb.run('reboot', timeout=30)
    if code != 0:
        fail('fastboot reboot failed: %s' % out)
    if a.no_watch:
        note('the unit is restarting')
        return
    watch(known, serial, 10, name)
    print('\nTECHO5 is running. Add the clock in Home Assistant (Settings > Devices & services).')


if __name__ == '__main__':
    run_main(main)
