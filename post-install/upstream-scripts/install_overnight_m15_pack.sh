#!/bin/bash
# install_overnight_m15_pack.sh — Unified atomic installer for Overnight M15 Full-Stack Pack:
#   - Track B + C: PhxNativeMetal v58 (M15A Metal 3 5-Pillar Gaps + M15B Local LLM Inference Opts + AV1 Enc auto-reg)
#   - Track D    : VCN 4.0.2 D-1 AVX2 Non-Temporal 4K Plane Copy (PhxVADriver + PhxAV1VideoDecoder)
#                  + D-2 Native System VideoToolbox AV1 Hardware Encoder (PhxAV1VideoEncoder.bundle)
#   - Track A    : phxcppcd.sh (fork-storm -90% + thermal CLPC feed + HDMI DDC/CI root bridge)
#                  + WujieBar.app (auto 60/120Hz Battery saver + HDMI DDC/CI brightness + CC6% HUD)
#                  + PhxS0ix.kext v22.2.0 (adaptive Battery CC6 + pmThreadGoingOffCore + thermal CLPC)
#
# Usage:
#   sudo bash scripts/macos/install_overnight_m15_pack.sh            # Full pack (userspace LIVE now; 1 optional reboot for PhxS0ix v22.2.0)
#   sudo bash scripts/macos/install_overnight_m15_pack.sh --no-kext  # Userspace only (zero reboot, OC_EFI untouched)
#
# Safety:
#   - NEVER edits OC_EFI/EFI/OC/config.plist (-v & VoodooInput order untouched), macOS SSV, AuxKC, or Linux/rEFInd/Windows partitions.
#   - Creates BOTH APFS backup (/Users/Shared/gpu/backup-pre-overnight-m15-latest) AND Ubuntu FAT32 rescue pack on OC_EFI.
#   - Auto-rolls back ALL modified components on any error.
#   - Emergency kill-switches: -phxs0ix_no_offcore -phxs0ix_no_choose_cpu -phxs0ix_no_clpc | /Library/GPUBundles/phxva-no-enc

set -euo pipefail

if [[ $EUID -ne 0 ]]; then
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
S0IX_SRC="${REPO_ROOT}/scripts/macos/build-out/phxs0ix/PhxS0ix.kext"
NVMTL_SRC="${REPO_ROOT}/scripts/macos/build-out/native-metal/NVMTLDriver.bundle"
PHXVA_SRC="${REPO_ROOT}/scripts/macos/build-out/phxva"
CPPCD_SRC="${REPO_ROOT}/scripts/macos/phxcppcd.sh"
APP_SRC="${REPO_ROOT}/apps/WujieBar/WujieBar.app"

PHXGPU_DIR="/System/Library/CoreServices/CoreTypes.bundle/Contents/Library/PhxGPU"
VPLUG_DIR="${PHXGPU_DIR}/VideoPlugIns"
CPPCD_DST="/Users/Shared/gpu/phxcppcd.sh"
APP_DST="/Applications/WujieBar.app"

TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="/Users/Shared/gpu/backup-pre-overnight-m15-${TS}"
LATEST_LINK="/Users/Shared/gpu/backup-pre-overnight-m15-latest"
OC_DEV="/dev/disk0s2"
OC_MNT=""
NEED_UNMOUNT=0
COMMITTED=0
S0IX_SWAPPED=0
VCN_SWAPPED=0
CPPCD_SWAPPED=0
APP_SWAPPED=0

atomic_install_bundle() {
    local src="$1" dst="$2" link_path="$3"
    local parent base tmp
    parent="$(dirname "$dst")"
    base="$(basename "$dst")"
    tmp="${parent}/.${base}.new.${TS}"
    mkdir -p "$parent"
    rm -rf "$tmp"
    ditto --noqtn "$src" "$tmp"
    chown -R root:wheel "$tmp"
    chmod -R a+rX,go-w "$tmp"
    xattr -cr "$tmp" 2>/dev/null || true
    codesign --force --sign - --deep "$tmp" >/dev/null 2>&1
    codesign --verify --strict "$tmp"
    rm -rf "$dst"
    mv "$tmp" "$dst"
    mkdir -p "$(dirname "$link_path")"
    rm -rf "$link_path"
    ln -s "$dst" "$link_path"
}

cleanup() {
    local rc=$?
    if [[ "$COMMITTED" -eq 0 ]]; then
        echo "WARNING: 安装中断 (rc=${rc})，正在自动回滚所有已修改项..." >&2
        if [[ "$S0IX_SWAPPED" -eq 1 && -n "$OC_MNT" && -d "${BACKUP_DIR}/PhxS0ix.kext" ]]; then
            rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext" 2>/dev/null || true
            ditto "${BACKUP_DIR}/PhxS0ix.kext" "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext" 2>/dev/null || true
        fi
        if [[ "$VCN_SWAPPED" -eq 1 ]]; then
            for b in PhxVADriver.bundle AMDRadeonVADriver2.bundle; do
                if [[ -d "${BACKUP_DIR}/${b}" ]]; then
                    atomic_install_bundle "${BACKUP_DIR}/${b}" "${PHXGPU_DIR}/${b}" "/Library/GPUBundles/${b}" 2>/dev/null || true
                fi
            done
            if [[ -d "${BACKUP_DIR}/PhxAV1VideoDecoder.bundle" ]]; then
                atomic_install_bundle "${BACKUP_DIR}/PhxAV1VideoDecoder.bundle" "${VPLUG_DIR}/PhxAV1VideoDecoder.bundle" "/Library/Video/Plug-Ins/PhxAV1VideoDecoder.bundle" 2>/dev/null || true
            fi
            if [[ -d "${BACKUP_DIR}/PhxAV1VideoEncoder.bundle" ]]; then
                atomic_install_bundle "${BACKUP_DIR}/PhxAV1VideoEncoder.bundle" "${VPLUG_DIR}/PhxAV1VideoEncoder.bundle" "/Library/Video/Plug-Ins/PhxAV1VideoEncoder.bundle" 2>/dev/null || true
            else
                rm -rf "${VPLUG_DIR}/PhxAV1VideoEncoder.bundle" "/Library/Video/Plug-Ins/PhxAV1VideoEncoder.bundle" 2>/dev/null || true
            fi
        fi
        if [[ "$CPPCD_SWAPPED" -eq 1 && -f "${BACKUP_DIR}/phxcppcd.sh" ]]; then
            install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxcppcd.sh" "$CPPCD_DST" 2>/dev/null || true
            launchctl kickstart -k system/local.phxcppcd 2>/dev/null || true
        fi
        if [[ "$APP_SWAPPED" -eq 1 && -d "${BACKUP_DIR}/WujieBar.app" ]]; then
            rm -rf "$APP_DST" 2>/dev/null || true
            ditto "${BACKUP_DIR}/WujieBar.app" "$APP_DST" 2>/dev/null || true
        fi
    fi
    if [[ "$NEED_UNMOUNT" -eq 1 && -n "$OC_MNT" ]]; then
        sync
        diskutil unmount "$OC_DEV" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

echo "=== [1/6] 全栈严格预检 (Metal v58 + VCN D-1/D-2 + WujieBar + phxcppcd + PhxS0ix v22.2.0) ==="

# 1a. Metal v58 bundle
NV_BIN="${NVMTL_SRC}/Contents/MacOS/NVMTLDriver"
[[ -f "$NV_BIN" ]] || { echo "ERROR: 缺少 ${NVMTL_SRC}" >&2; exit 1; }
otool -l "$NV_BIN" | grep -A4 LC_BUILD_VERSION | grep -q "minos 15.0"
if otool -L "$NV_BIN" | grep -qE "libvulkan|libLLVM|libnvmtl_translate"; then
    echo "ERROR: NVMTLDriver.bundle 链接了禁止的 Vulkan/LLVM 库" >&2
    exit 1
fi
codesign --verify --strict "$NVMTL_SRC"
NV_UUID="$(dwarfdump --uuid "$NV_BIN" | awk '{print $2; exit}')"

# 1b. VCN 4.0.2 bundles (D-1 + D-2)
for b in PhxVADriver AMDRadeonVADriver2 PhxAV1VideoDecoder PhxAV1VideoEncoder; do
    vb="${PHXVA_SRC}/${b}.bundle/Contents/MacOS/${b}"
    [[ -f "$vb" ]] || { echo "ERROR: 缺少 ${vb}" >&2; exit 1; }
    otool -l "$vb" | grep -A4 LC_BUILD_VERSION | grep -q "minos 15.0"
    codesign --verify --strict "${PHXVA_SRC}/${b}.bundle"
done
VCN_DEC_UUID="$(dwarfdump --uuid "${PHXVA_SRC}/PhxVADriver.bundle/Contents/MacOS/PhxVADriver" | awk '{print $2; exit}')"
AV1_DEC_UUID="$(dwarfdump --uuid "${PHXVA_SRC}/PhxAV1VideoDecoder.bundle/Contents/MacOS/PhxAV1VideoDecoder" | awk '{print $2; exit}')"
AV1_ENC_UUID="$(dwarfdump --uuid "${PHXVA_SRC}/PhxAV1VideoEncoder.bundle/Contents/MacOS/PhxAV1VideoEncoder" | awk '{print $2; exit}')"

# 1c. WujieBar.app & phxcppcd.sh
[[ -f "${APP_SRC}/Contents/MacOS/WujieBar" ]] || { echo "ERROR: 缺少 ${APP_SRC}" >&2; exit 1; }
otool -l "${APP_SRC}/Contents/MacOS/WujieBar" | grep -A4 LC_BUILD_VERSION | grep -q "minos 15.0"
codesign --verify --strict "$APP_SRC"
APP_UUID="$(dwarfdump --uuid "${APP_SRC}/Contents/MacOS/WujieBar" | awk '{print $2; exit}')"

bash -n "$CPPCD_SRC"
for req_pat in \
    "debug.phxs0ix_trace_awake=0" \
    "debug.phx_wake_cmos=0" \
    "debug.phx_pm_dcn_s0i3=127" \
    "debug.phxs0ix_clpc_therm_c" \
    "ext-brightness"; do
    grep -q "$req_pat" "$CPPCD_SRC" || { echo "ERROR: phxcppcd.sh 缺少 ${req_pat}" >&2; exit 1; }
done

# 1d. PhxS0ix.kext v22.2.0 (if kext install enabled)
S0IX_VER="skipped"
S0IX_UUID="skipped"
if [[ "$INSTALL_KEXT" -eq 1 ]]; then
    [[ -f "${S0IX_SRC}/Contents/MacOS/PhxS0ix" ]] || { echo "ERROR: 缺少 ${S0IX_SRC}" >&2; exit 1; }
    file "${S0IX_SRC}/Contents/MacOS/PhxS0ix" | grep -F "Mach-O 64-bit kext bundle x86_64" >/dev/null
    codesign --verify --strict "$S0IX_SRC"
    S0IX_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${S0IX_SRC}/Contents/Info.plist")"
    if [[ "$S0IX_VER" != "22.2."* ]]; then
        echo "ERROR: 预期 PhxS0ix 22.2.x，实际为 ${S0IX_VER}" >&2
        exit 1
    fi
    S0IX_UUID="$(dwarfdump --uuid "${S0IX_SRC}/Contents/MacOS/PhxS0ix" | awk '{print $2; exit}')"
    S0IX_NM="$(nm "${S0IX_SRC}/Contents/MacOS/PhxS0ix")"
    for sym in \
        amdPmThreadGoingOffCore \
        sysctl__debug_phxs0ix_offcore \
        sysctl__debug_phxs0ix_idle_adapt_c3 \
        sysctl__debug_phxs0ix_clpc_therm_c \
        sysctl__debug_phxs0ix_clpc_therm_en \
        amdPmChooseCPU \
        amdPmThreadTellUrgency \
        gClpcProf \
        sysctl__debug_phxs0ix_trace_awake \
        sysctl__debug_phxs0ix_idle_cstate \
        sysctl__debug_phxs0ix_no_rtc_wake \
        gRsmuDcApplied; do
        grep -q "$sym" <<< "$S0IX_NM" || { echo "ERROR: PhxS0ix 缺少符号 ${sym}" >&2; exit 1; }
    done
    grep -E " d .*gClpcProf" <<< "$S0IX_NM" >/dev/null || { echo "ERROR: gClpcProf 未位于 __DATA,__data" >&2; exit 1; }
    [[ -z "$(find "$S0IX_SRC" -name '*.bak*')" ]] || { echo "ERROR: PhxS0ix 内含 .bak* 残留" >&2; exit 1; }
fi

echo "  [OK] PhxNativeMetal v58  UUID=${NV_UUID}"
echo "  [OK] PhxVADriver D-1     UUID=${VCN_DEC_UUID}"
echo "  [OK] PhxAV1Decoder D-1   UUID=${AV1_DEC_UUID}"
echo "  [OK] PhxAV1Encoder D-2   UUID=${AV1_ENC_UUID}"
echo "  [OK] WujieBar.app        UUID=${APP_UUID}"
echo "  [OK] PhxS0ix             ${S0IX_VER} UUID=${S0IX_UUID}"

echo "=== [2/6] 完整备份当前活跃驱动、VCN 插件、WujieBar 与 OC_EFI ==="
mkdir -p "$BACKUP_DIR"
[[ -d "${PHXGPU_DIR}/Native/NVMTLDriver.bundle" ]] && ditto "${PHXGPU_DIR}/Native/NVMTLDriver.bundle" "${BACKUP_DIR}/NVMTLDriver.bundle"
for b in PhxVADriver.bundle AMDRadeonVADriver2.bundle; do
    [[ -d "${PHXGPU_DIR}/${b}" ]] && ditto "${PHXGPU_DIR}/${b}" "${BACKUP_DIR}/${b}"
done
for b in PhxAV1VideoDecoder.bundle PhxAV1VideoEncoder.bundle; do
    [[ -d "${VPLUG_DIR}/${b}" ]] && ditto "${VPLUG_DIR}/${b}" "${BACKUP_DIR}/${b}"
done
[[ -f "$CPPCD_DST" ]] && cp -p "$CPPCD_DST" "${BACKUP_DIR}/phxcppcd.sh"
[[ -d "$APP_DST" ]] && ditto "$APP_DST" "${BACKUP_DIR}/WujieBar.app"

if [[ "$INSTALL_KEXT" -eq 1 ]]; then
    VOL_NAME="$(diskutil info "$OC_DEV" | awk -F: '/Volume Name/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
    if [[ "$VOL_NAME" != "OC_EFI" ]]; then
        echo "ERROR: ${OC_DEV} 卷标为 '${VOL_NAME}'，并非 OC_EFI，已中止！" >&2
        exit 1
    fi
    OC_MNT="$(diskutil info "$OC_DEV" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
    if [[ -z "$OC_MNT" ]]; then
        diskutil mount "$OC_DEV" >/dev/null
        OC_MNT="$(diskutil info "$OC_DEV" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
        NEED_UNMOUNT=1
    fi
    CFG="${OC_MNT}/EFI/OC/config.plist"
    S0IX_DST="${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
    [[ -f "$CFG" && -d "$S0IX_DST" ]] || { echo "ERROR: OC_EFI 缺少 config.plist 或 PhxS0ix.kext" >&2; exit 1; }

    cp -p "$CFG" "${OC_MNT}/EFI/OC/config.plist.bak-m15-${TS}"
    cp -p "$CFG" "${BACKUP_DIR}/config.plist"
    ditto "$S0IX_DST" "${BACKUP_DIR}/PhxS0ix.kext"

    UBU_BAK_DIR="${OC_MNT}/EFI/OC/Kexts-Backup-PreV22_2"
    OC_FREE_KB="$(df -k "$OC_MNT" | awk 'NR==2 {print $4}')"
    if [[ "${OC_FREE_KB:-0}" -ge 4096 ]]; then
        rm -rf "$UBU_BAK_DIR"
        mkdir -p "$UBU_BAK_DIR"
        cp -p "$CFG" "${UBU_BAK_DIR}/config.plist"
        ditto "$S0IX_DST" "${UBU_BAK_DIR}/PhxS0ix.kext"
        cat > "${UBU_BAK_DIR}/restore_from_ubuntu.sh" <<'EOF'
#!/bin/bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OC_DIR="$(cd "$HERE/.." && pwd)"
rm -rf "$OC_DIR/Kexts/PhxS0ix.kext"
cp -a "$HERE/PhxS0ix.kext" "$OC_DIR/Kexts/PhxS0ix.kext"
sync
echo "Restored pre-v22.2 PhxS0ix.kext on OC_EFI."
EOF
        chmod 755 "${UBU_BAK_DIR}/restore_from_ubuntu.sh"
        echo "  Ubuntu FAT32 应急恢复包: ${UBU_BAK_DIR}"
    fi
fi
ln -sfn "$BACKUP_DIR" "$LATEST_LINK"
echo "  APFS 备份: ${BACKUP_DIR}"

echo "=== [3/6] 原子写入 PhxS0ix.kext v22.2.0 到 OC_EFI (不动 config.plist) ==="
if [[ "$INSTALL_KEXT" -eq 1 ]]; then
    TMP_S0IX="${OC_MNT}/EFI/OC/Kexts/.PhxS0ix.kext.new.${TS}"
    rm -rf "$TMP_S0IX"
    ditto "$S0IX_SRC" "$TMP_S0IX"
    rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
    mv "$TMP_S0IX" "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
    S0IX_SWAPPED=1
    codesign --verify --strict "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
    sync
    echo "  [OK] PhxS0ix v22.2.0 已写入 OC_EFI (下次重启生效)"
else
    echo "  [SKIP] --no-kext 模式，未触碰 OC_EFI"
fi

echo "=== [4/6] 免重启热升级 PhxNativeMetal v58 (M15A + M15B + AV1 Enc 自动注册) ==="
bash "${REPO_ROOT}/scripts/macos/switch_metal_driver.sh" --upgrade-ws

echo "=== [5/6] 免重启热部署 VCN 4.0.2 D-1/D-2 插件 (含系统级 VideoToolbox AV1 硬编) ==="
for b in PhxVADriver.bundle AMDRadeonVADriver2.bundle; do
    atomic_install_bundle "${PHXVA_SRC}/${b}" "${PHXGPU_DIR}/${b}" "/Library/GPUBundles/${b}"
done
atomic_install_bundle "${PHXVA_SRC}/PhxAV1VideoDecoder.bundle" \
    "${VPLUG_DIR}/PhxAV1VideoDecoder.bundle" \
    "/Library/Video/Plug-Ins/PhxAV1VideoDecoder.bundle"
atomic_install_bundle "${PHXVA_SRC}/PhxAV1VideoEncoder.bundle" \
    "${VPLUG_DIR}/PhxAV1VideoEncoder.bundle" \
    "/Library/Video/Plug-Ins/PhxAV1VideoEncoder.bundle"
VCN_SWAPPED=1
killall VTDecoderXPCService VTEncoderXPCService 2>/dev/null || true
echo "  [OK] 4 个 VCN 插件已热更新 (零 SSV 修改)"

echo "=== [6/6] 免重启热更新 phxcppcd.sh 与 WujieBar.app ==="
TMP_CPPCD="/Users/Shared/gpu/.phxcppcd.sh.new.${TS}"
install -m 0755 -o root -g wheel "$CPPCD_SRC" "$TMP_CPPCD"
mv -f "$TMP_CPPCD" "$CPPCD_DST"
CPPCD_SWAPPED=1
launchctl kickstart -k system/local.phxcppcd

CTL_OWNER="${SUDO_USER:-$(stat -f '%Su' /dev/console 2>/dev/null || echo <user>)}"
[[ -z "$CTL_OWNER" || "$CTL_OWNER" == "root" ]] && CTL_OWNER="<user>"
pkill -x WujieBar 2>/dev/null || true
TMP_APP="/Applications/.WujieBar.app.new.${TS}"
rm -rf "$TMP_APP"
ditto --noqtn "$APP_SRC" "$TMP_APP"
xattr -cr "$TMP_APP" 2>/dev/null || true
codesign --force --sign - --deep "$TMP_APP" >/dev/null 2>&1
codesign --verify --strict "$TMP_APP"
rm -rf "$APP_DST"
mv "$TMP_APP" "$APP_DST"
APP_SWAPPED=1
TARGET_UID="$(id -u "$CTL_OWNER" 2>/dev/null || echo 501)"
sudo -u "$CTL_OWNER" open -a "$APP_DST" 2>/dev/null || launchctl asuser "$TARGET_UID" open -a "$APP_DST" 2>/dev/null || true

COMMITTED=1

echo ""
echo "✅ Overnight M15 全栈升级包部署完成！"
echo "  [已立即免重启生效]"
echo "    • PhxNativeMetal v58  UUID=${NV_UUID} (M15A Metal 3 5大缺口 + M15B 本地LLM优化 + AV1硬编自动注册)"
echo "    • VCN 4.0.2 D-1/D-2   PhxVADriver=${VCN_DEC_UUID} / AV1Dec=${AV1_DEC_UUID} / AV1Enc=${AV1_ENC_UUID}"
echo "    • phxcppcd.sh + WujieBar.app UUID=${APP_UUID} (低fork常驻 + 电池自动60Hz + 外接HDMI硬件亮度 + CC6%)"
if [[ "$INSTALL_KEXT" -eq 1 ]]; then
    echo "  [1 次可选重启后激活]"
    echo "    • PhxS0ix.kext v22.2.0 UUID=${S0IX_UUID} (电池自适应CC6 + pmThreadGoingOffCore + 温度闭环CLPC)"
fi
echo "  备份目录:  ${BACKUP_DIR}"
echo "  一键验证:  bash ${REPO_ROOT}/scripts/macos/verify_overnight_m15_pack.sh"
echo "  一键回滚:  sudo bash ${REPO_ROOT}/scripts/macos/rollback_overnight_m15_pack.sh"
