#!/bin/sh
# x04g-wifi-bringup.sh: the MediaTek CONSYS_MT8167 Wi-Fi bring-up for the Xiaomi Mi Smart Clock
# (X04G, MT8167S, armv7).
#
# The stock kernel binds the MT8167 Wi-Fi (soc/wifi@180f0000, "mt-wifi") and wlan_drv_gen2 loads, but
# wlan0 never appears unless this runs: the CONSYS co-processor stays uninitialized. dmesg stops at
#     [HIF-SDIO]mtk_wcn_wmt_wlan_reg:wmt wlan cb register
# and /proc/driver/wmt_dbg does not exist, even with all three modules loaded. The chip stays dark until
# the MediaTek WMT daemons run and the chip is then powered on explicitly. /dev/wmtWifi must not be
# written before the daemons have run: on an uninitialized chip that is an immediate kernel panic.
#
# Stock Android does this from /vendor/etc/init:
#   init.wmt_drv.rc:      insmod /vendor/lib/modules/wmt_drv.ko
#   init_connectivity.rc: start wmt_loader (oneshot) and wmt_launcher -p /vendor/firmware/; when
#                         vendor.connsys.driver.ready=yes, write "0x7 9 1" to /proc/driver/wmt_dbg
#   init.wlan_drv.rc:     on vendor.connsys.driver.ready=yes, insmod wmt_chrdev_wifi.ko and
#                         wlan_drv_${ro.vendor.wlan.gen}.ko (gen2), then start wlan_assistant
# wmt_loader detects the chip and does the power handshake, and sets vendor.connsys.driver.ready; every
# later step hangs off that property. On Android the Wi-Fi HAL powers the chip on through /dev/wmtWifi.
# There is no HAL here, so this script does it.
#
# Firmware, all from the unit's own /vendor/firmware:
#   ROMv2_lm_patch_1_0_hdr.bin  179811 B  downloaded by wmt_launcher
#   ROMv2_lm_patch_1_1_hdr.bin  316796 B  downloaded by wmt_launcher
#   WIFI_RAM_CODE_8167          441872 B  requested by wlan_drv_gen2
#   WMT_SOC.cfg                     80 B  coex_wmt_ant_mode=1, GPS LNA off
# The MT8167 CONSYS has no separate WM co-processor image. This set is what the stock unit boots Wi-Fi
# with.
#
# The three daemons (wmt_loader, wmt_launcher, wlan_assistant) are Android bionic ELF32 ARM binaries whose
# interpreter is /system/bin/linker. Alpine has neither that linker nor the bionic libraries, so a
# minimal 32-bit runtime goes under $WIFI_ROOT, taken from the unit's own stock super partition by
# tools/linux/x04g/extract-vendor.py:
#   bin/                                     the three daemons, from the vendor volume
#   system/bin/linker                        from the runtime APEX
#   system/lib/libc.so libm.so libdl.so      from the runtime APEX
#   system/lib/liblog.so libcutils.so libc++.so libbase.so
#   system/lib/libnl.so                      only wlan_assistant needs it
# The kernel modules (wmt_drv.ko, wmt_chrdev_wifi.ko, wlan_drv_gen2.ko) come from the vendor tree.
#
# Call x04g_wifi_consys_up before wpa_supplicant runs.

WIFI_ROOT=${WIFI_ROOT:-/usr/lib/techo5/wifi}
LINKER=$WIFI_ROOT/system/bin/linker
BIONIC_LIBS=$WIFI_ROOT/system/lib
WIFI_BIN=$WIFI_ROOT/bin
FIRMWARE=${FIRMWARE:-/vendor/firmware}
MODULES=${MODULES:-/vendor/lib/modules}
WLAN_GEN=${WLAN_GEN:-gen2}                 # ro.vendor.wlan.gen on the unit
WLAN_WAIT=${WLAN_WAIT:-25}                # seconds to wait for wlan0
PROPERTY_SHIM=$BIONIC_LIBS/libtecho5-wmt-properties.so

log() { echo "x04g-wifi: $*"; }

# Run one of the Android bionic daemons through the imported linker.
android() {
    LD_LIBRARY_PATH="$BIONIC_LIBS${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
        "$LINKER" "$@"
}

# wmt_drv registers the wmtdetect char device, wmt_chrdev_wifi the wmtWifi one.
# Majors are assigned dynamically; with a minimal /dev
# (mdev, no devtmpfs) the nodes may not appear on their own, so find the major in
# /proc/devices and create the node if it is absent.
ensure_wmt_node() {
    local node="$1" name="$2" maj
    [ -c "/dev/$node" ] && return 0
    mdev -s
    [ -c "/dev/$node" ] && return 0
    maj=$(awk -v name="$name" '$2==name{print $1}' /proc/devices 2>/dev/null)
    [ -n "$maj" ] && mknod "/dev/$node" c "$maj" 0
}

x04g_launcher_open() {
    local fd
    for fd in "/proc/$1/fd/"*; do
        [ "$(readlink "$fd" 2>/dev/null)" = /dev/stpwmt ] && return 0
    done
    return 1
}

# The X04G factory address lives at these offsets in nvram and nvdata. Check
# both copies before replacing the address the Android-less driver generated.
x04g_read_factory_mac() {
    dd if="$1" bs=1 skip="$2" count=6 2>/dev/null | od -An -tx1 | tr -d ' \n'
}

x04g_set_factory_mac() {
    local mac mirror address
    mac=$(x04g_read_factory_mac /dev/mmcblk0p2 131206)
    mirror=$(x04g_read_factory_mac /dev/mmcblk0p20 208900)
    # A blank first record, as an NVRAM wipe leaves it: the mirror is the address.
    [ "$mac" != 000000000000 ] || mac=$mirror
    case "$mac" in
        000000000000|?[13579bdf]*|*[!0-9a-f]*)
            log "invalid factory Wi-Fi address"; return 1 ;;
    esac
    if [ "${#mac}" -ne 12 ] || [ "$mac" != "$mirror" ]; then
        log "factory Wi-Fi address records do not agree"
        return 1
    fi
    address=$(printf '%s' "$mac" | sed 's/../&:/g; s/:$//')
    [ "$(cat /sys/class/net/wlan0/address 2>/dev/null)" = "$address" ] && return 0
    if pidof wpa_supplicant >/dev/null; then
        log "supplicant already running; not changing the Wi-Fi address"
        return 1
    fi
    ip link set wlan0 down && ip link set wlan0 address "$address" || return 1
    [ "$(cat /sys/class/net/wlan0/address 2>/dev/null)" = "$address" ] || return 1
    log "factory Wi-Fi address set"
}

x04g_wifi_consys_up() {
    local f n status=0 launcher
    if [ -d /sys/class/net/wlan0 ]; then
        x04g_set_factory_mac || log "keeping the driver's Wi-Fi address"
        return 0
    fi
    for f in WMT_SOC.cfg ROMv2_lm_patch_1_0_hdr.bin ROMv2_lm_patch_1_1_hdr.bin WIFI_RAM_CODE_8167; do
        [ -s "$FIRMWARE/$f" ] || { log "missing firmware: $f; leaving radio off"; return 1; }
    done
    [ -s "$PROPERTY_SHIM" ] || { log "missing launcher property shim; leaving radio off"; return 1; }
    # A newline here makes the kernel look in a nonexistent directory. If
    # WMT_SOC.cfg cannot be opened, the stock driver's error path panics.
    printf '%s' "$FIRMWARE" > /sys/module/firmware_class/parameters/path ||
        { log "could not set firmware path; leaving radio off"; return 1; }

    # 1. CONSYS/WM driver: creates /proc/driver/wmt_dbg + the wmtdetect class.
    if ! grep -q '^wmt_drv ' /proc/modules 2>/dev/null; then
        insmod "$MODULES/wmt_drv.ko" || { log "insmod wmt_drv failed"; return 1; }
    fi

    # 2. wmt_loader: chip-id detect + external-combo power-on; sets
    #    vendor.connsys.driver.ready. On stock it is oneshot; run to completion.
    ensure_wmt_node wmtdetect mtk_wmt_detect || { log "no /dev/wmtdetect"; return 1; }
    android "$WIFI_BIN/wmt_loader" || status=$?
    # The stock loader returns 2 on Alpine when its property write fails.
    # Only continue if the kernel interfaces show the initialization worked.
    if { [ "$status" -ne 0 ] && [ "$status" -ne 2 ]; } ||
       [ ! -e /proc/driver/wmt_dbg ] || ! ensure_wmt_node stpwmt mtk_stp_wmt; then
        log "wmt_loader did not initialize CONSYS (status $status); leaving radio off"
        return 1
    fi

    # 3. Keep the launcher running to answer firmware-patch requests. The
    # preload exposes just the two Android boot properties it needs.
    LD_LIBRARY_PATH="$BIONIC_LIBS" LD_PRELOAD="$PROPERTY_SHIM" \
        "$LINKER" "$WIFI_BIN/wmt_launcher" -p "$FIRMWARE/" </dev/null >/run/x04g-wmt-launcher.log 2>&1 &
    launcher=$!
    n=0
    until x04g_launcher_open "$launcher" && dmesg | grep -q 'luncher set STP mode success'; do
        n=$((n+1))
        if [ "$n" -ge 50 ] || ! kill -0 "$launcher" 2>/dev/null; then
            kill "$launcher" 2>/dev/null
            log "wmt_launcher did not set STP mode; leaving radio off"
            return 1
        fi
        sleep 0.2
    done
    echo "0x7 9 1" > /proc/driver/wmt_dbg 2>/dev/null || { log "WMT power setup failed"; return 1; }

    # 4. Wi-Fi MAC driver + chrdev (stock loads both after CONSYS is ready).
    grep -q '^wmt_chrdev_wifi ' /proc/modules 2>/dev/null || \
        insmod "$MODULES/wmt_chrdev_wifi.ko" || { log "insmod wmt_chrdev_wifi failed"; return 1; }
    grep -q '^wlan_drv' /proc/modules 2>/dev/null || \
        insmod "$MODULES/wlan_drv_${WLAN_GEN}.ko" || { log "insmod wlan_drv_${WLAN_GEN} failed"; return 1; }
    ensure_wmt_node wmtWifi mtk_wmt_wifi_chrdev || { log "no /dev/wmtWifi"; return 1; }

    # 5. Wait for the debug request's loopback power-on to finish patching
    # CONSYS before asking the Wi-Fi driver to power on.
    n=0
    until dmesg | grep -q 'AF FUNC ON.*lpbk:2'; do
        n=$((n+1))
        if [ "$n" -ge 15 ] || ! x04g_launcher_open "$launcher"; then
            log "CONSYS power-on did not finish; leaving Wi-Fi off"
            return 1
        fi
        sleep 1
    done
    x04g_launcher_open "$launcher" || return 1
    # This driver can return a short write even though it created wlan0.
    printf '1\n' > /dev/wmtWifi || log "short Wi-Fi power write; checking wlan0"

    # 6. Wait for the netdev, then bring it up for the supplicant.
    n=0
    while [ ! -e /sys/class/net/wlan0 ]; do
        sleep 1; n=$((n+1))
        [ "$n" -ge "$WLAN_WAIT" ] && { log "wlan0 did not appear within ${WLAN_WAIT}s"; return 1; }
    done
    x04g_set_factory_mac || log "keeping the driver's Wi-Fi address"
    ip link set wlan0 up 2>/dev/null || return 1
    log "wlan0 is up; wpa_supplicant takes it from here"
    return 0
}

# Run directly: just do the CONSYS init (the caller wires in wpa_supplicant via
# t5_wifi_conf / the rootfs Wi-Fi service).
case "${1:-}" in
    up) x04g_wifi_consys_up ;;
    set-mac) x04g_set_factory_mac ;;
esac
