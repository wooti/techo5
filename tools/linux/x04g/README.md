# TECHO5 on the Xiaomi Mi Smart Clock (x04g)

The Mi Smart Clock is the 2021 bedside clock with a 3.9 in panel: a MediaTek MT8167 (quad Cortex-A35,
32-bit ARMv7 userspace), 1 GB RAM, 4 GB eMMC, a microphone array, one speaker, Wi-Fi (MT8167 CONSYS) and
volume and mute buttons. TECHO5 replaces its Android with a minimal Alpine Linux and the `techo5` daemon,
which talks to Home Assistant.

It has been tested on one already-unlocked X04G, including a fresh install from the stock images. The
[installation guide](../../../docs/install-x04g.md) covers the unlock check, the fastboot steps and recovery.

The image builds the daemon with `-tags x04g`. Run its Linux tests from `echod/` with `go test -tags x04g ./...`. Untagged screen builds continue to detect the clock from `T5_BOARD=x04g`.

## What works

| Part | Status |
| --- | --- |
| Boot | the stock 4.14.141 kernel, byte-identical, from the unit's own backup, with the techo5 initramfs (`../init-x04g`) |
| Slots | two slots on a store in super (p24). It is flashed at 120 MiB and grows to the partition on first boot. Install, trial boot and rollback work |
| Rescue | UART console (TP30/TP29, 921600 8N1) and the USB serial gadget; ssh with the image key or a key on userdata |
| Wi-Fi | MT8167 CONSYS through the unit's own WMT modules and firmware, with the factory MAC; `wpa_supplicant` 2.11 |
| Time | NTP once Wi-Fi is up; the zone is the unit's (echod writes it from Home Assistant) |
| Wake words | the standard TECHO5 models are bundled; Alexa is the default on a new setup |
| Data | userdata (p26, f2fs) is mounted for logs and state under `/data/techo5-linux`; the old Android data stays where it is |
| Watchdog | `boot.sh` keeps `/dev/watchdog` fed, as Android's watchdogd did (`WATCHDOG_FEED`) |
| Display | framebuffer with software rotation, and `mtk-tpd` touch input |
| Audio | MultiMedia1 playback and stereo capture; the built-in echo canceller uses a software playback reference |
| Speaker | its own volume curve, 3 dB under the shared one. The speaker saturates near -6 dBFS (1.0% distortion at -12, 6.5% at -6 and 19% at 0), so the top step plays full-scale audio at -9 dB. The gain control that changes the level is the codec's `Lineout_PGA_GAIN` (2 dB steps); `Voice Amp Playback Volume` does nothing on this route |
| Microphone gain | done in software: the capture route is digital, and the mixer's `PGA Capture Volume` does not change it. The gain setting moves a software gain, with the default of 20 dB at unity |
| Light sensor | the em3071x, read as raw counts from the `als_ps` driver's `als` attribute (the kernel has no i2c-dev and the sensor has no input device). Auto brightness uses the counts, which are not calibrated against a lux meter |
| Bluetooth | LE scanning only. The vendor `bt_drv.ko` gives `/dev/stpbt`, a raw HCI channel to the MediaTek Bluetooth 5.0 controller, and the daemon's raw radio drives it for the Bluetooth proxy. The stock kernel has no Bluetooth core, so there is no hci0, BlueZ, A2DP or HID, and no connections |

## Wi-Fi: the CONSYS bring-up

The Wi-Fi chip is not a plain SDIO device. Its co-processor (CONSYS) runs the radio, and the chip stays
dark until three vendor daemons have initialized it. `wlan_drv_gen2` alone loads and then does nothing,
and writing `/dev/wmtWifi` before the daemons have run panics the kernel. `../x04g-wifi-bringup.sh` owns
the sequence:

1. Check the firmware files and set `firmware_class.path` without a trailing newline. If the kernel
   cannot find `WMT_SOC.cfg`, the vendor driver's cleanup path panics.
2. Load `wmt_drv.ko`, run the one-shot `wmt_loader`, and check that it created `/dev/stpwmt` and
   `/proc/driver/wmt_dbg`.
3. Start `wmt_launcher -p /vendor/firmware/` in the background with the launcher-only Android property
   shim. Wait for it to open `/dev/stpwmt` and set STP mode.
4. Trigger loopback power-on with `0x7 9 1` in `wmt_dbg`, load `wmt_chrdev_wifi.ko` and
   `wlan_drv_gen2.ko`, and wait for CONSYS to finish loading the ROM patches.
5. Write `1` to `/dev/wmtWifi` and wait for `wlan0`, then let `t5_wifi_up` start the supplicant. On
   failure it stops instead of retrying power-on from an unknown state.

The daemons are Android bionic ELF32 ARM binaries (interpreter `/system/bin/linker`), so the image
carries a minimal 32-bit bionic runtime under `/usr/lib/techo5/wifi/system/` (linker, libc, libm, libdl,
liblog, libcutils, libc++, libbase and libnl) and runs them through it with `LD_LIBRARY_PATH`. The
loader's property write fails on Alpine, so the script checks the kernel interfaces instead.
`wmt-properties.c` supplies only the launcher's ready and chip-ID properties. It is not a system-wide
Android property service.

The rescue initramfs does not carry this. The daemons and the runtime do not fit the 16 MiB boot
partition next to the stock kernel, so rescue Wi-Fi stays dark and the way in is the UART or the USB
serial gadget.

## This directory

| Path | What |
| --- | --- |
| `overlay/etc/techo5/device.conf` | the board's `device.conf`: `T5_BOARD=x04g`, the partitions, the Wi-Fi module and firmware paths, `WATCHDOG_FEED=1` |
| `mkstore.sh` | builds the super (p24) store image: the `board=x04g` marker, `active`, `slots/a` from a rootfs tarball, and `slots/a.state` (trial by default) |
| `build-rootfs.sh` | builds the rootfs tarball on the host: Alpine minirootfs, apk packages, echod, the Wi-Fi bring-up and the vendor tree. No qemu needed |
| `build-boot.sh` | builds the boot image: the stock kernel (copied from the backup, never rebuilt), the initramfs, slotctl and bootctl, and the apks and vendor files |
| `build-images.sh` | runs the three scripts above for one unit, from its backup, in a Linux container |
| `extract-vendor.py` | reads your stock `super` backup and writes `inputs/vendor-x04g.tar.gz`: the Wi-Fi and Bluetooth modules and firmware, the three WMT daemons and the bionic runtime they run under. Standard library only |
| `Dockerfile` | the container `build-images.sh` builds in |
| `../x04g-wifi-bringup.sh` | the CONSYS bring-up script (installed to `/usr/lib/techo5/wifi/bringup.sh`) |

The unit's vendor tree is Xiaomi's and MediaTek's. It never goes in the repository or a release: the
installer takes it from the unit's own backup and builds an image for that unit only. The stock kernel's
`firmware_class.path` is `/vendor/firmware`, which the image provides.

## Building

For one unit, from its own backup (`docs/install-x04g.md`, step 1), in a Linux container (or on a Linux
host with the tools, with `X04G_NATIVE=1`):

```sh
tools/linux/x04g/build-images.sh -b ~/backups/x04g   # bin/techo5-x04g-boot.img and techo5-x04g-super.img
```

That fetches the public inputs, takes the Wi-Fi and Bluetooth files out of the backup's `super`
(`extract-vendor.py`) and runs the three scripts below. `tools/install-x04g.py` calls it for you.

By hand, from the repository root, with `inputs/` populated (`tools/fetch-inputs.py`, plus
`inputs/apks-x04g` and `inputs/vendor-x04g.tar.gz`) and the backup at `~/backups/x04g/`:

```sh
tools/linux/x04g/build-boot.sh                      # bin/techo5-x04g-boot.img
tools/linux/x04g/build-rootfs.sh                    # bin/techo5-x04g-rootfs-<version>.tar.gz
tools/linux/x04g/mkstore.sh -r bin/techo5-x04g-rootfs-*.tar.gz   # bin/techo5-x04g-super-store.img
```

`build-boot.sh` takes `-k <authorized_keys>` (default `inputs/techo5-x04g-rescue.pub`; an empty file
builds without a rescue key). The install steps and the recovery paths are in `docs/install-x04g.md`.
