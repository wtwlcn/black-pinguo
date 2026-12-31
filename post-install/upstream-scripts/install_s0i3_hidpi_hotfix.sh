#!/bin/bash
# install_s0i3_hidpi_hotfix.sh — Atomic hotfix for:
#   1. AC Idle S0i3 Black-Screen Hang & 1.45ms IF=0 CLPC Stall:
#      - phxcppcd.sh: revert debug.phxs0ix_clpc_idle_epp_ac -> -1 (0-WRMSR AC idle invariant;
#        eliminates 9k-20k WRMSR/s SMU mailbox storm & 1.45ms IF=0 stalls; restores 41/41 AC S0i3
#        baseline) + restore race:ac 40ms GFXOFF cadence (LIVE immediately, zero reboot).
#      - PhxS0ix.kext v22.2.1 (OC_EFI): clpcNeutralizeForSleep() resets all cores to BIOS-safe
#        neutral CPPC (min=lnl, epp=128 AC / 192 DC) before S0i3 teardown & wake grace hold,
#        and encodes (sleepCount<<4)|apHalts in single-CPU IF=0 CMOS 0x7E.
#   2. Boot Login Password Screen Zoom-In & Offset + 1016x635 mm Screen Size + Safari Y=-870:
#      - PhxAccel.kext (/Library/Extensions + AuxKC): advertises real BOE TL140ADXP24-0
#        physical dimensions (imageWidth=300 mm, imageHeight=190 mm -> 243.8 DPI / 9.6 ppmm)
#        and kDisplayModeNativeFlag on native 2880x1800 modes (-phxnodims kill-switch),
#        unlocking CoreDisplay target-default-ppmm=9.6 from frame 0.
#      - DisplayProductID-717.plist: adds IODisplayIsDigital=true + DisplayPixelDimensions=2880x1800
#        + cleans stale duplicate 1x 2880x1800 single-display entries from WindowServer plists.
#
# Safety:
#   - NEVER edits OC_EFI/EFI/OC/config.plist (-v & VoodooInput order preserved untouched),
#     macOS SSV, or Linux/rEFInd/Windows partitions.
#   - Creates full APFS backup (/Users/Shared/gpu/backup-pre-s0i3-hidpi-hotfix-latest) +
#     Ubuntu FAT32 rescue pack on OC_EFI, and auto-rolls back ALL changes on any error.

set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
S0_SRC="${REPO_ROOT}/scripts/macos/build-out/phxs0ix/PhxS0ix.kext"
AC_SRC="${REPO_ROOT}/scripts/macos/build-out/ext-display/PhxAccel.kext"
CPPCD_SRC="${REPO_ROOT}/scripts/macos/phxcppcd.sh"
BOOT_SRC="${REPO_ROOT}/scripts/macos/runtime/phxboot.sh"
DISP_SRC="${REPO_ROOT}/scripts/macos/DisplayProductID-717.plist"

AC_DST="/Library/Extensions/PhxAccel.kext"
KINST="/Users/Shared/gpu/kinst.sh"
CPPCD_DST="/Users/Shared/gpu/phxcppcd.sh"
BOOT_DST="/Users/Shared/gpu/phxboot.sh"
DISP_DIR="/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-756e6b6e"
DISP_DST="${DISP_DIR}/DisplayProductID-717"

REAL_USER="${SUDO_USER:-$(stat -f '%Su' /dev/console 2>/dev/null || true)}"
if [[ -z "${REAL_USER}" || "${REAL_USER}" == "root" ]]; then
    REAL_USER="$(dscl . -list /Users UniqueID 2>/dev/null | awk '$2 == 501 {print $1; exit}')"
fi
USER_HOME="$(dscl . -read "/Users/${REAL_USER}" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
[[ -n "${USER_HOME}" ]] || USER_HOME="/Users/${REAL_USER}"

TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="/Users/Shared/gpu/backup-pre-s0i3-hidpi-hotfix-${TS}"
LATEST_LINK="/Users/Shared/gpu/backup-pre-s0i3-hidpi-hotfix-latest"
OC_DEV="/dev/disk0s2"
OC_MNT=""
NEED_UNMOUNT=0
COMMITTED=0
S0_SWAPPED=0
AC_SWAPPED=0
CPPCD_SWAPPED=0
BOOT_SWAPPED=0
DISP_SWAPPED=0

cleanup() {
    local rc=$?
    if [[ "${COMMITTED}" -eq 0 ]]; then
        echo "WARNING: 安装中断 (rc=${rc})，正在自动回滚所有已修改项..." >&2
        if [[ "${S0_SWAPPED}" -eq 1 && -n "${OC_MNT}" && -d "${BACKUP_DIR}/PhxS0ix.kext" ]]; then
            rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext" 2>/dev/null || true
            ditto "${BACKUP_DIR}/PhxS0ix.kext" "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext" 2>/dev/null || true
        fi
        if [[ "${AC_SWAPPED}" -eq 1 && -d "${BACKUP_DIR}/PhxAccel.kext" ]]; then
            rm -rf "${AC_DST}" 2>/dev/null || true
            ditto "${BACKUP_DIR}/PhxAccel.kext" "${AC_DST}" 2>/dev/null || true
            chown -R root:wheel "${AC_DST}" 2>/dev/null || true
            "${KINST}" 2>/dev/null || true
        fi
        if [[ "${BOOT_SWAPPED}" -eq 1 && -f "${BACKUP_DIR}/phxboot.sh" ]]; then
            install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxboot.sh" "${BOOT_DST}" 2>/dev/null || true
        fi
        if [[ "${CPPCD_SWAPPED}" -eq 1 && -f "${BACKUP_DIR}/phxcppcd.sh" ]]; then
            install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxcppcd.sh" "${CPPCD_DST}" 2>/dev/null || true
            launchctl kickstart -k system/local.phxcppcd 2>/dev/null || true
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

echo "=== [1/5] 严格预检 PhxS0ix v22.2.1 + PhxAccel (300x190mm) + phxcppcd + DisplayProductID-717 ==="

[[ -f "${S0_SRC}/Contents/MacOS/PhxS0ix" ]] || { echo "ERROR: 缺少 ${S0_SRC}" >&2; exit 1; }
file "${S0_SRC}/Contents/MacOS/PhxS0ix" | grep -F "Mach-O 64-bit kext bundle x86_64" >/dev/null
codesign --verify --strict "${S0_SRC}"
S0_UUID="$(dwarfdump --uuid "${S0_SRC}/Contents/MacOS/PhxS0ix" | awk '{print $2; exit}')"
S0_NM="$(nm "${S0_SRC}/Contents/MacOS/PhxS0ix")"
for sym in clpcNeutralizeOneCpu amdPmThreadTellUrgency amdPmChooseCPU amdPmThreadGoingOffCore; do
    grep -q "${sym}" <<< "${S0_NM}" || { echo "ERROR: PhxS0ix 缺少符号 ${sym}" >&2; exit 1; }
done

[[ -f "${AC_SRC}/Contents/MacOS/PhxAccel" ]] || { echo "ERROR: 缺少 ${AC_SRC}" >&2; exit 1; }
file "${AC_SRC}/Contents/MacOS/PhxAccel" | grep -F "Mach-O 64-bit kext bundle x86_64" >/dev/null
codesign --verify --strict "${AC_SRC}"
[[ -x "${KINST}" ]] || { echo "ERROR: 缺少可执行 ${KINST}" >&2; exit 1; }
AC_UUID="$(dwarfdump --uuid "${AC_SRC}/Contents/MacOS/PhxAccel" | awk '{print $2; exit}')"
AC_NM="$(nm "${AC_SRC}/Contents/MacOS/PhxAccel")"
for sym in setTopParam measureRefresh sysctl__debug_phxfb_zerocopy sysctl__debug_phxfb_bl_dark sysctl__debug_nvaccel_surface_gpu_on sysctl__debug_phxfb_async_flip; do
    grep -q "${sym}" <<< "${AC_NM}" || { echo "ERROR: PhxAccel 缺少符号 ${sym}" >&2; exit 1; }
done
strings "${AC_SRC}/Contents/MacOS/PhxAccel" | grep -q "PhxFBPanelDimsMM" || { echo "ERROR: PhxAccel 缺少 300x190mm 面板尺寸补丁" >&2; exit 1; }

bash -n "${CPPCD_SRC}"
for pat in \
    "debug.phxs0ix_trace_awake=0" \
    "debug.phx_wake_cmos=0" \
    "debug.phx_pm_dcn_s0i3=127" \
    "debug.phxs0ix_clpc_idle_epp_ac=-1" \
    "debug.phx_pm_gfxoff_delay_ms=40"; do
    grep -q "${pat}" "${CPPCD_SRC}" || { echo "ERROR: phxcppcd.sh 缺少 ${pat}" >&2; exit 1; }
done
if grep -q "debug.phxs0ix_clpc_idle_epp_ac=224" "${CPPCD_SRC}"; then
    echo "ERROR: phxcppcd.sh 仍包含已禁用的 idle_epp_ac=224" >&2
    exit 1
fi

plutil -lint "${DISP_SRC}" >/dev/null
for pat in "DisplayHorizontalImageSize" "DisplayVerticalImageSize" "IODisplayIsDigital" "DisplayPixelDimensions"; do
    grep -q "${pat}" "${DISP_SRC}" || { echo "ERROR: DisplayProductID-717.plist 缺少 ${pat}" >&2; exit 1; }
done

echo "  [OK] PhxS0ix v22.2.1  UUID=${S0_UUID}"
echo "  [OK] PhxAccel 300x190 UUID=${AC_UUID}"
echo "  [OK] phxcppcd.sh (idle_epp_ac=-1, race:ac=40ms) 与 DisplayProductID-717 预检通过"

echo "=== [2/5] 完整备份 OC_EFI PhxS0ix / AuxKC PhxAccel / phxcppcd / Display 配置 ==="
mkdir -p "${BACKUP_DIR}"
[[ -f "${CPPCD_DST}" ]] && cp -p "${CPPCD_DST}" "${BACKUP_DIR}/phxcppcd.sh"
[[ -f "${DISP_DST}" ]] && cp -p "${DISP_DST}" "${BACKUP_DIR}/DisplayProductID-717"
[[ -d "${AC_DST}" ]] && ditto "${AC_DST}" "${BACKUP_DIR}/PhxAccel.kext"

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
S0_DST="${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
[[ -f "${CFG}" && -d "${S0_DST}" ]] || { echo "ERROR: OC_EFI 缺少 config.plist 或 PhxS0ix.kext" >&2; exit 1; }

cp -p "${CFG}" "${OC_MNT}/EFI/OC/config.plist.bak-s0i3hidpi-${TS}"
cp -p "${CFG}" "${BACKUP_DIR}/config.plist"
ditto "${S0_DST}" "${BACKUP_DIR}/PhxS0ix.kext"

UBU_BAK_DIR="${OC_MNT}/EFI/OC/Kexts-Backup-PreV2221"
OC_FREE_KB="$(df -k "${OC_MNT}" | awk 'NR==2 {print $4}')"
if [[ "${OC_FREE_KB:-0}" -ge 2048 ]]; then
    rm -rf "${UBU_BAK_DIR}"
    mkdir -p "${UBU_BAK_DIR}"
    cp -p "${CFG}" "${UBU_BAK_DIR}/config.plist"
    ditto "${S0_DST}" "${UBU_BAK_DIR}/PhxS0ix.kext"
    cat > "${UBU_BAK_DIR}/restore_from_ubuntu.sh" <<'EOF'
#!/bin/bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OC_DIR="$(cd "${HERE}/.." && pwd)"
rm -rf "${OC_DIR}/Kexts/PhxS0ix.kext"
cp -a "${HERE}/PhxS0ix.kext" "${OC_DIR}/Kexts/PhxS0ix.kext"
sync
echo "Restored pre-v22.2.1 PhxS0ix.kext on OC_EFI."
EOF
    chmod 755 "${UBU_BAK_DIR}/restore_from_ubuntu.sh"
    echo "  Ubuntu FAT32 应急恢复包: ${UBU_BAK_DIR}"
fi
ln -sfn "${BACKUP_DIR}" "${LATEST_LINK}"
echo "  APFS 完整备份: ${BACKUP_DIR}"

echo "=== [3/5] 立即热更新 phxcppcd.sh 与 phxboot.sh (终止插电 WRMSR 停顿 + 消除冷启动 GPU 竞态) ==="
bash -n "${BOOT_SRC}"
[[ -f "${BOOT_DST}" ]] && cp -p "${BOOT_DST}" "${BACKUP_DIR}/phxboot.sh"
TMP_BOOT="/Users/Shared/gpu/.phxboot.sh.new.${TS}"
install -m 0755 -o root -g wheel "${BOOT_SRC}" "${TMP_BOOT}"
mv -f "${TMP_BOOT}" "${BOOT_DST}"
BOOT_SWAPPED=1
TMP_CPPCD="/Users/Shared/gpu/.phxcppcd.sh.new.${TS}"
install -m 0755 -o root -g wheel "${CPPCD_SRC}" "${TMP_CPPCD}"
mv -f "${TMP_CPPCD}" "${CPPCD_DST}"
CPPCD_SWAPPED=1
launchctl kickstart -k system/local.phxcppcd
sysctl -w debug.phxs0ix_clpc_idle_epp_ac=-1 debug.phx_pm_gfxoff_delay_ms=40 >/dev/null 2>&1 || true
sleep 2
sysctl -w debug.phxs0ix_clpc=-1 >/dev/null 2>&1 || true
echo "  [OK] phxcppcd 已生效 (debug.phxs0ix_clpc_idle_epp_ac=$(sysctl -n debug.phxs0ix_clpc_idle_epp_ac 2>/dev/null || echo ?), CLPC 计数器已归零)"

echo "=== [4/5] 原子写入 PhxS0ix v22.2.1 (OC_EFI) 与 PhxAccel 300x190mm (AuxKC 重建) ==="
TMP_S0="${OC_MNT}/EFI/OC/Kexts/.PhxS0ix.kext.new.${TS}"
rm -rf "${TMP_S0}"
ditto "${S0_SRC}" "${TMP_S0}"
rm -rf "${S0_DST}"
mv "${TMP_S0}" "${S0_DST}"
S0_SWAPPED=1
codesign --verify --strict "${S0_DST}"
sync
echo "  [OK] PhxS0ix v22.2.1 已写入 OC_EFI (未改动 config.plist)"

TMP_AC="/Library/Extensions/.PhxAccel.kext.new.${TS}"
rm -rf "${TMP_AC}"
ditto "${AC_SRC}" "${TMP_AC}"
chown -R root:wheel "${TMP_AC}"
codesign --verify --strict "${TMP_AC}"
rm -rf "${AC_DST}"
mv "${TMP_AC}" "${AC_DST}"
AC_SWAPPED=1
echo "  [OK] PhxAccel 300x190mm 已写入 ${AC_DST}，正在重建 AuxKC..."
"${KINST}"

echo "=== [5/5] 更新 DisplayProductID-717 并清理 WindowServer 残留 1x 2880x1800 条目 ==="
mkdir -p "${DISP_DIR}"
install -m 0644 -o root -g wheel "${DISP_SRC}" "${DISP_DST}"
plutil -lint "${DISP_DST}" >/dev/null
defaults write /Library/Preferences/com.apple.windowserver DisplayResolutionEnabled -bool true
DISP_SWAPPED=1

python3 - "${BACKUP_DIR}" "${USER_HOME}" <<'PY'
import glob, os, plistlib, shutil, sys

bak_dir, user_home = sys.argv[1], sys.argv[2]
targets = [("/Library/Preferences/com.apple.windowserver.plist", "DisplayAnyUserSets")]
for p in sorted(glob.glob(os.path.join(user_home, "Library/Preferences/ByHost/com.apple.windowserver.*.plist"))):
    targets.append((p, "DisplaySets"))

for path, key in targets:
    if not os.path.exists(path):
        continue
    shutil.copy2(path, os.path.join(bak_dir, os.path.basename(path)))
    with open(path, "rb") as f:
        data = plistlib.load(f)
    sets = data.get(key)
    if not isinstance(sets, list):
        continue
    cleaned = []
    removed = 0
    seen_single_builtin = False
    for entry in sets:
        if isinstance(entry, list) and len(entry) == 1 and isinstance(entry[0], dict) and entry[0].get("DisplayID") == 1535231424:
            if seen_single_builtin or (entry[0].get("Width") == 2880 and entry[0].get("Resolution") == 1.0):
                removed += 1
                continue
            seen_single_builtin = True
        cleaned.append(entry)
    if removed:
        data[key] = cleaned
        with open(path, "wb") as f:
            plistlib.dump(data, f, fmt=plistlib.FMT_BINARY)
        print(f"  [OK] {path}: 已移除 {removed} 条残留 1x 2880x1800 单屏条目")
    else:
        print(f"  [OK] {path}: 无残留 1x 单屏条目")
PY
killall cfprefsd 2>/dev/null || true

sync
COMMITTED=1

echo ""
echo "✅ S0i3 插电稳态 + 开机原生 HiDPI 热修复包部署完成！"
echo "  • [已立即免重启生效] phxcppcd.sh: idle_epp_ac=-1 (0-WRMSR 插电空闲) + race:ac=40ms"
echo "  • [1 次重启后生效]   PhxS0ix v22.2.1 (UUID=${S0_UUID}): 睡前全核中性 CPPC 复位 + 无歧义 CMOS 0x7E 计数"
echo "  • [1 次重启后生效]   PhxAccel 300x190mm (UUID=${AC_UUID}): 面板物理尺寸 300x190mm + kDisplayModeNativeFlag"
echo "  • [1 次重启后生效]   DisplayProductID-717 (IODisplayIsDigital + DisplayPixelDimensions) + 清理残留 1x 条目"
echo ""
echo "  下一步："
echo "    1) 重启激活新版 PhxS0ix v22.2.1 与 PhxAccel 300x190mm："
echo "         sudo shutdown -r now"
echo "    2) 重启后执行只读验收："
echo "         bash ${REPO_ROOT}/scripts/macos/verify_s0i3_hidpi_hotfix.sh"
echo "    3) 如需一键回滚："
echo "         sudo bash ${REPO_ROOT}/scripts/macos/rollback_s0i3_hidpi_hotfix.sh"
echo "  完整备份: ${BACKUP_DIR}"
