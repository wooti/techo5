# Installing TECHO5 on a Xiaomi Mi Smart Clock (X04G)

**On Windows**, and for a clock that runs LineageOS, follow [x04g-windows.md](x04g-windows.md) instead. It also covers updating.

This guide is for the international Xiaomi Mi Smart Clock whose bootloader reports `mico_x04g`. It does
not apply to the LX04 or to a clock with an unknown partition layout. TECHO5 keeps the clock's own kernel
and replaces Android with an Alpine Linux system. It has been installed on one clock whose bootloader was
already unlocked. On that clock the display and touch, the buttons, speaker and microphone, Wi-Fi, Home
Assistant Assist and local wake words work. Bluetooth audio is not supported, and echo cancellation has
not been tuned for this clock.

## 1. Prepare and back up

- Get a micro-USB data cable (some only charge) and current [Android Platform Tools](https://developer.android.com/tools/releases/platform-tools). The install was done with fastboot 37.0.3 on macOS. A UART is not needed. Keep the USB connection steady while flashing.
- Unlocking may factory-reset the clock. The installer overwrites Android's `boot` and `super` and leaves `userdata` alone, but do not count on that to protect your data through the unlock or a failed install.
- Before flashing, have a way back: the clock's own `boot` and `super` images and a host that can write them back. If the clock has root ADB, you can read them as shown below. If it does not, you need a verified stock recovery package and a working recovery method for your model and firmware. Never use another unit's calibration or identity partitions.

For a clock with working root ADB (`su -c id` must report `uid=0`), use a new private folder with at least 2 GB free. These commands read partitions and write nothing to the clock:

```sh
adb devices -l
adb shell 'su -c id'
mkdir -m 700 x04g-backup
umask 077
adb exec-out 'su -c "dd if=/dev/block/by-name/boot bs=1048576 2>/dev/null"' > x04g-backup/boot.raw.img
adb exec-out 'su -c "dd if=/dev/block/by-name/super bs=1048576 2>/dev/null"' > x04g-backup/super.raw.img
wc -c x04g-backup/boot.raw.img x04g-backup/super.raw.img
(cd x04g-backup && shasum -a 256 boot.raw.img super.raw.img > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
```

`boot` must be exactly 16,777,216 bytes and `super` exactly 1,610,612,736 on this partition layout. A zero-length or partial transfer is not a backup, even when it has a checksum. Keep the files and the checksums somewhere other than the clock. The installer builds its images from this backup, so the backup is also where the clock's Wi-Fi and Bluetooth files come from.

## 2. Enter recovery and bootloader fastboot

1. Unplug the clock. Hold Volume Down, Mute and Volume Up together and connect the USB data cable.
2. At "No command", press Mute, then Volume Up, to show the recovery menu.
3. Choose "Reboot to bootloader". Do not choose factory reset or "Enter fastboot"; the latter may open userspace fastbootd.
4. Check the connection and the model:

   ```sh
   fastboot devices
   fastboot getvar product
   fastboot getvar unlocked
   ```

   You should see one device, `product: mico_x04g`, and `unlocked: yes` once the bootloader is unlocked. With several devices attached, unplug the others or pass `-s SERIAL` to every command.

If "No command" is showing but the host sees nothing, finish going into the recovery menu and choose "Reboot to bootloader" before blaming the cable. Stock recovery does not need to expose USB on that screen.

## 3. Check or unlock the bootloader

If `fastboot getvar unlocked` already says `yes`, go on to step 4. The clock this was tested on was already unlocked, and an unlock from a retail unit was not tested, so do not assume the standard Android unlock works on yours.

If the clock has an OEM-unlock setting, turn it on in Android's settings first. Then ask the bootloader:

```sh
fastboot flashing get_unlock_ability
```

Only if it reports that unlocking is allowed (`1`), and you have backed up your data and accept a possible factory reset, request the unlock and confirm it on the clock:

```sh
fastboot flashing unlock
```

Go back to bootloader fastboot and run `fastboot getvar unlocked` again. If the query or the unlock is unsupported, denied or unclear, stop: this guide does not cover an unlock for that firmware. Do not flash anything unless the bootloader says `unlocked: yes`. MTKClient gave no usable recovery on the test clock, and nothing here uses it.

## 4. Install

Clone this fork and enter its directory:

```sh
git clone https://github.com/MrLemur/techo5-mi-clock.git
cd techo5-mi-clock
```

With the clock in bootloader fastboot and the backup folder from step 1 (it needs `boot.raw.img`, `super.raw.img` and `SHA256SUMS`), give the installer the path to that folder:

```sh
python3 tools/install-x04g.py --backup /path/to/x04g-backup --name Bedroom --dry-run
python3 tools/install-x04g.py --backup /path/to/x04g-backup --name Bedroom
```

The installer writes `boot` and `super` and nothing else. In order, it:

1. checks that the unit is a `mico_x04g` with an unlocked bootloader and the expected partition sizes;
2. checks your backup against its `SHA256SUMS`;
3. builds the two images from that backup, and checks that the boot image's kernel is the backup's kernel, byte for byte;
4. asks once for `INSTALL`, then flashes and reboots;
5. waits for TECHO5's USB serial console, reads the slot and the Wi-Fi address from it, and sets the name.

`--dry-run` does the checks and prints what it would write, without building or writing anything. `--serial` picks one unit when several are in fastboot, and `--no-watch` stops after the reboot.

The images are made for your unit. The Wi-Fi and Bluetooth modules, firmware and Android runtime are read out of the stock `super` in your backup (`tools/linux/x04g/extract-vendor.py`). They are Xiaomi's and MediaTek's, so the repository and its releases do not carry them, and you should not share the built images. The build runs in a Linux container and needs Docker, or a Linux host with the tools (`X04G_NATIVE=1`; see [tools/linux/x04g/README.md](../tools/linux/x04g/README.md)). To build the images without installing, run `tools/linux/x04g/build-images.sh -b x04g-backup`.

On the test clock the first boot reached a running daemon about two minutes after `fastboot reboot`. The store grows itself on that boot, from the 120 MiB it is flashed at to the whole 1.5 GiB partition.

### By hand

To flash images you built yourself, pass them with `--boot` and `--super`. The commands the installer runs are:

```sh
fastboot flash boot techo5-x04g-boot.img &&
  fastboot flash super techo5-x04g-super.img &&
  fastboot reboot
```

Fastboot 37.0.3 first tries to read part of `super` and prints `fetch:super ... unknown command`. It then sends and writes the image anyway.

## 5. What is on the clock afterwards

`boot` and `super` are replaced and everything else stays. TECHO5 keeps its settings, SSH keys and Wi-Fi network in `userdata`, so a reinstall keeps them. The store has two slots, `a` and `b`. A later update installs into the other slot and rolls back by itself if that slot does not come up (`slotctl status`, `slotctl rollback`).

## 6. Check it and set it up

The Mi logo can stay for about a minute before the TECHO5 interface appears. The screen should be upright and take taps. Pick a Wi-Fi network there, then add the clock in Home Assistant under Settings, Devices & services, Discovered, ESPHome. If discovery does not cross your networks, use Add integration, ESPHome, with the clock's IP address and port 6053. Do not put pairing keys or Wi-Fi passwords in logs.

Press volume down and mute, play a sound, and start Assist by hand to test the microphone, then try a wake word. A fresh install starts with Alexa and the other bundled models, and an existing selection is kept. Settings, including the name, live in `/data/techo5-linux/state` on userdata, not in Android's encrypted `/data/misc`. Reboot once and check that the name, the pairing and the wake word survive.

If the logo is still up after two minutes, look at USB before you reflash. TECHO5 exposes a serial console: on macOS run `ls /dev/cu.usbmodem*`, then `screen /dev/cu.usbmodem… 115200` with the real path, and press Return. On Linux look for `/dev/ttyACM*`. The console is a root shell, so connect it only to a computer you trust.

From that shell:

```sh
cat /run/techo5/slot
techo5 --version
ip addr show wlan0
wpa_cli -p /run/wpa -i wlan0 ping
grep '^state:' /proc/asound/card0/pcm1c/sub0/status
netstat -lnt
```

You should see slot `a`, `PONG` from `wpa_cli`, `RUNNING` for capture, and a listener on port 6053. With a saved network, `wpa_cli -p /run/wpa -i wlan0 status` shows `wpa_state=COMPLETED`. The logs are `/run/boot.log` and `/data/techo5-linux/techo5.log`; filter them for the failing service rather than sharing them whole. In the initramfs rescue shell there is no Wi-Fi.

## 7. Recover or roll back

- **A bad TECHO5 store, bootloader still working:** enter recovery and reboot to the bootloader as in step 2, check the model and the image again, and reflash only a known-good `super`. Do not write other partitions in the hope of curing a boot hang.
- **Back to Android:** Check `SHA256SUMS` for the matching stock backup first. Flashing the 120 MiB TECHO5 image worked, but that does not show this fastboot can write a 1.5 GiB raw image, because the bootloader's transfer limit was 128 MiB. Use a restore method you have checked for the full-size image, write `super`, then `boot`, and reboot only after both writes succeed. Do not relock the bootloader with modified partitions installed. Restoring `boot` and `super` does not undo an unlock wipe.
- **No recovery or bootloader:** check the power and data cable and try the recovery combination again. If the bootloader is still unreachable, stop and use the manufacturer's recovery method for your exact model. The MTKClient attempt on the test clock failed, so there is no tested way back through it.

The partition layout and recovery combination are also documented on [Nura's X04G page](https://wiki.nura.eco/wiki/Xiaomi_Mi_Smart_Clock_(xiaomi-x04g)). The recovery combination and the raw fastboot transfer above were checked on the test clock.

## 8. Limits and troubleshooting

- Bluetooth audio is not supported. The stock kernel has no Bluetooth core, so there is no BlueZ, A2DP or HID. The vendor driver gives a raw HCI channel, which the daemon uses for the Bluetooth LE proxy. That proxy is off until you turn it on in Home Assistant, and it only scans.
- The first Wi-Fi lease can take one to three minutes. The clock associates, its first DHCP request goes unanswered, and the network keeper re-associates; the lease arrives after that. It happened on a fresh install and on later reboots. `/run/boot.log` shows `wifi: associated but no lease` and then the address.
- The first boot is slower, because the store grows from 120 MiB to the whole partition (`/run/slotctl-grow.log`).
- On macOS and Windows the image build needs Docker. On Linux without Docker, `X04G_NATIVE=1` needs `gcc-arm-linux-gnueabi`, `e2fsprogs`, `unshare` with user namespaces, and Go. The container build runs `--privileged` for the user namespace the rootfs build uses.
- The installer waits for TECHO5's USB serial console (`1d6b:0104`). If your computer cannot open serial ports (on Linux, the `dialout` group; ModemManager can also hold the port), the install has still finished. Use `--no-watch` and look at the screen.
- A reinstall keeps your settings, because they are on `userdata` and the installer never writes it.
- Do not share the built images. They contain Xiaomi's and MediaTek's files from your clock.
