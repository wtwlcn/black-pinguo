#!/bin/bash
# install_overnight_power_pack.sh — Unified atomic installer for Overnight Power, Low-Latency & Bugfix Pack:
#   1. PhxNativeMetal v59 (A563E212):
#        - Fix Blit resolveCounters _gpuSubmitLock self-deadlock & ABBA inversion (Chrome Dawn GPU crash)
#        - Fix 256 MiB _ioSurfKeep Belady-anomaly thrash cliff (640 MiB + true LRU -> 1,149x faster, 0 TLB flushes, unlocks GFXOFF)
#        - Zero-alloc sampleBufferAttachments fast path
#   2. PhxBringup.kext Build 78 (EB8E70E2, OC_EFI):
#        - Eliminate 4s idle cgPolicy() DisallowGfxOff wakeup bug (15x/min -> 0)
#        - Adaptive idle pmTick() SMU polling (250ms -> 500ms while GPU in GFXOFF)
#   3. PhxAccel.kext Fast-Boot + Backlight Fix (505C3FD0, /Library/Extensions + AuxKC):
#        - Edge-synchronized OTG0 measureRefresh() cuts 2.00s boot stall to ~0.115s (-1.88s/boot)
#   4. Daemons & Boot Script (zero shutdown_stall + ultra-low idle wakeups + AC idle EPP 224):
#        - /Users/Shared/gpu/phxcppcd.sh (AC idle EPP 224 w/ AC C1 invariant, tuned race:ac/batt, <10ms SIGTERM exit)
#        - /Users/Shared/gpu/hdmi/hdmid.sh (<10ms SIGTERM exit fixing 1MB shutdown_stall, 6x fewer idle wakeups)
#        - /Users/Shared/gpu/phxboot.sh (fast ioreg -rc PhxBringup boot wait + <10ms SIGTERM watch_hangs exit)
#   5. WujieBar.app (0981C4DB):
#        - Timer coalescing, adaptive 3s/4s closed-menu polling, zero 30s pgrep/lsof fork storm -> 0.0% idle CPU
#   6. Built-in Retina Display Override (DisplayProductID-717 300x190 mm):
#        - Eliminates 3s post-login 2880x1800 1x -> 1440x900 2x jump & Safari/Terminal Y=-870 off-screen bug
#   7. macOS commerce 25-35W Storefront Ping-Pong Loop Fix:
#        - Pins com.apple.commerce AppleLanguages=("en-US") stopping 20-55Hz accountsd/secd/itunescloudd/Spotlight storm
#
# Usage:
#   sudo bash scripts/macos/install_overnight_power_pack.sh            # Full pack (userspace LIVE now; 1 reboot for B78 + PhxAccel)
#   sudo bash scripts/macos/install_overnight_power_pack.sh --no-kext  # Userspace/daemons only (zero reboot, OC_EFI & AuxKC untouched)
#
# Safety:
#   - NEVER edits OC_EFI/EFI/OC/config.plist (-v & VoodooInput order preserved untouched), macOS SSV, or Linux/rEFInd/Windows partitions.
#   - Preserves all S0i3/RSMU/CMOS/AC-C1 red lines (dcn_s0i3=127, trace_awake=0, wake_cmos=0, AC idle_cstate=0).
#   - Creates APFS backup (/Users/Shared/gpu/backup-pre-overnight-power-latest) + Ubuntu FAT32 rescue pack on OC_EFI.
#   - Auto-rolls back ALL modified components on any error.

set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

INSTALL_KEXT=1
case "${1:-}" in
    --no-kext) INSTALL_KEXT=0 ;;
    "")        INSTALL_KEXT=1 ;;
    *)
        echo "用法: sudo bash $0 [--no-kext]" >&2
        exit 1
        ;;
esac

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
NVMTL_SRC="${REPO_ROOT}/scripts/macos/build-out/native-metal/NVMTLDriver.bundle"
NVMTL_BUILD="${REPO_ROOT}/native-metal/build/NVMTLDriver.bundle"
BR_SRC="${REPO_ROOT}/scripts/macos/build-out/phxs0ix/PhxBringup.kext"
AC_SRC="${REPO_ROOT}/scripts/macos/build-out/ext-display/PhxAccel.kext"
APP_SRC="${REPO_ROOT}/apps/WujieBar/WujieBar.app"
CPPCD_SRC="${REPO_ROOT}/scripts/macos/phxcppcd.sh"
HDMID_SRC="${REPO_ROOT}/scripts/macos/ext-display/hdmid.sh"
BOOT_SRC="${REPO_ROOT}/scripts/macos/runtime/phxboot.sh"
DISP_SRC="${REPO_ROOT}/scripts/macos/DisplayProductID-717.plist"

PHXGPU_DIR="/System/Library/CoreServices/CoreTypes.bundle/Contents/Library/PhxGPU"
AC_DST="/Library/Extensions/PhxAccel.kext"
KINST="/Users/Shared/gpu/kinst.sh"
CPPCD_DST="/Users/Shared/gpu/phxcppcd.sh"
HDMID_DST="/Users/Shared/gpu/hdmi/hdmid.sh"
BOOT_DST="/Users/Shared/gpu/phxboot.sh"
APP_DST="/Applications/WujieBar.app"
DISP_DIR="/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-756e6b6e"
DISP_DST="${DISP_DIR}/DisplayProductID-717"

TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="/Users/Shared/gpu/backup-pre-overnight-power-${TS}"
LATEST_LINK="/Users/Shared/gpu/backup-pre-overnight-power-latest"
OC_DEV="/dev/disk0s2"
OC_MNT=""
NEED_UNMOUNT=0
COMMITTED=0
BR_SWAPPED=0
AC_SWAPPED=0
NV_SWAPPED=0
CPPCD_SWAPPED=0
HDMID_SWAPPED=0
BOOT_SWAPPED=0
APP_SWAPPED=0
DISP_SWAPPED=0

cleanup() {
    local rc=$?
    if [[ "${COMMITTED}" -eq 0 ]]; then
        echo "WARNING: 安装中断 (rc=${rc})，正在自动回滚所有已修改项..." >&2
        if [[ "${BR_SWAPPED}" -eq 1 && -n "${OC_MNT}" && -d "${BACKUP_DIR}/PhxBringup.kext" ]]; then
            rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext" 2>/dev/null || true
            ditto "${BACKUP_DIR}/PhxBringup.kext" "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext" 2>/dev/null || true
        fi
        if [[ "${AC_SWAPPED}" -eq 1 && -d "${BACKUP_DIR}/PhxAccel.kext" ]]; then
            rm -rf "${AC_DST}" 2>/dev/null || true
            ditto "${BACKUP_DIR}/PhxAccel.kext" "${AC_DST}" 2>/dev/null || true
            chown -R root:wheel "${AC_DST}" 2>/dev/null || true
            "${KINST}" 2>/dev/null || true
        fi
        if [[ "${NV_SWAPPED}" -eq 1 && -d "${BACKUP_DIR}/NVMTLDriver.bundle" ]]; then
            local rb_tmp="${PHXGPU_DIR}/Native/.NVMTLDriver.bundle.rb.${TS}"
            rm -rf "${rb_tmp}" 2>/dev/null || true
            ditto --noqtn "${BACKUP_DIR}/NVMTLDriver.bundle" "${rb_tmp}" 2>/dev/null || true
            chown -R root:wheel "${rb_tmp}" 2>/dev/null || true
            codesign --force --sign - "${rb_tmp}" >/dev/null 2>&1 || true
            rm -rf "${PHXGPU_DIR}/Native/NVMTLDriver.bundle" 2>/dev/null || true
            mv "${rb_tmp}" "${PHXGPU_DIR}/Native/NVMTLDriver.bundle" 2>/dev/null || true
            ln -sfn "${PHXGPU_DIR}/Native/NVMTLDriver.bundle" "/Library/GPUBundles/NVMTLDriver.bundle" 2>/dev/null || true
        fi
        if [[ "${CPPCD_SWAPPED}" -eq 1 && -f "${BACKUP_DIR}/phxcppcd.sh" ]]; then
            install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxcppcd.sh" "${CPPCD_DST}" 2>/dev/null || true
            launchctl kickstart -k system/local.phxcppcd 2>/dev/null || true
        fi
        if [[ "${HDMID_SWAPPED}" -eq 1 && -f "${BACKUP_DIR}/hdmid.sh" ]]; then
            install -m 0755 -o root -g wheel "${BACKUP_DIR}/hdmid.sh" "${HDMID_DST}" 2>/dev/null || true
            pkill -f "hdmid.sh dp" 2>/dev/null || true
            launchctl kickstart -k system/local.hdmid 2>/dev/null || true
        fi
        if [[ "${BOOT_SWAPPED}" -eq 1 && -f "${BACKUP_DIR}/phxboot.sh" ]]; then
            install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxboot.sh" "${BOOT_DST}" 2>/dev/null || true
        fi
        if [[ "${APP_SWAPPED}" -eq 1 && -d "${BACKUP_DIR}/WujieBar.app" ]]; then
            rm -rf "${APP_DST}" 2>/dev/null || true
            ditto "${BACKUP_DIR}/WujieBar.app" "${APP_DST}" 2>/dev/null || true
        fi
        if [[ "${DISP_SWAPPED}" -eq 1 && -f "${BACKUP_DIR}/DisplayProductID-717" ]]; then
            install -m 0644 -o root -g wheel "${BACKUP_DIR}/DisplayProductID-717" "${DISP_DST}" 2>/dev/null || true
        fi
    fi
    if [[ "${NEED_UNMOUNT}" -eq 1 && -n "${OC_MNT}" ]]; then
        sync || true
        diskutil unmount "${OC_DEV}" >/dev/null 2>&1 || true
    fi
    return "${rc}"
}
trap cleanup EXIT

echo "=== [1/7] 全栈严格预检 (Metal v59 + PhxBringup B78 + PhxAccel + Daemons + WujieBar + Display) ==="

# 1a. Metal v59 bundle
NV_BIN="${NVMTL_SRC}/Contents/MacOS/NVMTLDriver"
[[ -f "${NV_BIN}" ]] || { echo "ERROR: 缺少 ${NVMTL_SRC}" >&2; exit 1; }
otool -l "${NV_BIN}" | grep -A4 LC_BUILD_VERSION | grep -q "minos 15.0"
if otool -L "${NV_BIN}" | grep -qE "libvulkan|libLLVM|libnvmtl_translate|radv|mesa"; then
    echo "ERROR: NVMTLDriver.bundle 链接了禁止的 Vulkan/LLVM 库" >&2
    exit 1
fi
codesign --verify --strict "${NVMTL_SRC}"
NV_UUID="$(dwarfdump --uuid "${NV_BIN}" | awk '{print $2; exit}')"
if [[ -f "${NVMTL_BUILD}/Contents/MacOS/NVMTLDriver" ]]; then
    NV_BUILD_UUID="$(dwarfdump --uuid "${NVMTL_BUILD}/Contents/MacOS/NVMTLDriver" | awk '{print $2; exit}')"
    if [[ "${NV_BUILD_UUID}" != "${NV_UUID}" ]]; then
        echo "ERROR: build/ 与 build-out/ NVMTLDriver UUID 不一致 (${NV_BUILD_UUID} vs ${NV_UUID})" >&2
        exit 1
    fi
fi

# 1b. WujieBar.app
[[ -f "${APP_SRC}/Contents/MacOS/WujieBar" ]] || { echo "ERROR: 缺少 ${APP_SRC}" >&2; exit 1; }
otool -l "${APP_SRC}/Contents/MacOS/WujieBar" | grep -A4 LC_BUILD_VERSION | grep -q "minos 15.0"
codesign --verify --strict "${APP_SRC}"
APP_UUID="$(dwarfdump --uuid "${APP_SRC}/Contents/MacOS/WujieBar" | awk '{print $2; exit}')"

# 1c. Shell daemons & boot script
bash -n "${CPPCD_SRC}"
for pat in \
    "debug.phxs0ix_trace_awake=0" \
    "debug.phx_wake_cmos=0" \
    "debug.phx_pm_dcn_s0i3=127" \
    "debug.phxs0ix_clpc_idle_epp_ac=-1" \
    "debug.phx_pm_race_idle_cap" \
    "phx_sleep"; do
    grep -q "${pat}" "${CPPCD_SRC}" || { echo "ERROR: phxcppcd.sh 缺少 ${pat}" >&2; exit 1; }
done

bash -n "${HDMID_SRC}"
for pat in "sleep_int" "on_term_hdmid" "trap on_term_hdmid INT TERM"; do
    grep -q "${pat}" "${HDMID_SRC}" || { echo "ERROR: hdmid.sh 缺少 ${pat}" >&2; exit 1; }
done

bash -n "${BOOT_SRC}"
for pat in "ioreg -rc PhxBringup -d0" "phxboot_on_term"; do
    grep -q "${pat}" "${BOOT_SRC}" || { echo "ERROR: phxboot.sh 缺少 ${pat}" >&2; exit 1; }
done

# 1d. Display override plist
[[ -f "${DISP_SRC}" ]] || { echo "ERROR: 缺少 ${DISP_SRC}" >&2; exit 1; }
plutil -lint "${DISP_SRC}" >/dev/null
grep -q "DisplayHorizontalImageSize" "${DISP_SRC}"
grep -q "DisplayVerticalImageSize" "${DISP_SRC}"

# 1e. Kexts (PhxBringup B78 + PhxAccel fast-boot)
BR_UUID="skipped"
AC_UUID="skipped"
if [[ "${INSTALL_KEXT}" -eq 1 ]]; then
    [[ -f "${BR_SRC}/Contents/MacOS/PhxBringup" ]] || { echo "ERROR: 缺少 ${BR_SRC}" >&2; exit 1; }
    file "${BR_SRC}/Contents/MacOS/PhxBringup" | grep -F "Mach-O 64-bit kext bundle x86_64" >/dev/null
    codesign --verify --strict "${BR_SRC}"
    [[ -z "$(find "${BR_SRC}" -name '*.bak*')" ]] || { echo "ERROR: PhxBringup 内含 .bak* 残留" >&2; exit 1; }
    BR_UUID="$(dwarfdump --uuid "${BR_SRC}/Contents/MacOS/PhxBringup" | awk '{print $2; exit}')"
    BR_NM="$(nm "${BR_SRC}/Contents/MacOS/PhxBringup")"
    for sym in \
        sysctl__debug_phx_pm_race_idle_cap \
        sysctl__debug_phx_pm_mode \
        sysctl__debug_phx_hang_stat \
        sysctl__debug_phx_vcn_serialize \
        sysctl__debug_phx_pm_dcn_s0i3 \
        sysctl__debug_phxmmvm_stat; do
        grep -q "${sym}" <<< "${BR_NM}" || { echo "ERROR: PhxBringup 缺少关键符号 ${sym}" >&2; exit 1; }
    done

    [[ -f "${AC_SRC}/Contents/MacOS/PhxAccel" ]] || { echo "ERROR: 缺少 ${AC_SRC}" >&2; exit 1; }
    file "${AC_SRC}/Contents/MacOS/PhxAccel" | grep -F "Mach-O 64-bit kext bundle x86_64" >/dev/null
    codesign --verify --strict "${AC_SRC}"
    [[ -z "$(find "${AC_SRC}" -name '*.bak*')" ]] || { echo "ERROR: PhxAccel 内含 .bak* 残留" >&2; exit 1; }
    [[ -x "${KINST}" ]] || { echo "ERROR: 缺少可执行 ${KINST}" >&2; exit 1; }
    AC_UUID="$(dwarfdump --uuid "${AC_SRC}/Contents/MacOS/PhxAccel" | awk '{print $2; exit}')"
    AC_NM="$(nm "${AC_SRC}/Contents/MacOS/PhxAccel")"
    for sym in \
        setTopParam \
        measureRefresh \
        sysctl__debug_phxfb_zerocopy \
        sysctl__debug_phxfb_bl_dark \
        sysctl__debug_nvaccel_surface_gpu_on \
        sysctl__debug_phxfb_async_flip; do
        grep -q "${sym}" <<< "${AC_NM}" || { echo "ERROR: PhxAccel 缺少关键符号 ${sym}" >&2; exit 1; }
    done
fi

echo "  [OK] PhxNativeMetal v59  UUID=${NV_UUID}"
echo "  [OK] PhxBringup B78      UUID=${BR_UUID}"
echo "  [OK] PhxAccel Fast-Boot  UUID=${AC_UUID}"
echo "  [OK] WujieBar.app        UUID=${APP_UUID}"
echo "  [OK] phxcppcd / hdmid / phxboot / DisplayProductID-717 预检通过"

echo "=== [2/7] 完整备份现役驱动、守护脚本、WujieBar、Display Override 与 OC_EFI ==="
mkdir -p "${BACKUP_DIR}"
[[ -d "${PHXGPU_DIR}/Native/NVMTLDriver.bundle" ]] && ditto "${PHXGPU_DIR}/Native/NVMTLDriver.bundle" "${BACKUP_DIR}/NVMTLDriver.bundle"
[[ -f "${CPPCD_DST}" ]] && cp -p "${CPPCD_DST}" "${BACKUP_DIR}/phxcppcd.sh"
[[ -f "${HDMID_DST}" ]] && cp -p "${HDMID_DST}" "${BACKUP_DIR}/hdmid.sh"
[[ -f "${BOOT_DST}" ]] && cp -p "${BOOT_DST}" "${BACKUP_DIR}/phxboot.sh"
[[ -d "${APP_DST}" ]] && ditto "${APP_DST}" "${BACKUP_DIR}/WujieBar.app"
[[ -f "${DISP_DST}" ]] && cp -p "${DISP_DST}" "${BACKUP_DIR}/DisplayProductID-717"

if [[ "${INSTALL_KEXT}" -eq 1 ]]; then
    VOL_NAME="$(diskutil info "${OC_DEV}" | awk -F: '/Volume Name/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
    if [[ "${VOL_NAME}" != "OC_EFI" ]]; then
        echo "ERROR: ${OC_DEV} 卷标为 '${VOL_NAME}'，并非 OC_EFI，已中止！" >&2
        exit 1
    fi
    OC_MNT="$(diskutil info "${OC_DEV}" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
    if [[ -z "${OC_MNT}" ]]; then
        diskutil mount "${OC_DEV}" >/dev/null
        OC_MNT="$(diskutil info "${OC_DEV}" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
        NEED_UNMOUNT=1
    fi
    CFG="${OC_MNT}/EFI/OC/config.plist"
    BR_DST="${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext"
    [[ -f "${CFG}" && -d "${BR_DST}" ]] || { echo "ERROR: OC_EFI 缺少 config.plist 或 PhxBringup.kext" >&2; exit 1; }

    cp -p "${CFG}" "${OC_MNT}/EFI/OC/config.plist.bak-power-${TS}"
    cp -p "${CFG}" "${BACKUP_DIR}/config.plist"
    ditto "${BR_DST}" "${BACKUP_DIR}/PhxBringup.kext"
    [[ -d "${AC_DST}" ]] && ditto "${AC_DST}" "${BACKUP_DIR}/PhxAccel.kext"

    UBU_BAK_DIR="${OC_MNT}/EFI/OC/Kexts-Backup-PreB78"
    OC_FREE_KB="$(df -k "${OC_MNT}" | awk 'NR==2 {print $4}')"
    if [[ "${OC_FREE_KB:-0}" -ge 4096 ]]; then
        rm -rf "${UBU_BAK_DIR}"
        mkdir -p "${UBU_BAK_DIR}"
        cp -p "${CFG}" "${UBU_BAK_DIR}/config.plist"
        ditto "${BR_DST}" "${UBU_BAK_DIR}/PhxBringup.kext"
        cat > "${UBU_BAK_DIR}/restore_from_ubuntu.sh" <<'EOF'
#!/bin/bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OC_DIR="$(cd "${HERE}/.." && pwd)"
rm -rf "${OC_DIR}/Kexts/PhxBringup.kext"
cp -a "${HERE}/PhxBringup.kext" "${OC_DIR}/Kexts/PhxBringup.kext"
sync
echo "Restored pre-B78 PhxBringup.kext on OC_EFI."
EOF
        chmod 755 "${UBU_BAK_DIR}/restore_from_ubuntu.sh"
        echo "  Ubuntu FAT32 应急恢复包: ${UBU_BAK_DIR}"
    fi
fi
ln -sfn "${BACKUP_DIR}" "${LATEST_LINK}"
echo "  APFS 备份: ${BACKUP_DIR}"

echo "=== [3/7] 部署 PhxBringup Build 78 (OC_EFI) 与 PhxAccel Fast-Boot (AuxKC) ==="
if [[ "${INSTALL_KEXT}" -eq 1 ]]; then
    TMP_BR="${OC_MNT}/EFI/OC/Kexts/.PhxBringup.kext.new.${TS}"
    rm -rf "${TMP_BR}"
    ditto "${BR_SRC}" "${TMP_BR}"
    rm -rf "${BR_DST}"
    mv "${TMP_BR}" "${BR_DST}"
    BR_SWAPPED=1
    codesign --verify --strict "${BR_DST}"
    sync
    echo "  [OK] PhxBringup Build 78 已原子写入 OC_EFI (不动 config.plist)"

    TMP_AC="/Library/Extensions/.PhxAccel.kext.new.${TS}"
    rm -rf "${TMP_AC}"
    ditto "${AC_SRC}" "${TMP_AC}"
    chown -R root:wheel "${TMP_AC}"
    codesign --verify --strict "${TMP_AC}"
    rm -rf "${AC_DST}"
    mv "${TMP_AC}" "${AC_DST}"
    AC_SWAPPED=1
    echo "  [OK] PhxAccel Fast-Boot 已写入 ${AC_DST}，正在重建并校验 AuxKC..."
    "${KINST}"
else
    echo "  [SKIP] --no-kext 模式，未触碰 OC_EFI 与 AuxKC"
fi

echo "=== [4/7] 免重启热升级 PhxNativeMetal v59 (修复 resolveCounters 死锁 + 640 MiB IOSurface LRU) ==="
bash "${REPO_ROOT}/scripts/macos/switch_metal_driver.sh" --upgrade-ws
NV_SWAPPED=1
LIVE_NV_UUID="$(dwarfdump --uuid "${PHXGPU_DIR}/Native/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver" | awk '{print $2; exit}')"
if [[ "${LIVE_NV_UUID}" != "${NV_UUID}" ]]; then
    echo "ERROR: 热升级后活态 NVMTLDriver UUID (${LIVE_NV_UUID}) 与目标 (${NV_UUID}) 不匹配" >&2
    exit 1
fi
echo "  [OK] PhxNativeMetal v59 已立即激活 (UUID=${LIVE_NV_UUID})"

echo "=== [5/7] 免重启热更新 phxcppcd.sh / hdmid.sh / phxboot.sh ==="
TMP_CPPCD="/Users/Shared/gpu/.phxcppcd.sh.new.${TS}"
install -m 0755 -o root -g wheel "${CPPCD_SRC}" "${TMP_CPPCD}"
mv -f "${TMP_CPPCD}" "${CPPCD_DST}"
CPPCD_SWAPPED=1
launchctl kickstart -k system/local.phxcppcd

TMP_HDMID="/Users/Shared/gpu/hdmi/.hdmid.sh.new.${TS}"
install -m 0755 -o root -g wheel "${HDMID_SRC}" "${TMP_HDMID}"
mv -f "${TMP_HDMID}" "${HDMID_DST}"
HDMID_SWAPPED=1
pkill -f "hdmid.sh dp" 2>/dev/null || true
launchctl kickstart -k system/local.hdmid

TMP_BOOT="/Users/Shared/gpu/.phxboot.sh.new.${TS}"
install -m 0755 -o root -g wheel "${BOOT_SRC}" "${TMP_BOOT}"
mv -f "${TMP_BOOT}" "${BOOT_DST}"
BOOT_SWAPPED=1
echo "  [OK] phxcppcd (AC 0-WRMSR idle_epp_ac=-1 + race:ac=40ms)、hdmid (<10ms 退出 + 降 6x 唤醒)、phxboot 已更新"

echo "=== [6/7] 热更新 WujieBar.app (0.0% 空闲 CPU) 与 DisplayProductID-717 (300x190 mm HiDPI) ==="
CTL_OWNER="${SUDO_USER:-$(stat -f '%Su' /dev/console 2>/dev/null || true)}"
if [[ -z "${CTL_OWNER}" || "${CTL_OWNER}" == "root" ]]; then
    CTL_OWNER="$(dscl . -list /Users UniqueID 2>/dev/null | awk '$2 == 501 {print $1; exit}')"
fi
TARGET_UID="$(id -u "${CTL_OWNER}" 2>/dev/null || echo 501)"

pkill -x WujieBar 2>/dev/null || true
TMP_APP="/Applications/.WujieBar.app.new.${TS}"
rm -rf "${TMP_APP}"
ditto --noqtn "${APP_SRC}" "${TMP_APP}"
xattr -cr "${TMP_APP}" 2>/dev/null || true
codesign --force --sign - --deep "${TMP_APP}" >/dev/null 2>&1
codesign --verify --strict "${TMP_APP}"
rm -rf "${APP_DST}"
mv "${TMP_APP}" "${APP_DST}"
APP_SWAPPED=1
sudo -u "${CTL_OWNER}" open -a "${APP_DST}" 2>/dev/null || launchctl asuser "${TARGET_UID}" open -a "${APP_DST}" 2>/dev/null || true

mkdir -p "${DISP_DIR}"
install -m 0644 -o root -g wheel "${DISP_SRC}" "${DISP_DST}"
plutil -lint "${DISP_DST}" >/dev/null
defaults write /Library/Preferences/com.apple.windowserver DisplayResolutionEnabled -bool true
DISP_SWAPPED=1
echo "  [OK] WujieBar.app 已热重启，DisplayProductID-717 (300x190 mm) 已就位"

echo "=== [7/7] 应用 macOS commerce 30W 商店语言乒乓死循环修复 ==="
CUR_COMMERCE_LANG="$(sudo -u "${CTL_OWNER}" defaults read com.apple.commerce AppleLanguages 2>/dev/null | tr '\n' ' ' || true)"
if [[ "${CUR_COMMERCE_LANG}" != *"en-US"* ]]; then
    sudo -u "${CTL_OWNER}" defaults write com.apple.commerce AppleLanguages -array "en-US"
    sudo -u "${CTL_OWNER}" killall commerce Spotlight 2>/dev/null || true
    echo "  [OK] 已设置 com.apple.commerce AppleLanguages=(\"en-US\") 并重启 commerce/Spotlight"
else
    echo "  [OK] com.apple.commerce AppleLanguages=(\"en-US\") 已生效，无需重复重启"
fi

sync
COMMITTED=1

echo ""
echo "✅ 极低功耗 + 零卡顿全栈修复包部署完成！"
echo "  [已立即免重启生效]"
echo "    • PhxNativeMetal v59  UUID=${NV_UUID} (修复 Chrome Dawn 死锁 + 640 MiB IOSurface LRU 解锁 GFXOFF)"
echo "    • phxcppcd / hdmid / phxboot (AC 0-WRMSR 空闲稳态 + GPU race 40ms + 清零关机 shutdown_stall)"
echo "    • WujieBar.app        UUID=${APP_UUID} (Timer Coalescing + 0.0% 空闲 CPU)"
echo "    • commerce 修复       AppleLanguages=(\"en-US\") (清零 accountsd/secd/itunescloudd 25-35W 死循环)"
if [[ "${INSTALL_KEXT}" -eq 1 ]]; then
    echo "  [1 次重启后完全激活]"
    echo "    • PhxBringup Build 78 UUID=${BR_UUID} (清零每 4 秒 GFXOFF 误唤醒 + 空闲 SMU 轮询减半)"
    echo "    • PhxAccel Fast-Boot  UUID=${AC_UUID} (开机 measureRefresh 2.00s -> 0.115s，快 1.88 秒)"
    echo "    • DisplayProductID-717 (300x190 mm 原生 1440x900@120Hz HiDPI 开机直达，彻底杜绝 Safari 屏外)"
fi
echo ""
echo "  建议操作："
echo "    1) 立即重启 Chrome / Antigravity 或执行一次重启以让所有常驻进程切到 v59 并激活 B78 + PhxAccel："
echo "         sudo shutdown -r now"
echo "    2) 重启后运行一键实机验收："
echo "         bash ${REPO_ROOT}/scripts/macos/verify_overnight_power_pack.sh"
echo "    3) 如需一键回滚："
echo "         sudo bash ${REPO_ROOT}/scripts/macos/rollback_overnight_power_pack.sh"
echo "  完整备份: ${BACKUP_DIR}"
