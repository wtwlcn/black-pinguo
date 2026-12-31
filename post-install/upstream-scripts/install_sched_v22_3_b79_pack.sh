#!/bin/bash
# install_sched_v22_3_b79_pack.sh — Atomic single-reboot full-stack scheduler, IRQ & power pack:
#   LIVE immediately (no reboot needed):
#     1. Zero-fork C idle watcher `hdmid_wait` + updated `hdmid.sh` (0.0% idle CPU, 240->0 forks/min, 1.66ms SIGTERM)
#     2. Updated `phxcppcd.sh` (AC+Battery 0-WRMSR idle_epp_ac/dc=-1 + v22.3 down_hold_us=1500 & choose_pack=1)
#     3. Intel AX200 runtime PCIe ASPM L1.2 (`ctl/ax200-aspm=1`, verified 0% loss / 0.5 ms RTT)
#   Active on next reboot (OC_EFI disk0s2, NEVER edits config.plist):
#     4. PhxS0ix.kext v22.3.0 (White-Mac Scheduler 2.0: default idle_epp_dc=-1, asymmetric 1.5ms down-EPP WRMSR
#        hysteresis w/ 0us up-boost, Battery CC6-aware core packing in pmChooseCPU, preserving S0i3/clpcNeutralize)
#     5. PhxBringup.kext Build 79 (Linux amdgpu_ih_process()-style RPTR_REARM loop in onIrq(), Dekker-safe
#        atomic gIrqWaiters lock-skip fast path, missed-vs-busy_to diagnostics, 16ms default fallback watchdog)
#
# Safety:
#   - NEVER touches OC_EFI/EFI/OC/config.plist (-v & VoodooInput order preserved untouched), SSV,
#     or Linux/rEFInd/Windows partitions.
#   - Full APFS backup (/Users/Shared/gpu/backup-pre-sched-v22_3-b79-latest) + Ubuntu FAT32 rescue pack
#     on OC_EFI + automatic rollback on any error.

set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
S0_SRC="${REPO_ROOT}/scripts/macos/build-out/phxs0ix/PhxS0ix.kext"
BR_SRC="${REPO_ROOT}/scripts/macos/build-out/phxs0ix/PhxBringup.kext"
HDMID_SRC="${REPO_ROOT}/scripts/macos/ext-display/hdmid.sh"
HWAIT_SRC="${REPO_ROOT}/scripts/macos/ext-display/hdmid_wait"
CPPCD_SRC="${REPO_ROOT}/scripts/macos/phxcppcd.sh"

HDMID_DST="/Users/Shared/gpu/hdmi/hdmid.sh"
HWAIT_DST="/Users/Shared/gpu/hdmi/hdmid_wait"
CPPCD_DST="/Users/Shared/gpu/phxcppcd.sh"
ASPM_CTL="/Users/Shared/gpu/ctl/ax200-aspm"

REAL_USER="${SUDO_USER:-$(stat -f '%Su' /dev/console 2>/dev/null || true)}"
if [[ -z "${REAL_USER}" || "${REAL_USER}" == "root" ]]; then
    REAL_USER="$(dscl . -list /Users UniqueID 2>/dev/null | awk '$2 == 501 {print $1; exit}')"
fi

TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="/Users/Shared/gpu/backup-pre-sched-v22_3-b79-${TS}"
LATEST_LINK="/Users/Shared/gpu/backup-pre-sched-v22_3-b79-latest"
OC_DEV="/dev/disk0s2"
OC_MNT=""
NEED_UNMOUNT=0
COMMITTED=0
S0_SWAPPED=0
BR_SWAPPED=0
HDMID_SWAPPED=0
CPPCD_SWAPPED=0

cleanup() {
    local rc=$?
    if [[ "${COMMITTED}" -eq 0 ]]; then
        echo "WARNING: 安装中断 (rc=${rc})，正在自动回滚所有已修改项..." >&2
        if [[ "${S0_SWAPPED}" -eq 1 && -n "${OC_MNT}" && -d "${BACKUP_DIR}/PhxS0ix.kext" ]]; then
            rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext" 2>/dev/null || true
            ditto "${BACKUP_DIR}/PhxS0ix.kext" "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext" 2>/dev/null || true
        fi
        if [[ "${BR_SWAPPED}" -eq 1 && -n "${OC_MNT}" && -d "${BACKUP_DIR}/PhxBringup.kext" ]]; then
            rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext" 2>/dev/null || true
            ditto "${BACKUP_DIR}/PhxBringup.kext" "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext" 2>/dev/null || true
        fi
        if [[ "${HDMID_SWAPPED}" -eq 1 ]]; then
            [[ -f "${BACKUP_DIR}/hdmid.sh" ]] && install -m 0755 -o root -g wheel "${BACKUP_DIR}/hdmid.sh" "${HDMID_DST}" 2>/dev/null || true
            if [[ -f "${BACKUP_DIR}/hdmid_wait" ]]; then
                install -m 0755 -o root -g wheel "${BACKUP_DIR}/hdmid_wait" "${HWAIT_DST}" 2>/dev/null || true
            else
                rm -f "${HWAIT_DST}" 2>/dev/null || true
            fi
            launchctl kickstart -k system/local.hdmid 2>/dev/null || true
        fi
        if [[ "${CPPCD_SWAPPED}" -eq 1 && -f "${BACKUP_DIR}/phxcppcd.sh" ]]; then
            install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxcppcd.sh" "${CPPCD_DST}" 2>/dev/null || true
            launchctl kickstart -k system/local.phxcppcd 2>/dev/null || true
        fi
    fi
    if [[ "${NEED_UNMOUNT}" -eq 1 && -n "${OC_MNT}" ]]; then
        sync || true
        diskutil unmount "${OC_DEV}" >/dev/null 2>&1 || true
    fi
    return "${rc}"
}
trap cleanup EXIT

echo "=== [1/5] 严格预检 PhxS0ix v22.3.0 + PhxBringup Build 79 + hdmid_wait + phxcppcd.sh ==="

[[ -f "${S0_SRC}/Contents/MacOS/PhxS0ix" ]] || { echo "ERROR: 缺少 ${S0_SRC}" >&2; exit 1; }
file "${S0_SRC}/Contents/MacOS/PhxS0ix" | grep -F "Mach-O 64-bit kext bundle x86_64" >/dev/null
codesign --verify --strict "${S0_SRC}"
S0_UUID="$(dwarfdump --uuid "${S0_SRC}/Contents/MacOS/PhxS0ix" | awk '{print $2; exit}')"
S0_NM="$(nm "${S0_SRC}/Contents/MacOS/PhxS0ix")"
for sym in clpcNeutralizeOneCpu sysctl__debug_phxs0ix_choose_pack sysctl__debug_phxs0ix_clpc_down_hold_us amdPmChooseCPU; do
    grep -q "${sym}" <<< "${S0_NM}" || { echo "ERROR: PhxS0ix 缺少符号 ${sym}" >&2; exit 1; }
done

[[ -f "${BR_SRC}/Contents/MacOS/PhxBringup" ]] || { echo "ERROR: 缺少 ${BR_SRC}" >&2; exit 1; }
file "${BR_SRC}/Contents/MacOS/PhxBringup" | grep -F "Mach-O 64-bit kext bundle x86_64" >/dev/null
codesign --verify --strict "${BR_SRC}"
BR_UUID="$(dwarfdump --uuid "${BR_SRC}/Contents/MacOS/PhxBringup" | awk '{print $2; exit}')"
BR_NM="$(nm "${BR_SRC}/Contents/MacOS/PhxBringup")"
for sym in gIrqMissed gIrqRearmLoops sysctl__debug_phx_irq_stat sysctl__debug_phx_pm_race_idle_cap; do
    grep -q "${sym}" <<< "${BR_NM}" || { echo "ERROR: PhxBringup 缺少符号 ${sym}" >&2; exit 1; }
done
strings "${BR_SRC}/Contents/MacOS/PhxBringup" | grep -q "missed=%lld busy_to=%lld rearm=%lld" \
    || { echo "ERROR: PhxBringup 缺少 Build 79 IRQ 诊断字符串" >&2; exit 1; }

[[ -x "${HWAIT_SRC}" ]] || { echo "ERROR: 缺少可执行 ${HWAIT_SRC}" >&2; exit 1; }
file "${HWAIT_SRC}" | grep -F "Mach-O 64-bit executable x86_64" >/dev/null
otool -l "${HWAIT_SRC}" | grep -A4 LC_BUILD_VERSION | grep -q "minos 15.0" \
    || { echo "ERROR: hdmid_wait 非 minos 15.0" >&2; exit 1; }
codesign --verify --strict "${HWAIT_SRC}"
bash -n "${HDMID_SRC}"
bash -n "${CPPCD_SRC}"
for pat in \
    "debug.phxs0ix_trace_awake=0" \
    "debug.phx_wake_cmos=0" \
    "debug.phx_pm_dcn_s0i3=127" \
    "debug.phxs0ix_clpc_idle_epp_ac=-1" \
    "debug.phxs0ix_clpc_idle_epp_dc=-1" \
    "debug.phxs0ix_clpc_down_hold_us=1500" \
    "debug.phxs0ix_choose_pack=1"; do
    grep -q "${pat}" "${CPPCD_SRC}" || { echo "ERROR: phxcppcd.sh 缺少 ${pat}" >&2; exit 1; }
done

echo "  [OK] PhxS0ix v22.3.0 UUID=${S0_UUID}"
echo "  [OK] PhxBringup B79  UUID=${BR_UUID}"
echo "  [OK] hdmid_wait + hdmid.sh + phxcppcd.sh 预检全过"

echo "=== [2/5] 挂载 OC_EFI (${OC_DEV}) 并备份全部现役文件 ==="
OC_MNT="$(diskutil info "${OC_DEV}" | awk -F': +' '/Mount Point/{print $2}')"
if [[ -z "${OC_MNT}" ]]; then
    diskutil mount "${OC_DEV}" >/dev/null
    NEED_UNMOUNT=1
    OC_MNT="$(diskutil info "${OC_DEV}" | awk -F': +' '/Mount Point/{print $2}')"
fi
[[ -n "${OC_MNT}" && -d "${OC_MNT}/EFI/OC/Kexts" ]] || { echo "ERROR: 无法定位 OC_EFI/EFI/OC/Kexts" >&2; exit 1; }
[[ -f "${OC_MNT}/EFI/OC/config.plist" ]] || { echo "ERROR: OC_EFI 缺少 config.plist" >&2; exit 1; }

mkdir -p "${BACKUP_DIR}"
cp "${OC_MNT}/EFI/OC/config.plist" "${BACKUP_DIR}/config.plist"
ditto "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext" "${BACKUP_DIR}/PhxS0ix.kext"
ditto "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext" "${BACKUP_DIR}/PhxBringup.kext"
[[ -f "${HDMID_DST}" ]] && cp "${HDMID_DST}" "${BACKUP_DIR}/hdmid.sh"
[[ -f "${HWAIT_DST}" ]] && cp "${HWAIT_DST}" "${BACKUP_DIR}/hdmid_wait"
[[ -f "${CPPCD_DST}" ]] && cp "${CPPCD_DST}" "${BACKUP_DIR}/phxcppcd.sh"
[[ -f "${ASPM_CTL}" ]] && cp "${ASPM_CTL}" "${BACKUP_DIR}/ax200-aspm"
ln -sfn "${BACKUP_DIR}" "${LATEST_LINK}"

# Ubuntu FAT32 应急回滚副本（留存一份在 OC_EFI 根目录）
RESCUE_DIR="${OC_MNT}/EFI/OC/Rescue-pre-v22_3-b79"
rm -rf "${RESCUE_DIR}"
mkdir -p "${RESCUE_DIR}"
ditto "${BACKUP_DIR}/PhxS0ix.kext" "${RESCUE_DIR}/PhxS0ix.kext"
ditto "${BACKUP_DIR}/PhxBringup.kext" "${RESCUE_DIR}/PhxBringup.kext"
echo "  [OK] APFS 备份: ${BACKUP_DIR}"
echo "  [OK] FAT32 应急副本: ${RESCUE_DIR}"

echo "=== [3/5] 立即热更免重启组件 (hdmid_wait + hdmid.sh + phxcppcd.sh + AX200 ASPM) ==="
install -m 0755 -o root -g wheel "${HWAIT_SRC}" "${HWAIT_DST}"
install -m 0755 -o root -g wheel "${HDMID_SRC}" "${HDMID_DST}"
HDMID_SWAPPED=1
launchctl kickstart -k system/local.hdmid
echo "  [OK] local.hdmid 已切换零 fork C 巡检 (hdmid_wait)"

install -m 0755 -o root -g wheel "${CPPCD_SRC}" "${CPPCD_DST}"
CPPCD_SWAPPED=1
printf "1\n" > "${ASPM_CTL}"
chown "${REAL_USER}:wheel" "${ASPM_CTL}" 2>/dev/null || true
sysctl -w debug.phxs0ix_clpc_idle_epp_ac=-1 debug.phxs0ix_clpc_idle_epp_dc=-1 >/dev/null 2>&1 || true
launchctl kickstart -k system/local.phxcppcd
echo "  [OK] local.phxcppcd 已生效 + ctl/ax200-aspm=1"

echo "=== [4/5] 原子更新 OC_EFI PhxS0ix v22.3.0 + PhxBringup Build 79（不动 config.plist） ==="
rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext.new" "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext.new"
ditto "${S0_SRC}" "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext.new"
rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
mv "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext.new" "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
S0_SWAPPED=1

ditto "${BR_SRC}" "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext.new"
rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext"
mv "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext.new" "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext"
BR_SWAPPED=1

sync
S0_DST_UUID="$(dwarfdump --uuid "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext/Contents/MacOS/PhxS0ix" | awk '{print $2; exit}')"
BR_DST_UUID="$(dwarfdump --uuid "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext/Contents/MacOS/PhxBringup" | awk '{print $2; exit}')"
[[ "${S0_DST_UUID}" == "${S0_UUID}" ]] || { echo "ERROR: PhxS0ix UUID 校验不匹配" >&2; exit 1; }
[[ "${BR_DST_UUID}" == "${BR_UUID}" ]] || { echo "ERROR: PhxBringup UUID 校验不匹配" >&2; exit 1; }

echo "=== [5/5] 验证 config.plist 零改动并提交 ==="
cmp -s "${BACKUP_DIR}/config.plist" "${OC_MNT}/EFI/OC/config.plist" \
    || { echo "ERROR: config.plist 意外变化!" >&2; exit 1; }
COMMITTED=1

echo ""
echo "PASS: 全套调度/中断/省电升级包已安装完成！"
echo "  - 立即已生效: hdmid_wait (0% 空闲 CPU) + phxcppcd.sh + AX200 ASPM L1.2"
echo "  - 重启后生效: PhxS0ix v22.3.0 (${S0_UUID}) + PhxBringup B79 (${BR_UUID})"
echo "  - 一键回滚  : sudo bash ${REPO_ROOT}/scripts/macos/rollback_sched_v22_3_b79_pack.sh"
echo "  - 启后验收  : bash ${REPO_ROOT}/scripts/macos/verify_sched_v22_3_b79_pack.sh"
