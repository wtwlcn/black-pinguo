#!/bin/bash
# install_v64_b80_v22_4_pack.sh — Unified atomic installer for All-Track Full-Stack Upgrade:
#   LIVE immediately (no reboot needed):
#     1. PhxNativeMetal v64 (M16: Metal 3.2 MTLResidencySet + Metal 3 MTLIOCommandQueue/Buffer/FileHandle
#        + Queue/CB residency retention, preserving v63 memory trim & M0-M15B) via atomic swap
#     2. Updated phxcppcd.sh (Battery down_hold_us=3500 / AC 1500, choose_bg_smt=1, Build 80 tlb_defer=1
#        + Battery 10ms / AC 30ms GFXOFF delay, preserving 0-WRMSR idle_epp_ac/dc=-1 & dcn_s0i3=127)
#     3. WujieBar.app (ProMotion 交互 120 Hz / 静置 60 Hz 智能切换 + Build 80 标签 + 0% 空闲 CPU)
#   Active on next reboot (OC_EFI disk0s2 + /Library/Extensions AuxKC; NEVER edits config.plist):
#     4. PhxBringup.kext Build 80 (Deferred per-VMID GFXHUB ENG17 TLB invalidation debug.phx_tlb_defer=1,
#        eliminating ~195/s map/unmap TLB flushes & DisallowGfxOff wakes + 10ms Battery GFXOFF delay)
#     5. PhxS0ix.kext v22.4.0 (Battery EAS-style BG/UTIL SMT core packing debug.phxs0ix_choose_bg_smt=1
#        onto already-awake non-RT/FG cores when all clean cores are in deep CC6)
#     6. PhxAccel.kext (Opt-in DCN 3.1.4 eDP hardware DRR debug.phxfb_drr=0 default + debug.phxfb_drr_stat
#        + -phxnodrr kill-switch, preserving 300x190mm NativeFlag & fast-boot measureRefresh)
#
# Usage:
#   sudo bash scripts/macos/install_v64_b80_v22_4_pack.sh            # Full pack (userspace LIVE; 1 reboot for kexts)
#   sudo bash scripts/macos/install_v64_b80_v22_4_pack.sh --no-kext  # Userspace only (zero reboot)
#   bash scripts/macos/install_v64_b80_v22_4_pack.sh --preflight     # Read-only Step 1 verification (no root needed)
#
# Safety:
#   - NEVER edits OC_EFI/EFI/OC/config.plist (-v & VoodooInput order preserved untouched), macOS SSV,
#     or Linux/rEFInd/Windows partitions.
#   - Full APFS backup (/Users/Shared/gpu/backup-pre-v64-b80-v22_4-latest) + Ubuntu FAT32 rescue pack
#     on OC_EFI + automatic rollback on any error.

set -euo pipefail

INSTALL_KEXT=1
PREFLIGHT_ONLY=0
case "${1:-}" in
    --no-kext)   INSTALL_KEXT=0 ;;
    --preflight) PREFLIGHT_ONLY=1 ;;
    "")          INSTALL_KEXT=1 ;;
    *)
        echo "用法: sudo bash $0 [--no-kext|--preflight]" >&2
        exit 1
        ;;
esac

if [[ "${PREFLIGHT_ONLY}" -eq 0 && ${EUID} -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
NVMTL_SRC="${REPO_ROOT}/scripts/macos/build-out/native-metal/NVMTLDriver.bundle"
NVMTL_BUILD="${REPO_ROOT}/native-metal/build/NVMTLDriver.bundle"
S0_SRC="${REPO_ROOT}/scripts/macos/build-out/phxs0ix/PhxS0ix.kext"
BR_SRC="${REPO_ROOT}/scripts/macos/build-out/phxs0ix/PhxBringup.kext"
AC_SRC="${REPO_ROOT}/scripts/macos/build-out/ext-display/PhxAccel.kext"
S0D_SRC="${REPO_ROOT}/scripts/macos/ext-display/phxs0ixd"
APP_SRC="${REPO_ROOT}/apps/WujieBar/WujieBar.app"
CPPCD_SRC="${REPO_ROOT}/scripts/macos/phxcppcd.sh"
SWITCH_SH="${REPO_ROOT}/scripts/macos/switch_metal_driver.sh"
PHXVA_SRC="${REPO_ROOT}/scripts/macos/build-out/phxva"
RECVCN_SRC="${REPO_ROOT}/scripts/macos/recover_vcn.sh"

PHXGPU_DIR="/System/Library/CoreServices/CoreTypes.bundle/Contents/Library/PhxGPU"
VPLUG_DIR="${PHXGPU_DIR}/VideoPlugIns"
AC_DST="/Library/Extensions/PhxAccel.kext"
KINST="/Users/Shared/gpu/kinst.sh"
CPPCD_DST="/Users/Shared/gpu/phxcppcd.sh"
S0D_DST="/Users/Shared/gpu/hdmi/phxs0ixd"
RECVCN_DST="/Users/Shared/gpu/vcnup/recover_vcn.sh"
APP_DST="/Applications/WujieBar.app"

REAL_USER="${SUDO_USER:-$(stat -f '%Su' /dev/console 2>/dev/null || true)}"
if [[ -z "${REAL_USER}" || "${REAL_USER}" == "root" ]]; then
    REAL_USER="$(dscl . -list /Users UniqueID 2>/dev/null | awk '$2 == 501 {print $1}')"
fi

TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="/Users/Shared/gpu/backup-pre-v64-b80-v22_4-${TS}"
LATEST_LINK="/Users/Shared/gpu/backup-pre-v64-b80-v22_4-latest"
OC_DEV="/dev/disk0s2"
OC_MNT=""
NEED_UNMOUNT=0
COMMITTED=0
S0_SWAPPED=0
BR_SWAPPED=0
AC_SWAPPED=0
NV_SWAPPED=0
CPPCD_SWAPPED=0
S0D_SWAPPED=0
VCN_SWAPPED=0
APP_SWAPPED=0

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
        if [[ "${AC_SWAPPED}" -eq 1 && -d "${BACKUP_DIR}/PhxAccel.kext" ]]; then
            rm -rf "${AC_DST}" 2>/dev/null || true
            ditto "${BACKUP_DIR}/PhxAccel.kext" "${AC_DST}" 2>/dev/null || true
            chown -R root:wheel "${AC_DST}" 2>/dev/null || true
            [[ -x "${KINST}" ]] && "${KINST}" 2>/dev/null || true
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
        if [[ "${S0D_SWAPPED}" -eq 1 && -f "${BACKUP_DIR}/phxs0ixd" ]]; then
            install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxs0ixd" "${S0D_DST}" 2>/dev/null || true
            launchctl kickstart -k system/local.phxs0ixd 2>/dev/null || true
        fi
        if [[ "${VCN_SWAPPED}" -eq 1 ]]; then
            for vb in PhxVADriver.bundle AMDRadeonVADriver2.bundle; do
                if [[ -d "${BACKUP_DIR}/${vb}" ]]; then
                    rm -rf "${PHXGPU_DIR}/${vb}" 2>/dev/null || true
                    ditto --noqtn "${BACKUP_DIR}/${vb}" "${PHXGPU_DIR}/${vb}" 2>/dev/null || true
                    chown -R root:wheel "${PHXGPU_DIR}/${vb}" 2>/dev/null || true
                    codesign --force --sign - "${PHXGPU_DIR}/${vb}" >/dev/null 2>&1 || true
                fi
            done
            for vb in PhxAV1VideoDecoder.bundle PhxAV1VideoEncoder.bundle; do
                if [[ -d "${BACKUP_DIR}/${vb}" ]]; then
                    rm -rf "${VPLUG_DIR}/${vb}" 2>/dev/null || true
                    ditto --noqtn "${BACKUP_DIR}/${vb}" "${VPLUG_DIR}/${vb}" 2>/dev/null || true
                    chown -R root:wheel "${VPLUG_DIR}/${vb}" 2>/dev/null || true
                    codesign --force --sign - "${VPLUG_DIR}/${vb}" >/dev/null 2>&1 || true
                fi
            done
            if [[ -f "${BACKUP_DIR}/recover_vcn.sh" ]]; then
                install -m 0755 -o root -g wheel "${BACKUP_DIR}/recover_vcn.sh" "${RECVCN_DST}" 2>/dev/null || true
            fi
        fi
        if [[ "${APP_SWAPPED}" -eq 1 && -d "${BACKUP_DIR}/WujieBar.app" ]]; then
            rm -rf "${APP_DST}" 2>/dev/null || true
            ditto "${BACKUP_DIR}/WujieBar.app" "${APP_DST}" 2>/dev/null || true
        fi
    fi
    if [[ "${NEED_UNMOUNT}" -eq 1 && -n "${OC_MNT}" ]]; then
        sync || true
        diskutil unmount "${OC_DEV}" >/dev/null 2>&1 || true
    fi
    return "${rc}"
}
trap cleanup EXIT

echo "=== [1/6] 严格预检 Metal v79 + Battery GPU 1500MHz Knee + VCN Zero-Copy v2.1 (16-Slot) + PhxBringup B85 + PhxS0ix v22.7.0 + PhxAccel Gamma v2/DRR v2.1 + WujieBar ==="

# 1a. Metal v79 bundle
NV_BIN="${NVMTL_SRC}/Contents/MacOS/NVMTLDriver"
[[ -f "${NV_BIN}" ]] || { echo "ERROR: 缺少 ${NVMTL_SRC}" >&2; exit 1; }
otool -l "${NV_BIN}" | grep -A4 LC_BUILD_VERSION | grep -F "minos 15.0" >/dev/null \
    || { echo "ERROR: NVMTLDriver.bundle minos 不是 15.0" >&2; exit 1; }
if otool -L "${NV_BIN}" | grep -E "libvulkan|libLLVM|libnvmtl_translate|radv|mesa" >/dev/null; then
    echo "ERROR: NVMTLDriver.bundle 链接了禁止的 Vulkan/LLVM 库" >&2
    exit 1
fi
codesign --verify --strict "${NVMTL_SRC}"
NV_UUID="$(dwarfdump --uuid "${NV_BIN}" | awk 'NR==1{print $2}')"
if [[ -f "${NVMTL_BUILD}/Contents/MacOS/NVMTLDriver" ]]; then
    NV_BUILD_UUID="$(dwarfdump --uuid "${NVMTL_BUILD}/Contents/MacOS/NVMTLDriver" | awk 'NR==1{print $2}')"
    [[ "${NV_BUILD_UUID}" == "${NV_UUID}" ]] || { echo "ERROR: build/ 与 build-out/ NVMTLDriver UUID 不一致" >&2; exit 1; }
fi
NV_STRS="$(strings "${NV_BIN}")"
for mstr in "PhxMTLIOCommandQueue" "newSharedEventHandle" "shouldMaximizeConcurrentCompilation" "PhxMTLLogState" "newLogStateWithDescriptor" "phxRegisterPendingDccClear" "setStageInRegion:" "setStageInRegionWithIndirectBuffer:indirectBufferOffset:" "setVertexAmplificationCount:viewMappings:" "PHX_NO_COMPUTE_CLEAR" "v72 sandbox_bundle_cache" "v73 compute_stage_in" "v74 compute_fill_u32" "v75 memoryless_rpd_iosurf" "v76 inplace_msaa_serial_cb_pool" "v77 cb_coalesce_split_rtbl_iosurf_srd" "v78 snap_pool_iosurf_bpe_nolock_zero_arc" "v79 render_shadow_blit_state_fastdraw_fix"; do
    grep -Fq "${mstr}" <<< "${NV_STRS}" \
        || { echo "ERROR: NVMTLDriver.bundle 缺少 v79 符号 ${mstr}" >&2; exit 1; }
done

# 1a2. VCN 4.0.2 Zero-Copy + AVX2 NT bundles + recover_vcn.sh
bash -n "${RECVCN_SRC}"
for vb_pair in \
    "PhxVADriver.bundle:PhxVADriver" \
    "AMDRadeonVADriver2.bundle:AMDRadeonVADriver2" \
    "PhxAV1VideoDecoder.bundle:PhxAV1VideoDecoder" \
    "PhxAV1VideoEncoder.bundle:PhxAV1VideoEncoder"; do
    vb="${vb_pair%%:*}"
    ve="${vb_pair##*:}"
    vbin="${PHXVA_SRC}/${vb}/Contents/MacOS/${ve}"
    [[ -f "${vbin}" ]] || { echo "ERROR: 缺少 ${vbin}" >&2; exit 1; }
    otool -l "${vbin}" | grep -A4 LC_BUILD_VERSION | grep -F "minos 15.0" >/dev/null \
        || { echo "ERROR: ${vb} minos 不是 15.0" >&2; exit 1; }
    codesign --verify --strict "${PHXVA_SRC}/${vb}"
done
VA_UUID="$(dwarfdump --uuid "${PHXVA_SRC}/PhxVADriver.bundle/Contents/MacOS/PhxVADriver" | awk 'NR==1{print $2}')"
AV1D_UUID="$(dwarfdump --uuid "${PHXVA_SRC}/PhxAV1VideoDecoder.bundle/Contents/MacOS/PhxAV1VideoDecoder" | awk 'NR==1{print $2}')"
AV1E_UUID="$(dwarfdump --uuid "${PHXVA_SRC}/PhxAV1VideoEncoder.bundle/Contents/MacOS/PhxAV1VideoEncoder" | awk 'NR==1{print $2}')"

# 1b. WujieBar.app
[[ -f "${APP_SRC}/Contents/MacOS/WujieBar" ]] || { echo "ERROR: 缺少 ${APP_SRC}" >&2; exit 1; }
otool -l "${APP_SRC}/Contents/MacOS/WujieBar" | grep -A4 LC_BUILD_VERSION | grep -F "minos 15.0" >/dev/null \
    || { echo "ERROR: WujieBar.app minos 不是 15.0" >&2; exit 1; }
codesign --verify --strict "${APP_SRC}"
APP_UUID="$(dwarfdump --uuid "${APP_SRC}/Contents/MacOS/WujieBar" | awk 'NR==1{print $2}')"

# 1b2. phxs0ixd (Issue #5 shallow wake IOP stall auto-recovery)
[[ -x "${S0D_SRC}" ]] || { echo "ERROR: 缺少 ${S0D_SRC}" >&2; exit 1; }
otool -l "${S0D_SRC}" | grep -A4 LC_BUILD_VERSION | grep -F "minos 15.0" >/dev/null \
    || { echo "ERROR: phxs0ixd minos 不是 15.0" >&2; exit 1; }
codesign --verify --strict "${S0D_SRC}"
S0D_UUID="$(dwarfdump --uuid "${S0D_SRC}" | awk 'NR==1{print $2}')"

# 1c. phxcppcd.sh
bash -n "${CPPCD_SRC}"
for pat in \
    "debug.phxs0ix_trace_awake=0" \
    "debug.phx_wake_cmos=0" \
    "debug.phx_pm_dcn_s0i3=127" \
    "debug.phxs0ix_clpc_idle_epp_ac=-1" \
    "debug.phxs0ix_clpc_idle_epp_dc=-1" \
    "debug.phxs0ix_choose_bg_smt=1" \
    "debug.phxs0ix_clpc_epp_fg_dc=48" \
    "debug.phxs0ix_clpc_epp_norm_dc=136" \
    "debug.phxs0ix_clpc_epp_bg_dc=192" \
    "debug.phxs0ix_clpc_dc_max_fg=180" \
    "debug.phxs0ix_clpc_dc_max_norm=152" \
    "debug.phxs0ix_ecore_cnt=" \
    "debug.phx_tlb_defer=1" \
    "debug.phx_pm_gfxoff_delay_ms=10" \
    "debug.phx_pm_race_burst_busy=40" \
    "debug.phx_pm_gfxoff_fast=1" \
    "debug.phxfb_drr=1" \
    "debug.phxfb_drr_idle_ms="; do
    grep -q "${pat}" "${CPPCD_SRC}" || { echo "ERROR: phxcppcd.sh 缺少 ${pat}" >&2; exit 1; }
done

S0_UUID="skipped"
BR_UUID="skipped"
AC_UUID="skipped"
if [[ "${INSTALL_KEXT}" -eq 1 ]]; then
    # 1d. PhxS0ix v22.5.0
    [[ -f "${S0_SRC}/Contents/MacOS/PhxS0ix" ]] || { echo "ERROR: 缺少 ${S0_SRC}" >&2; exit 1; }
    file "${S0_SRC}/Contents/MacOS/PhxS0ix" | grep -F "Mach-O 64-bit kext bundle x86_64" >/dev/null
    codesign --verify --strict "${S0_SRC}"
    S0_UUID="$(dwarfdump --uuid "${S0_SRC}/Contents/MacOS/PhxS0ix" | awk 'NR==1{print $2}')"
    S0_NM="$(nm "${S0_SRC}/Contents/MacOS/PhxS0ix")"
    for sym in clpcNeutralizeOneCpu sysctl__debug_phxs0ix_choose_pack sysctl__debug_phxs0ix_choose_bg_smt sysctl__debug_phxs0ix_ecore_cnt sysctl__debug_phxs0ix_ecore_max_perf sysctl__debug_phxs0ix_clpc_down_hold_us sysctl__debug_phxs0ix_clpc_dc_max_fg sysctl__debug_phxs0ix_clpc_dc_max_norm amdPmChooseCPU; do
        grep -q "${sym}" <<< "${S0_NM}" || { echo "ERROR: PhxS0ix 缺少符号 ${sym}" >&2; exit 1; }
    done

    # 1e. PhxBringup Build 85
    [[ -f "${BR_SRC}/Contents/MacOS/PhxBringup" ]] || { echo "ERROR: 缺少 ${BR_SRC}" >&2; exit 1; }
    file "${BR_SRC}/Contents/MacOS/PhxBringup" | grep -F "Mach-O 64-bit kext bundle x86_64" >/dev/null
    codesign --verify --strict "${BR_SRC}"
    BR_UUID="$(dwarfdump --uuid "${BR_SRC}/Contents/MacOS/PhxBringup" | awk 'NR==1{print $2}')"
    BR_NM="$(nm "${BR_SRC}/Contents/MacOS/PhxBringup")"
    for sym in sysctl__debug_phx_bo_contig sysctl__debug_phx_bo_contig_max_kb sysctl__debug_phx_vm_frag sysctl__debug_phx_tlb_defer sysctl__debug_phx_irq_stat sysctl__debug_phx_pm_race_idle_cap sysctl__debug_phx_pm_race_burst_busy sysctl__debug_phx_pm_gfxoff_fast sysctl__debug_phx_pm_gfxoff_fast_allows sysctl__debug_phx_vcn_serialize; do
        grep -q "${sym}" <<< "${BR_NM}" || { echo "ERROR: PhxBringup 缺少符号 ${sym}" >&2; exit 1; }
    done

    # 1f. PhxAccel Gamma LUT v2 (rgsc/ggsc/bgsc + gamma_rgb) + DRR v2.1
    [[ -f "${AC_SRC}/Contents/MacOS/PhxAccel" ]] || { echo "ERROR: 缺少 ${AC_SRC}" >&2; exit 1; }
    file "${AC_SRC}/Contents/MacOS/PhxAccel" | grep -F "Mach-O 64-bit kext bundle x86_64" >/dev/null
    codesign --verify --strict "${AC_SRC}"
    AC_UUID="$(dwarfdump --uuid "${AC_SRC}/Contents/MacOS/PhxAccel" | awk 'NR==1{print $2}')"
    AC_NM="$(nm "${AC_SRC}/Contents/MacOS/PhxAccel")"
    for sym in sysctl__debug_phxfb_gamma sysctl__debug_phxfb_gamma_rgb sysctl__debug_phxfb_gamma_stat sysctl__debug_phxfb_drr sysctl__debug_phxfb_drr_auto sysctl__debug_phxfb_drr_hz sysctl__debug_phxfb_drr_stat sysctl__debug_phxfb_zerocopy sysctl__debug_phxfb_deflash_autoresume phxNvAccelResumeDisplay; do
        grep -q "${sym}" <<< "${AC_NM}" || { echo "ERROR: PhxAccel 缺少符号 ${sym}" >&2; exit 1; }
    done
    [[ -x "${KINST}" ]] || { echo "ERROR: 缺少 ${KINST}（无法重建 AuxKC）" >&2; exit 1; }
fi

echo "  [OK] NVMTLDriver v73 UUID=${NV_UUID}"
echo "  [OK] PhxVADriver ZC2 UUID=${VA_UUID}  AV1Dec=${AV1D_UUID}  AV1Enc=${AV1E_UUID}"
echo "  [OK] WujieBar.app    UUID=${APP_UUID}"
echo "  [OK] phxs0ixd (#5)   UUID=${S0D_UUID}"
echo "  [OK] PhxBringup B85  UUID=${BR_UUID}"
echo "  [OK] PhxS0ix v22.7.0 UUID=${S0_UUID}"
echo "  [OK] PhxAccel Gamma2 UUID=${AC_UUID}"

if [[ "${PREFLIGHT_ONLY}" -eq 1 ]]; then
    COMMITTED=1
    echo "PASS: preflight 全部预检通过 (未修改任何系统文件)"
    exit 0
fi

echo "=== [2/6] 备份全部现役文件 (APFS + OC_EFI FAT32 应急副本) ==="
mkdir -p "${BACKUP_DIR}"
[[ -d "${PHXGPU_DIR}/Native/NVMTLDriver.bundle" ]] && ditto "${PHXGPU_DIR}/Native/NVMTLDriver.bundle" "${BACKUP_DIR}/NVMTLDriver.bundle"
for vb in PhxVADriver.bundle AMDRadeonVADriver2.bundle; do
    [[ -d "${PHXGPU_DIR}/${vb}" ]] && ditto "${PHXGPU_DIR}/${vb}" "${BACKUP_DIR}/${vb}"
done
for vb in PhxAV1VideoDecoder.bundle PhxAV1VideoEncoder.bundle; do
    [[ -d "${VPLUG_DIR}/${vb}" ]] && ditto "${VPLUG_DIR}/${vb}" "${BACKUP_DIR}/${vb}"
done
[[ -f "${RECVCN_DST}" ]] && cp "${RECVCN_DST}" "${BACKUP_DIR}/recover_vcn.sh"
[[ -f "${CPPCD_DST}" ]] && cp "${CPPCD_DST}" "${BACKUP_DIR}/phxcppcd.sh"
[[ -f "${S0D_DST}" ]] && cp "${S0D_DST}" "${BACKUP_DIR}/phxs0ixd"
[[ -d "${APP_DST}" ]] && ditto "${APP_DST}" "${BACKUP_DIR}/WujieBar.app"

if [[ "${INSTALL_KEXT}" -eq 1 ]]; then
    OC_MNT="$(diskutil info "${OC_DEV}" | awk -F': +' '/Mount Point/{print $2}')"
    if [[ -z "${OC_MNT}" ]]; then
        diskutil mount "${OC_DEV}" >/dev/null
        NEED_UNMOUNT=1
        OC_MNT="$(diskutil info "${OC_DEV}" | awk -F': +' '/Mount Point/{print $2}')"
    fi
    [[ -n "${OC_MNT}" && -d "${OC_MNT}/EFI/OC/Kexts" ]] || { echo "ERROR: 无法定位 OC_EFI/EFI/OC/Kexts" >&2; exit 1; }
    [[ -f "${OC_MNT}/EFI/OC/config.plist" ]] || { echo "ERROR: OC_EFI 缺少 config.plist" >&2; exit 1; }
    cp "${OC_MNT}/EFI/OC/config.plist" "${BACKUP_DIR}/config.plist"
    ditto "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext" "${BACKUP_DIR}/PhxS0ix.kext"
    ditto "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext" "${BACKUP_DIR}/PhxBringup.kext"
    [[ -d "${AC_DST}" ]] && ditto "${AC_DST}" "${BACKUP_DIR}/PhxAccel.kext"

    RESCUE_DIR="${OC_MNT}/EFI/OC/Rescue-pre-v64-b80-v22_4"
    rm -rf "${RESCUE_DIR}"
    mkdir -p "${RESCUE_DIR}"
    ditto "${BACKUP_DIR}/PhxS0ix.kext" "${RESCUE_DIR}/PhxS0ix.kext"
    ditto "${BACKUP_DIR}/PhxBringup.kext" "${RESCUE_DIR}/PhxBringup.kext"
    echo "  [OK] FAT32 应急副本: ${RESCUE_DIR}"
fi
ln -sfn "${BACKUP_DIR}" "${LATEST_LINK}"
echo "  [OK] APFS 备份: ${BACKUP_DIR}"

echo "=== [3/6] 原子热更 PhxNativeMetal v73 (Compute stage_in + Sandbox Cache + MetalFX) + VCN Zero-Copy v2 ==="
bash "${SWITCH_SH}" --upgrade-ws
NV_SWAPPED=1

atomic_swap_vcn_bundle() {
    local src="$1" dst="$2" link_path="$3"
    local parent base stage old
    parent="$(dirname "${dst}")"
    base="$(basename "${dst}")"
    stage="${parent}/.${base}.new.${TS}"
    old="${parent}/.${base}.old.${TS}"
    mkdir -p "${parent}" "$(dirname "${link_path}")"
    rm -rf "${stage}" "${old}"
    ditto --noqtn "${src}" "${stage}"
    chown -R root:wheel "${stage}"
    chmod -R go-w "${stage}"
    codesign --force --sign - "${stage}" >/dev/null
    codesign --verify --strict "${stage}"
    [[ -e "${dst}" ]] && mv "${dst}" "${old}"
    mv "${stage}" "${dst}"
    rm -rf "${old}"
    ln -sfn "${dst}" "${link_path}"
}
for vb in PhxVADriver.bundle AMDRadeonVADriver2.bundle; do
    atomic_swap_vcn_bundle "${PHXVA_SRC}/${vb}" "${PHXGPU_DIR}/${vb}" "/Library/GPUBundles/${vb}"
done
for vb in PhxAV1VideoDecoder.bundle PhxAV1VideoEncoder.bundle; do
    atomic_swap_vcn_bundle "${PHXVA_SRC}/${vb}" "${VPLUG_DIR}/${vb}" "/Library/Video/Plug-Ins/${vb}"
done
if [[ -d "$(dirname "${RECVCN_DST}")" ]]; then
    install -m 0755 -o root -g wheel "${RECVCN_SRC}" "${RECVCN_DST}"
fi
VCN_SWAPPED=1
if [[ "$(sysctl -n debug.phxvcn 2>/dev/null || echo 1)" == "0" ]]; then
    bash "${RECVCN_SRC}" >/dev/null 2>&1 || true
fi
killall VTDecoderXPCService VTEncoderXPCService com.apple.WebKit.GPU 2>/dev/null || true
echo "  [OK] VCN 4.0.2 零拷贝/AVX2-NT 插件与 recover_vcn.sh 已热更"

echo "=== [4/6] 立即热更 phxcppcd.sh + phxs0ixd (Issue #5) + WujieBar.app (虚拟 E-Core 后台节能笼) ==="
install -m 0755 -o root -g wheel "${CPPCD_SRC}" "${CPPCD_DST}"
CPPCD_SWAPPED=1
launchctl kickstart -k system/local.phxcppcd

if [[ -d "$(dirname "${S0D_DST}")" ]]; then
    install -m 0755 -o root -g wheel "${S0D_SRC}" "${S0D_DST}"
    S0D_SWAPPED=1
    launchctl kickstart -k system/local.phxs0ixd >/dev/null 2>&1 || true
fi

pkill -x WujieBar 2>/dev/null || true
rm -rf "${APP_DST}.new"
ditto "${APP_SRC}" "${APP_DST}.new"
rm -rf "${APP_DST}"
mv "${APP_DST}.new" "${APP_DST}"
APP_SWAPPED=1
if [[ -n "${REAL_USER}" && "${REAL_USER}" != "root" ]]; then
    sudo -u "${REAL_USER}" open -g "${APP_DST}" >/dev/null 2>&1 || true
fi
echo "  [OK] phxcppcd.sh + WujieBar.app 已即时生效"

if [[ "${INSTALL_KEXT}" -eq 1 ]]; then
    echo "=== [5/6] 原子更新 OC_EFI PhxBringup B85 + PhxS0ix v22.7.0 及 /L/E PhxAccel + AuxKC ==="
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
    S0_DST_UUID="$(dwarfdump --uuid "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext/Contents/MacOS/PhxS0ix" | awk 'NR==1{print $2}')"
    BR_DST_UUID="$(dwarfdump --uuid "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext/Contents/MacOS/PhxBringup" | awk 'NR==1{print $2}')"
    [[ "${S0_DST_UUID}" == "${S0_UUID}" ]] || { echo "ERROR: PhxS0ix UUID 校验不匹配" >&2; exit 1; }
    [[ "${BR_DST_UUID}" == "${BR_UUID}" ]] || { echo "ERROR: PhxBringup UUID 校验不匹配" >&2; exit 1; }
    cmp -s "${BACKUP_DIR}/config.plist" "${OC_MNT}/EFI/OC/config.plist" \
        || { echo "ERROR: config.plist 意外变化!" >&2; exit 1; }

    rm -rf "${AC_DST}.new"
    ditto "${AC_SRC}" "${AC_DST}.new"
    chown -R root:wheel "${AC_DST}.new"
    rm -rf "${AC_DST}"
    mv "${AC_DST}.new" "${AC_DST}"
    AC_SWAPPED=1
    "${KINST}"
    echo "  [OK] OC_EFI (config.plist 零改动) + /Library/Extensions/PhxAccel.kext AuxKC 重建完成"
else
    echo "=== [5/6] 跳过内核 kext 更新 (--no-kext 模式) ==="
fi

echo "=== [6/6] 提交事务 ==="
COMMITTED=1
echo ""
echo "PASS: 全栈升级包 (Metal v79 WindowServer Shadow-Blit-State 0-Hang & FastDraw Fix + v78 Same-BPE Zero-Lock IOSurf/SnapPool/Zero-ARC + Battery GPU 1500MHz Knee + v77 CB Coalescing + v76 In-Place MSAA + VCN Zero-Copy v2.1 16-Slot + B85 Fast-GFXOFF + PhxS0ix v22.7.0 虚拟 E-Core 簇 + PhxAccel Gamma v2/DRR 400ms + WujieBar) 已安装完成！"
echo "  - 立即已生效: NVMTLDriver v79 (${NV_UUID}) + VCN 16-Slot (${VA_UUID}/${AV1D_UUID}/${AV1E_UUID}) + phxs0ixd (${S0D_UUID}) + phxcppcd.sh (Battery GPU 1500MHz Knee + Race-to-Idle + 6P+2E + DRR 400ms) + WujieBar.app (${APP_UUID})"
if [[ "${INSTALL_KEXT}" -eq 1 ]]; then
    echo "  - 重启后生效: PhxBringup B85 (${BR_UUID}) + PhxS0ix v22.7.0 (${S0_UUID}) + PhxAccel Gamma v2/DRR v2.1 (${AC_UUID})"
fi
echo "  - 一键回滚  : sudo bash ${REPO_ROOT}/scripts/macos/rollback_v64_b80_v22_4_pack.sh"
echo "  - 启后验收  : bash ${REPO_ROOT}/scripts/macos/verify_v64_b80_v22_4_pack.sh"
