#!/usr/bin/env python3
"""Offline tests for install-x04g.py: no unit, no network.

    python3 tools/test_install_x04g.py

A fake fastboot answers getvar for a made-up unit, and the backup, boot image and store image are small
made-up files with the real layout markers (the Android boot header, ext4's magic and label), so every
refusal the installer has is exercised without a clock.
"""
import hashlib
import importlib.util
import os
import stat
import struct
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location('install_x04g', os.path.join(HERE, 'install-x04g.py'))
inst = importlib.util.module_from_spec(spec)
spec.loader.exec_module(inst)
Fail = sys.modules['techo5lib'].Fail


def put(path, data, mode='wb'):
    with open(path, mode) as f:
        f.write(data)


def boot_image(kernel, total=4096):
    head = bytearray(2048)
    head[:8] = b'ANDROID!'
    struct.pack_into('<I', head, 8, len(kernel))
    struct.pack_into('<I', head, 36, 2048)
    return bytes(head) + kernel + bytes(total - 2048 - len(kernel))


def store_image(label=b'techo5-store'):
    sb = bytearray(1024)
    struct.pack_into('<H', sb, 56, 0xEF53)
    sb[120:120 + len(label)] = label
    return bytes(1024) + bytes(sb) + bytes(1 << 12)


FASTBOOT = '''#!/bin/sh
case "$*" in
*"getvar product"*) echo "product: $FB_PRODUCT" >&2;;
*"getvar unlocked"*) echo "unlocked: $FB_UNLOCKED" >&2;;
*"getvar partition-size:boot"*) echo "partition-size:boot: $FB_BOOT" >&2;;
*"getvar partition-size:super"*) echo "partition-size:super: $FB_SUPER" >&2;;
*devices*) printf "%s\\tfastboot\\n" $FB_SERIALS;;
*) echo "unexpected: $*" >&2; exit 9;;
esac
'''


class X04G(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(__import__('shutil').rmtree, self.dir)
        self.fb = os.path.join(self.dir, 'fastboot')
        put(self.fb, FASTBOOT, 'w')
        os.chmod(self.fb, os.stat(self.fb).st_mode | stat.S_IXUSR)
        env = {'FB_PRODUCT': 'mico_x04g', 'FB_UNLOCKED': 'yes', 'FB_BOOT': '1000000', 'FB_SUPER': '60000000',
               'FB_SERIALS': 'UNIT1'}
        for k, v in env.items():
            self.setenv(k, v)

    def setenv(self, k, v):
        old = os.environ.get(k)
        os.environ[k] = v
        self.addCleanup(lambda: os.environ.pop(k, None) if old is None else os.environ.__setitem__(k, old))

    def fail_with(self, fn, *args):
        with self.assertRaises(Fail) as cm, redirect_stdout(StringIO()), redirect_stderr(StringIO()):
            fn(*args)
        return str(cm.exception)

    def quiet(self, fn, *args):
        with redirect_stdout(StringIO()):
            return fn(*args)

    def backup(self, boot=None, size=None, good=True):
        d = os.path.join(self.dir, 'backup')
        os.makedirs(d, exist_ok=True)
        boot = boot or boot_image(b'KERNEL')
        sums = []
        for name, data in (('boot.raw.img', boot), ('super.raw.img', b'S' * (size or inst.SUPER_SIZE))):
            if name == 'boot.raw.img':
                data = data + bytes(inst.BOOT_SIZE - len(data))
            put(os.path.join(d, name), data)
            sums.append('%s  %s\n' % (hashlib.sha256(data).hexdigest() if good else '0' * 64, name))
        put(os.path.join(d, 'SHA256SUMS'), ''.join(sums), 'w')
        return d

    def test_the_only_unit_in_fastboot_is_taken(self):
        self.assertEqual(inst.pick_fastboot(None, self.fb), 'UNIT1')

    def test_several_units_need_a_serial(self):
        self.setenv('FB_SERIALS', 'A B')
        self.assertIn('--serial', self.fail_with(inst.pick_fastboot, None, self.fb))
        self.assertEqual(inst.pick_fastboot('B', self.fb), 'B')

    def test_no_unit_says_how_to_reach_fastboot(self):
        self.setenv('FB_SERIALS', '')
        self.assertIn('Reboot to bootloader', self.fail_with(inst.pick_fastboot, None, self.fb))

    def test_another_product_is_refused(self):
        self.setenv('FB_PRODUCT', 'something_else')
        fb = inst.Fastboot('UNIT1', self.fb)
        self.assertIn('not a mico_x04g', self.fail_with(inst.check_unit, fb))

    def test_a_locked_bootloader_is_refused(self):
        self.setenv('FB_UNLOCKED', 'no')
        self.assertIn('locked', self.fail_with(inst.check_unit, inst.Fastboot('UNIT1', self.fb)))

    def test_an_unknown_partition_layout_is_refused(self):
        self.setenv('FB_SUPER', '40000000')
        self.assertIn('super partition', self.fail_with(inst.check_unit, inst.Fastboot('UNIT1', self.fb)))

    def test_the_known_unit_passes(self):
        self.quiet(inst.check_unit, inst.Fastboot('UNIT1', self.fb))

    def test_no_backup_stops_everything(self):
        self.assertIn('no backup', self.fail_with(inst.check_backup, self.dir))

    def test_a_backup_that_does_not_match_its_sums_is_refused(self):
        self.assertIn('SHA256SUMS', self.fail_with(inst.check_backup, self.backup(good=False)))

    def test_a_partial_backup_is_refused(self):
        self.assertIn('partial', self.fail_with(inst.check_backup, self.backup(size=1000)))

    def test_a_good_backup_gives_its_boot_image(self):
        self.assertTrue(self.quiet(inst.check_backup, self.backup()).endswith('boot.raw.img'))

    def test_boot_image_kernel_must_be_the_backups(self):
        d = self.backup()
        mine = os.path.join(self.dir, 'boot.img')
        sup = os.path.join(self.dir, 'super.img')
        put(sup, store_image())
        put(mine, boot_image(b'OTHER!'))
        self.assertIn('kernel', self.fail_with(inst.check_images, mine, sup, os.path.join(d, 'boot.raw.img')))
        put(mine, boot_image(b'KERNEL', total=8192))
        self.quiet(inst.check_images, mine, sup, os.path.join(d, 'boot.raw.img'))

    def test_a_store_must_be_a_techo5_store(self):
        d = self.backup()
        mine = os.path.join(self.dir, 'boot.img')
        sup = os.path.join(self.dir, 'super.img')
        put(mine, boot_image(b'KERNEL'))
        put(sup, store_image(b'android'))
        self.assertIn('techo5 store', self.fail_with(inst.check_images, mine, sup, os.path.join(d, 'boot.raw.img')))

    def test_a_non_boot_image_is_refused(self):
        junk = os.path.join(self.dir, 'junk')
        put(junk, b'x' * 4096)
        self.assertIn('not an Android boot image', self.fail_with(inst.boot_kernel, junk))

    def test_wifi_address_waits_for_the_lease(self):
        answers = iter(['', '', '10.1.2.3'])
        slept = []

        class Console:
            def run(self, command, wait=8):
                return next(answers)
        self.assertEqual(inst.wifi_address(Console(), 90, sleep=slept.append), '10.1.2.3')
        self.assertEqual(len(slept), 2)

    def test_wifi_address_gives_up_with_none(self):
        now = [0]

        class Console:
            def run(self, command, wait=8):
                return None

        def sleep(n):
            now[0] += n
        self.assertEqual(inst.wifi_address(Console(), 20, sleep=sleep, clock=lambda: now[0]), '')


if __name__ == '__main__':
    unittest.main()
