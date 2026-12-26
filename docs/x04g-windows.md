# Mi Smart Clock on Windows: install and update

How to put TECHO5 on a Xiaomi Mi Smart Clock (X04G) from Windows, and how to move it to newer TECHO5 code
later. [install-x04g.md](install-x04g.md) has the background and the clock's own menus.

- [Another clock](#another-clock): steps 1 to 6
- [Newer TECHO5 code](#newer-techo5-code)
- [When something goes wrong](#when-something-goes-wrong)

**Each clock needs its own backup and its own images.** The images contain that clock's kernel and Wi-Fi
files. Connect one clock at a time, and never flash one clock's images to another. Keep backups and images
private: they hold the clock's identity, your data, and Xiaomi's and MediaTek's files.

## What you need

- Windows with [WSLC](https://learn.microsoft.com/windows/wsl/), Git, Python 3, PowerShell 7, and Android's
  [platform tools](https://developer.android.com/tools/releases/platform-tools) (`adb` and `fastboot`) on
  the path
- Google's [USB driver](https://developer.android.com/studio/run/win-usb), unzipped
- A USB data cable straight into the computer, and about 10 GB free for each clock

Get the code once, into a short path (long ones fail on Windows):

```powershell
git clone https://github.com/wooti/techo5.git C:\techo5
```

All commands below run in `C:\techo5`. They use `C:\clocks\kitchen` as the clock's backup folder: pick a new
name for each clock.

## Another clock

### 1. Check that it can take TECHO5

It must be an X04G with an unlocked bootloader, running Android with root over adb.

- On LineageOS: **Settings → System → Developer options**, turn on **USB debugging** and **Rooted debugging**.
- On Xiaomi's own Android: root it with Magisk first, and allow `su` for the shell when the clock asks.

```powershell
adb devices
```

It should list one `device`. Whether the bootloader is unlocked is checked in step 4, before anything is
written. If it is locked, see [install-x04g.md, step 3](install-x04g.md#3-check-or-unlock-the-bootloader);
unlocking may erase the clock.

### 2. Back it up

```powershell
python tools\linux\x04g\wslc\backup.py C:\clocks\kitchen
```

This copies the whole storage (3.9 GB) and compares every partition with the clock. The screen freezes
meanwhile, which is expected. Only go on if it ends with **Backup complete and verified**. Then copy the
folder to another drive.

This is a copy of the clock as it is now. Restoring it has not been tested.

### 3. Build its images

```powershell
.\tools\linux\x04g\wslc\build.ps1 -Backup C:\clocks\kitchen
```

They land in `bin\kitchen\`. The build is stamped `v99.0.0`, higher than any real release, so neither the
clock nor Home Assistant offers an official update. Those have no support for this clock.

### 4. Start the bootloader

```powershell
adb reboot bootloader
```

```powershell
fastboot getvar unlocked
```

If fastboot only says `< waiting for any device >`, press Ctrl+C and give Windows the driver:

1. In **Device Manager**, right-click **Android** (with a warning icon) and choose **Update driver**.
2. Choose **Browse my computer for drivers**, then **Let me pick from a list**. If it asks for a type, choose
   **Show All Devices**.
3. Choose **Have Disk** and open `android_winusb.inf` from Google's driver.
4. Pick **Android Bootloader Interface** and accept the warning.

Windows forgets this if the clock starts Android again. It must say `unlocked: yes` before you go on.

### 5. Install

Do the trial run first. It checks the clock, the backup and the images, and writes nothing:

```powershell
python tools\install-x04g.py --backup C:\clocks\kitchen --boot bin\kitchen\techo5-x04g-boot.img --super bin\kitchen\techo5-x04g-super.img --dry-run
```

Then install, with the name Home Assistant should show. Type `INSTALL` when asked, and leave the cable in:

```powershell
python tools\install-x04g.py --backup C:\clocks\kitchen --boot bin\kitchen\techo5-x04g-boot.img --super bin\kitchen\techo5-x04g-super.img --name "Kitchen Clock"
```

### 6. Set it up

1. On the clock, pick the Wi-Fi network.
2. In Home Assistant, add it under **Settings → Devices & services → Discovered**.
3. For a dashboard: open the setup page from the clock, go to `http://<clock's address>:8181/setup`, and
   under **Network** choose **Connect to Home Assistant**. Then, on the clock's device page in Home
   Assistant, set **Dashboard** to *Drawn on the device* and choose which one. [dashboards.md](dashboards.md)
   lists the cards it can draw.

## Newer TECHO5 code

This fork's `main` is the original project's code plus the clock's support. Updating merges newer code from
the original project into it, rebuilds, and flashes. Wi-Fi, settings and the Home Assistant link are kept,
because they live in a part of the storage that is not written.

**1. Merge the newer code.** Once in each copy of this repository, to know where the original project is
(`git remote -v` shows whether `upstream` is there already):

```powershell
git remote add upstream https://github.com/HuskerMinion/techo5.git
```

Then, each time:

```powershell
git switch main
```

```powershell
git pull
```

```powershell
git fetch upstream --tags
```

The latest [release](https://github.com/HuskerMinion/techo5/releases) is the safer choice (the plain `v1.x` ones,
not `dot-` or `spot-`):

```powershell
git merge v1.X.Y
```

Or take everything, released or not, with `git merge upstream/main`. If it says `Already up to date`, this
fork has that code already.

**2. Resolve conflicts, if there are any.** They happen where the original project and the clock's support
changed the same lines. Nearly always **both sides are needed**: the clock's part mentions `x04g`, `X04G` or
`onMiClock`, and the other part is for another device. When done, `git add` the files and `git commit`. To
give up and go back to where you were: `git merge --abort`.

**3. Build** for each clock, from its existing backup. No new backup is needed. The build runs the clock's
main tests first, and uses the last commit, so commit before building.

```powershell
.\tools\linux\x04g\wslc\build.ps1 -Backup C:\clocks\kitchen
```

Keep the previous `bin\kitchen` images until the new ones work: rename the folder before building.

**4. Flash.** With the clock on USB and TECHO5 running, save a copy of its settings on the clock, in case a
newer version changes them in a way the old one can't read:

```powershell
python tools\linux\x04g\wslc\console.py "rm -rf /data/techo5-linux.old; cp -a /data/techo5-linux /data/techo5-linux.old; sync; ls /data"
```

Then restart it into the bootloader:

```powershell
python tools\linux\x04g\wslc\to-bootloader.py
```

Then run the install command from step 5, without `--name`.

**5. Check and save.** The clock should be back in Home Assistant within about two minutes. Then:

```powershell
git push
```

## When something goes wrong

- **Look at the clock over USB.** This works even without Wi-Fi:

  ```powershell
  python tools\linux\x04g\wslc\console.py "cat /etc/techo5-release" "tail -30 /run/boot.log" "grep '^E' /data/techo5-linux/techo5.log | tail"
  ```

  Logs can hold network names and addresses, so read them before sharing.
- **A new build misbehaves:** go to the bootloader and flash the previous images.
- **It won't start, or the console doesn't answer:** unplug it, hold **Volume Down, Mute and Volume Up** while
  plugging it in, press **Mute** then **Volume Up** at "No command", and choose **Reboot to bootloader**.
  Then flash images that worked.
- **`service=api ... factory MAC` in the log:** the clock can't find its network address. A blank first copy
  is handled; two copies that disagree are not (`echod/internal/layout/x04g.go`).
- **Restart loops:** try a 5 V, 2 A charger before anything else. Weak power causes them on this clock.
