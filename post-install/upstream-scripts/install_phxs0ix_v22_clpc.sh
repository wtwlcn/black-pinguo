#!/bin/bash
# install_phxs0ix_v22_clpc.sh — Deploy PhxS0ix.kext v22.0.0 (Native XNU PhxCLPC per-core QoS/Urgency
# hardware CPPC scheduling) + updated phxcppcd.sh + safe Stage 1 ctl/clpc=1 telemetry default.
#
# Usage:
#   sudo bash scripts/macos/install_phxs0ix_v22_clpc.sh           # Default: Stage 2 (ctl/clpc=auto, Apple-XCPM balanced)
#   sudo bash scripts/macos/install_phxs0ix_v22_clpc.sh --stage1  # Safe read-only telemetry mode (ctl/clpc=1, zero WRMSR)
#   sudo bash scripts/macos/install_phxs0ix_v22_clpc.sh --sprint  # Stage 2 sprint profile (ctl/clpc=sprint)
#   sudo bash scripts/macos/install_phxs0ix_v22_clpc.sh --eco     # Stage 2 eco profile (ctl/clpc=eco)
#
# Safety:
#   - ONLY touches PhxS0ix.kext on OC_EFI (/dev/disk0s2), /Users/Shared/gpu/phxcppcd.sh,
#     and /Users/Shared/gpu/ctl/clpc.
#   - NEVER touches config.plist entries (-v preserved), PhxBringup, PhxAccel, AuxKC,
#     macOS SSV, or Linux/rEFInd/Windows partitions.
#   - Creates both APFS backup and FAT32 OC_EFI Ubuntu emergency recovery pack with auto-rollback.
#   - Boot-arg emergency kill-switch: -phxs0ix_no_clpc (100% v21.5.0 parity).

set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

INIT_CLPC_MODE="auto"
case "${1:-}" in
    --stage1) INIT_CLPC_MODE="1" ;;
    --sprint) INIT_CLPC_MODE="sprint" ;;
    --eco)    INIT_CLPC_MODE="eco" ;;
    --arm|"") INIT_CLPC_MODE="auto" ;;
esac

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
KEXT_SRC="${REPO_ROOT}/scripts/macos/build-out/phxs0ix/PhxS0ix.kext"
CPPCD_SRC="${REPO_ROOT}/scripts/macos/phxcppcd.sh"
CPPCD_DST="/Users/Shared/gpu/phxcppcd.sh"
CLPC_CTL="/Users/Shared/gpu/ctl/clpc"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="/Users/Shared/gpu/backup-pre-phxs0ix-v22_0-${TS}"
LATEST_LINK="/Users/Shared/gpu/backup-pre-phxs0ix-v22_0-latest"
OC_DEV="/dev/disk0s2"
OC_MNT=""
NEED_UNMOUNT=0
COMMITTED=0
KEXT_SWAPPED=0
CPPCD_SWAPPED=0
CLPC_SWAPPED=0

cleanup() {
    local rc=$?
    if [[ "$COMMITTED" -eq 0 ]]; then
        echo "WARNING: 安装未完成 (rc=${rc})，正在自动回滚已改动项..." >&2
        if [[ "$KEXT_SWAPPED" -eq 1 && -n "$OC_MNT" && -d "${BACKUP_DIR}/PhxS0ix.kext" ]]; then
            rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext" 2>/dev/null || true
            ditto "${BACKUP_DIR}/PhxS0ix.kext" "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext" 2>/dev/null || true
        fi
        if [[ "$CPPCD_SWAPPED" -eq 1 && -f "${BACKUP_DIR}/phxcppcd.sh" ]]; then
            cp -p "${BACKUP_DIR}/phxcppcd.sh" "$CPPCD_DST" 2>/dev/null || true
            chmod 755 "$CPPCD_DST" 2>/dev/null || true
            launchctl kickstart -k system/local.phxcppcd 2>/dev/null || true
        fi
        if [[ "$CLPC_SWAPPED" -eq 1 ]]; then
            if [[ -f "${BACKUP_DIR}/clpc" ]]; then
                cp -p "${BACKUP_DIR}/clpc" "$CLPC_CTL" 2>/dev/null || true
            else
                rm -f "$CLPC_CTL" 2>/dev/null || true
            fi
        fi
    fi
    if [[ "$NEED_UNMOUNT" -eq 1 && -n "$OC_MNT" ]]; then
        sync
        diskutil unmount "$OC_DEV" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

echo "=== [1/5] 预检 PhxS0ix.kext v22.0.0 (PhxCLPC) 与 phxcppcd.sh ==="
if [[ ! -d "$KEXT_SRC" || ! -f "${KEXT_SRC}/Contents/MacOS/PhxS0ix" ]]; then
    echo "ERROR: 未找到 ${KEXT_SRC}" >&2
    exit 1
fi
file "${KEXT_SRC}/Contents/MacOS/PhxS0ix" | grep -F "Mach-O 64-bit kext bundle x86_64" >/dev/null
codesign --verify --strict "$KEXT_SRC"
VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${KEXT_SRC}/Contents/Info.plist")"
if [[ "$VER" != "22.0."* ]]; then
    echo "ERROR: 预期版本 22.0.x，实际为 ${VER}" >&2
    exit 1
fi
UUID="$(dwarfdump --uuid "${KEXT_SRC}/Contents/MacOS/PhxS0ix" | awk '{print $2; exit}')"
NM_OUT="$(nm "${KEXT_SRC}/Contents/MacOS/PhxS0ix")"
for sym in \
    amdPmThreadTellUrgency \
    amdPmActiveRTThreads \
    sysctl__debug_phxs0ix_clpc \
    sysctl__debug_phxs0ix_clpc_ac \
    sysctl__debug_phxs0ix_clpc_stat \
    sysctl__debug_phxs0ix_clpc_rt_cstate \
    sysctl__debug_phxs0ix_clpc_bg_cap \
    gClpcProf \
    sysctl__debug_phxs0ix_trace_awake \
    sysctl__debug_phxs0ix_idle_cstate \
    sysctl__debug_phxs0ix_no_rtc_wake \
    gRsmuDcApplied \
    amdPmMachineIdle; do
    if ! grep -q "$sym" <<< "$NM_OUT"; then
        echo "ERROR: ${KEXT_SRC} 缺少关键符号 ${sym}" >&2
        exit 1
    fi
done
# Verify gClpcProf is in initialized __DATA,__data ('d'), never zeroed BSS ('b')
if ! grep -E " d .*gClpcProf" <<< "$NM_OUT" >/dev/null; then
    echo "ERROR: gClpcProf 未位于已初始化 __DATA,__data 段" >&2
    exit 1
fi
if [[ -n "$(find "$KEXT_SRC" -name '*.bak*')" ]]; then
    echo "ERROR: ${KEXT_SRC} 内存在 .bak* 残留文件" >&2
    exit 1
fi

bash -n "$CPPCD_SRC"
grep -q "debug.phxs0ix_trace_awake=0" "$CPPCD_SRC"
grep -q "debug.phx_wake_cmos=0" "$CPPCD_SRC"
grep -q "debug.phx_pm_dcn_s0i3=127" "$CPPCD_SRC"
grep -q "debug.phxs0ix_no_rtc_wake=1" "$CPPCD_SRC"
grep -q "debug.phxs0ix_clpc" "$CPPCD_SRC"
echo "  [OK] 预检全部通过 (PhxS0ix ${VER}, UUID=${UUID})。"

echo "=== [2/5] 验证并挂载 OC_EFI (${OC_DEV}) ==="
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
KEXT_DST="${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
if [[ ! -f "$CFG" || ! -d "$KEXT_DST" ]]; then
    echo "ERROR: OC_EFI 缺少 ${CFG} 或 ${KEXT_DST}" >&2
    exit 1
fi

echo "=== [3/5] 备份当前 config.plist、PhxS0ix.kext、phxcppcd.sh 与 ctl/clpc ==="
mkdir -p "$BACKUP_DIR"
cp -p "$CFG" "${OC_MNT}/EFI/OC/config.plist.bak-v22_0-${TS}"
cp -p "$CFG" "${BACKUP_DIR}/config.plist"
ditto "$KEXT_DST" "${BACKUP_DIR}/PhxS0ix.kext"
[[ -f "$CPPCD_DST" ]] && cp -p "$CPPCD_DST" "${BACKUP_DIR}/phxcppcd.sh"
[[ -f "$CLPC_CTL" ]] && cp -p "$CLPC_CTL" "${BACKUP_DIR}/clpc"
ln -sfn "$BACKUP_DIR" "$LATEST_LINK"
echo "  APFS 备份: ${BACKUP_DIR}"
echo "  EFI 配置备份: ${OC_MNT}/EFI/OC/config.plist.bak-v22_0-${TS}"

UBU_BAK_DIR="${OC_MNT}/EFI/OC/Kexts-Backup-PreV22_0"
OC_FREE_KB="$(df -k "$OC_MNT" | awk 'NR==2 {print $4}')"
if [[ "${OC_FREE_KB:-0}" -ge 4096 ]]; then
    rm -rf "$UBU_BAK_DIR"
    mkdir -p "$UBU_BAK_DIR"
    cp -p "$CFG" "${UBU_BAK_DIR}/config.plist"
    ditto "$KEXT_DST" "${UBU_BAK_DIR}/PhxS0ix.kext"
    cat > "${UBU_BAK_DIR}/restore_from_ubuntu.sh" <<'EOF'
#!/bin/bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OC_DIR="$(cd "$HERE/.." && pwd)"
rm -rf "$OC_DIR/Kexts/PhxS0ix.kext"
cp -a "$HERE/PhxS0ix.kext" "$OC_DIR/Kexts/PhxS0ix.kext"
sync
echo "Restored pre-v22.0 PhxS0ix.kext on OC_EFI."
EOF
    chmod 755 "${UBU_BAK_DIR}/restore_from_ubuntu.sh"
    echo "  Ubuntu FAT32 应急恢复包: ${UBU_BAK_DIR} (剩余 ${OC_FREE_KB} KB)"
fi

echo "=== [4/5] 部署 PhxS0ix.kext v22.0.0 至 OC_EFI ==="
TMP_KEXT="${OC_MNT}/EFI/OC/Kexts/.PhxS0ix.kext.new.${TS}"
rm -rf "$TMP_KEXT"
ditto "$KEXT_SRC" "$TMP_KEXT"
rm -rf "$KEXT_DST"
mv "$TMP_KEXT" "$KEXT_DST"
KEXT_SWAPPED=1
codesign --verify --strict "$KEXT_DST"
sync

echo "=== [5/5] 部署 phxcppcd.sh 与 ctl/clpc=${INIT_CLPC_MODE} ==="
TMP_CPPCD="/Users/Shared/gpu/.phxcppcd.sh.new.${TS}"
install -m 0755 -o root -g wheel "$CPPCD_SRC" "$TMP_CPPCD"
mv -f "$TMP_CPPCD" "$CPPCD_DST"
CPPCD_SWAPPED=1

CTL_OWNER="$(stat -f '%Su' /dev/console 2>/dev/null || echo <user>)"
[[ -z "$CTL_OWNER" || "$CTL_OWNER" == "root" ]] && CTL_OWNER="<user>"
TMP_CLPC="/Users/Shared/gpu/.clpc.new.${TS}"
printf '%s\n' "$INIT_CLPC_MODE" > "$TMP_CLPC"
chmod 644 "$TMP_CLPC"
chown "${CTL_OWNER}:staff" "$TMP_CLPC" 2>/dev/null || true
mv -f "$TMP_CLPC" "$CLPC_CTL"
CLPC_SWAPPED=1

launchctl kickstart -k system/local.phxcppcd
COMMITTED=1

echo ""
echo "✅ PhxS0ix v22.0.0 (PhxCLPC, UUID=${UUID}) + phxcppcd.sh 部署完成！"
echo "  - 备份目录: ${BACKUP_DIR}"
echo "  - 一键回滚: sudo bash ${REPO_ROOT}/scripts/macos/rollback_phxs0ix_v22_clpc.sh"
echo "  - 初始模式: ctl/clpc=${INIT_CLPC_MODE} (1=Stage 1 零写入只读遥测安全启动；auto=Stage 2 全核硬件 CLPC)"
echo "  - 下一步: 重启进入 v22.0.0 后运行:"
echo "      bash ${REPO_ROOT}/scripts/macos/verify_phxs0ix_v22_clpc.sh"
