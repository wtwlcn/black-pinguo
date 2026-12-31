#!/bin/bash
# install_white_mac_sched_v22_1_b77.sh — Unified SINGLE-REBOOT safe installer for:
#   1. PhxS0ix.kext v22.1.0   (Native Apple-style XNU PhxCLPC + pmChooseCPU preferred-core/SMT steering)
#   2. PhxBringup.kext Build 77 (Event-driven GPU Race-to-Idle DPM mode=3 + Build 76 MMHUB VMID isolation)
#   3. phxcppcd.sh + WujieBar.app (PhxCLPC / pmChooseCPU / Race-to-Idle / dynamic external refresh UI)
#
# Usage:
#   sudo bash scripts/macos/install_white_mac_sched_v22_1_b77.sh            # Safe default: choose-cpu=1 (Stage 1 dry-run)
#   sudo bash scripts/macos/install_white_mac_sched_v22_1_b77.sh --arm      # Active: choose-cpu=auto + gpu-cap=race
#   sudo bash scripts/macos/install_white_mac_sched_v22_1_b77.sh --stage1   # Explicit Stage 1 dry-run telemetry
#
# Safety:
#   - ONLY updates PhxS0ix.kext + PhxBringup.kext on OC_EFI (/dev/disk0s2), /Users/Shared/gpu/phxcppcd.sh,
#     /Users/Shared/gpu/ctl/{choose-cpu,gpu-cap}, and /Applications/WujieBar.app.
#   - NEVER edits OC_EFI/EFI/OC/config.plist (-v & VoodooInput order preserved untouched), AuxKC, macOS SSV,
#     or Linux/rEFInd/Windows partitions.
#   - Creates BOTH APFS backup and FAT32 OC_EFI Ubuntu emergency recovery pack; auto-rolls back on any error.
#   - Emergency boot-arg kill-switches: -phxs0ix_no_choose  -phxs0ix_no_clpc

set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

INIT_CHOOSE_MODE="1"
SET_GPU_RACE=0
case "${1:-}" in
    --arm)
        INIT_CHOOSE_MODE="auto"
        SET_GPU_RACE=1
        ;;
    --stage1|"")
        INIT_CHOOSE_MODE="1"
        SET_GPU_RACE=0
        ;;
    *)
        echo "用法: sudo bash $0 [--stage1|--arm]" >&2
        exit 1
        ;;
esac

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
S0IX_SRC="${REPO_ROOT}/scripts/macos/build-out/phxs0ix/PhxS0ix.kext"
BRINGUP_SRC="${REPO_ROOT}/scripts/macos/build-out/phxs0ix/PhxBringup.kext"
CPPCD_SRC="${REPO_ROOT}/scripts/macos/phxcppcd.sh"
APP_SRC="${REPO_ROOT}/apps/WujieBar/WujieBar.app"

CPPCD_DST="/Users/Shared/gpu/phxcppcd.sh"
APP_DST="/Applications/WujieBar.app"
CHOOSE_CTL="/Users/Shared/gpu/ctl/choose-cpu"
GPUCAP_CTL="/Users/Shared/gpu/ctl/gpu-cap"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="/Users/Shared/gpu/backup-pre-v22_1-b77-${TS}"
LATEST_LINK="/Users/Shared/gpu/backup-pre-v22_1-b77-latest"
OC_DEV="/dev/disk0s2"
OC_MNT=""
NEED_UNMOUNT=0
COMMITTED=0
S0IX_SWAPPED=0
BRINGUP_SWAPPED=0
CPPCD_SWAPPED=0
APP_SWAPPED=0
CTL_SWAPPED=0

cleanup() {
    local rc=$?
    if [[ "$COMMITTED" -eq 0 ]]; then
        echo "WARNING: 安装中断 (rc=${rc})，正在自动回滚所有已修改项..." >&2
        if [[ "$S0IX_SWAPPED" -eq 1 && -n "$OC_MNT" && -d "${BACKUP_DIR}/PhxS0ix.kext" ]]; then
            rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext" 2>/dev/null || true
            ditto "${BACKUP_DIR}/PhxS0ix.kext" "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext" 2>/dev/null || true
        fi
        if [[ "$BRINGUP_SWAPPED" -eq 1 && -n "$OC_MNT" && -d "${BACKUP_DIR}/PhxBringup.kext" ]]; then
            rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext" 2>/dev/null || true
            ditto "${BACKUP_DIR}/PhxBringup.kext" "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext" 2>/dev/null || true
        fi
        if [[ "$CPPCD_SWAPPED" -eq 1 && -f "${BACKUP_DIR}/phxcppcd.sh" ]]; then
            install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxcppcd.sh" "$CPPCD_DST" 2>/dev/null || true
            launchctl kickstart -k system/local.phxcppcd 2>/dev/null || true
        fi
        if [[ "$APP_SWAPPED" -eq 1 && -d "${BACKUP_DIR}/WujieBar.app" ]]; then
            rm -rf "$APP_DST" 2>/dev/null || true
            ditto "${BACKUP_DIR}/WujieBar.app" "$APP_DST" 2>/dev/null || true
        fi
        if [[ "$CTL_SWAPPED" -eq 1 ]]; then
            if [[ -f "${BACKUP_DIR}/choose-cpu" ]]; then
                cp -p "${BACKUP_DIR}/choose-cpu" "$CHOOSE_CTL" 2>/dev/null || true
            else
                rm -f "$CHOOSE_CTL" 2>/dev/null || true
            fi
            if [[ -f "${BACKUP_DIR}/gpu-cap" ]]; then
                cp -p "${BACKUP_DIR}/gpu-cap" "$GPUCAP_CTL" 2>/dev/null || true
            fi
        fi
    fi
    if [[ "$NEED_UNMOUNT" -eq 1 && -n "$OC_MNT" ]]; then
        sync
        diskutil unmount "$OC_DEV" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

echo "=== [1/6] 预检 PhxS0ix v22.1.0 + PhxBringup Build 77 + WujieBar.app + phxcppcd.sh ==="
if [[ ! -f "${S0IX_SRC}/Contents/MacOS/PhxS0ix" ]]; then
    echo "ERROR: 未找到 ${S0IX_SRC}" >&2
    exit 1
fi
file "${S0IX_SRC}/Contents/MacOS/PhxS0ix" | grep -F "Mach-O 64-bit kext bundle x86_64" >/dev/null
codesign --verify --strict "$S0IX_SRC"
S0IX_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${S0IX_SRC}/Contents/Info.plist")"
if [[ "$S0IX_VER" != "22.1."* ]]; then
    echo "ERROR: 预期 PhxS0ix 22.1.x，实际为 ${S0IX_VER}" >&2
    exit 1
fi
S0IX_UUID="$(dwarfdump --uuid "${S0IX_SRC}/Contents/MacOS/PhxS0ix" | awk '{print $2; exit}')"
S0IX_NM="$(nm "${S0IX_SRC}/Contents/MacOS/PhxS0ix")"
for sym in \
    amdPmChooseCPU \
    sysctl__debug_phxs0ix_choose_cpu \
    sysctl__debug_phxs0ix_choose_margin \
    amdPmThreadTellUrgency \
    amdPmActiveRTThreads \
    sysctl__debug_phxs0ix_clpc \
    sysctl__debug_phxs0ix_clpc_stat \
    gClpcProf \
    sysctl__debug_phxs0ix_trace_awake \
    sysctl__debug_phxs0ix_idle_cstate \
    sysctl__debug_phxs0ix_no_rtc_wake \
    gRsmuDcApplied; do
    if ! grep -q "$sym" <<< "$S0IX_NM"; then
        echo "ERROR: PhxS0ix 缺少关键符号 ${sym}" >&2
        exit 1
    fi
done
if ! grep -E " d .*gClpcProf" <<< "$S0IX_NM" >/dev/null; then
    echo "ERROR: gClpcProf 未位于已初始化 __DATA,__data 段" >&2
    exit 1
fi
if [[ -n "$(find "$S0IX_SRC" -name '*.bak*')" ]]; then
    echo "ERROR: ${S0IX_SRC} 内存在 .bak* 残留文件" >&2
    exit 1
fi

if [[ ! -f "${BRINGUP_SRC}/Contents/MacOS/PhxBringup" ]]; then
    echo "ERROR: 未找到 ${BRINGUP_SRC}" >&2
    exit 1
fi
file "${BRINGUP_SRC}/Contents/MacOS/PhxBringup" | grep -F "Mach-O 64-bit kext bundle x86_64" >/dev/null
codesign --verify --strict "$BRINGUP_SRC"
BRINGUP_UUID="$(dwarfdump --uuid "${BRINGUP_SRC}/Contents/MacOS/PhxBringup" | awk '{print $2; exit}')"
BRINGUP_NM="$(nm "${BRINGUP_SRC}/Contents/MacOS/PhxBringup")"
for sym in \
    sysctl__debug_phx_pm_race_idle_cap \
    sysctl__debug_phx_pm_race_burst_subs \
    sysctl__debug_phx_pm_race_fast_ms \
    sysctl__debug_phx_pm_race_boosts \
    sysctl__debug_phx_pm_race_drops \
    sysctl__debug_phx_vcn_serialize \
    sysctl__debug_phx_mmflush_all \
    sysctl__debug_phx_pm_dcn_s0i3; do
    if ! grep -q "$sym" <<< "$BRINGUP_NM"; then
        echo "ERROR: PhxBringup 缺少关键符号 ${sym}" >&2
        exit 1
    fi
done
if [[ -n "$(find "$BRINGUP_SRC" -name '*.bak*')" ]]; then
    echo "ERROR: ${BRINGUP_SRC} 内存在 .bak* 残留文件" >&2
    exit 1
fi

if [[ ! -f "${APP_SRC}/Contents/MacOS/WujieBar" ]]; then
    echo "ERROR: 未找到 ${APP_SRC}" >&2
    exit 1
fi
otool -l "${APP_SRC}/Contents/MacOS/WujieBar" | grep -A4 LC_BUILD_VERSION | grep -q "minos 15.0"
codesign --verify --strict "$APP_SRC"
APP_UUID="$(dwarfdump --uuid "${APP_SRC}/Contents/MacOS/WujieBar" | awk '{print $2; exit}')"

bash -n "$CPPCD_SRC"
grep -q "debug.phxs0ix_trace_awake=0" "$CPPCD_SRC"
grep -q "debug.phx_wake_cmos=0" "$CPPCD_SRC"
grep -q "debug.phx_pm_dcn_s0i3=127" "$CPPCD_SRC"
grep -q "debug.phxs0ix_choose_cpu" "$CPPCD_SRC"
grep -q "debug.phx_pm_race_idle_cap" "$CPPCD_SRC"

echo "  [OK] PhxS0ix    ${S0IX_VER} (UUID=${S0IX_UUID})"
echo "  [OK] PhxBringup Build 77 (UUID=${BRINGUP_UUID})"
echo "  [OK] WujieBar   minos 15.0 (UUID=${APP_UUID})"
echo "  [OK] phxcppcd.sh 语法与全部安全红线预检通过"

echo "=== [2/6] 验证并挂载 OC_EFI (${OC_DEV}) ==="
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
BRINGUP_DST="${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext"
if [[ ! -f "$CFG" || ! -d "$S0IX_DST" || ! -d "$BRINGUP_DST" ]]; then
    echo "ERROR: OC_EFI 缺少 config.plist / PhxS0ix.kext / PhxBringup.kext" >&2
    exit 1
fi

echo "=== [3/6] 完整备份当前 config.plist、旧 Kexts、phxcppcd.sh 与 WujieBar.app ==="
mkdir -p "$BACKUP_DIR"
cp -p "$CFG" "${OC_MNT}/EFI/OC/config.plist.bak-v22_1-b77-${TS}"
cp -p "$CFG" "${BACKUP_DIR}/config.plist"
ditto "$S0IX_DST" "${BACKUP_DIR}/PhxS0ix.kext"
ditto "$BRINGUP_DST" "${BACKUP_DIR}/PhxBringup.kext"
[[ -f "$CPPCD_DST" ]] && cp -p "$CPPCD_DST" "${BACKUP_DIR}/phxcppcd.sh"
[[ -d "$APP_DST" ]] && ditto "$APP_DST" "${BACKUP_DIR}/WujieBar.app"
[[ -f "$CHOOSE_CTL" ]] && cp -p "$CHOOSE_CTL" "${BACKUP_DIR}/choose-cpu"
[[ -f "$GPUCAP_CTL" ]] && cp -p "$GPUCAP_CTL" "${BACKUP_DIR}/gpu-cap"
ln -sfn "$BACKUP_DIR" "$LATEST_LINK"
echo "  APFS 备份: ${BACKUP_DIR}"
echo "  EFI 配置备份: ${OC_MNT}/EFI/OC/config.plist.bak-v22_1-b77-${TS}"

UBU_BAK_DIR="${OC_MNT}/EFI/OC/Kexts-Backup-PreV22_1_B77"
OC_FREE_KB="$(df -k "$OC_MNT" | awk 'NR==2 {print $4}')"
if [[ "${OC_FREE_KB:-0}" -ge 8192 ]]; then
    rm -rf "$UBU_BAK_DIR"
    mkdir -p "$UBU_BAK_DIR"
    cp -p "$CFG" "${UBU_BAK_DIR}/config.plist"
    ditto "$S0IX_DST" "${UBU_BAK_DIR}/PhxS0ix.kext"
    ditto "$BRINGUP_DST" "${UBU_BAK_DIR}/PhxBringup.kext"
    cat > "${UBU_BAK_DIR}/restore_from_ubuntu.sh" <<'EOF'
#!/bin/bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OC_DIR="$(cd "$HERE/.." && pwd)"
rm -rf "$OC_DIR/Kexts/PhxS0ix.kext" "$OC_DIR/Kexts/PhxBringup.kext"
cp -a "$HERE/PhxS0ix.kext" "$OC_DIR/Kexts/PhxS0ix.kext"
cp -a "$HERE/PhxBringup.kext" "$OC_DIR/Kexts/PhxBringup.kext"
sync
echo "Restored pre-v22.1/b77 PhxS0ix.kext + PhxBringup.kext on OC_EFI."
EOF
    chmod 755 "${UBU_BAK_DIR}/restore_from_ubuntu.sh"
    echo "  Ubuntu FAT32 应急恢复包: ${UBU_BAK_DIR} (剩余 ${OC_FREE_KB} KB)"
fi

echo "=== [4/6] 原子替换 OC_EFI PhxS0ix.kext v22.1.0 + PhxBringup.kext Build 77 ==="
TMP_S0IX="${OC_MNT}/EFI/OC/Kexts/.PhxS0ix.kext.new.${TS}"
TMP_BRINGUP="${OC_MNT}/EFI/OC/Kexts/.PhxBringup.kext.new.${TS}"
rm -rf "$TMP_S0IX" "$TMP_BRINGUP"
ditto "$S0IX_SRC" "$TMP_S0IX"
ditto "$BRINGUP_SRC" "$TMP_BRINGUP"
rm -rf "$S0IX_DST"
mv "$TMP_S0IX" "$S0IX_DST"
S0IX_SWAPPED=1
rm -rf "$BRINGUP_DST"
mv "$TMP_BRINGUP" "$BRINGUP_DST"
BRINGUP_SWAPPED=1
codesign --verify --strict "$S0IX_DST"
codesign --verify --strict "$BRINGUP_DST"
sync

echo "=== [5/6] 热更新 phxcppcd.sh 与 ctl 配置 (choose-cpu=${INIT_CHOOSE_MODE}) ==="
TMP_CPPCD="/Users/Shared/gpu/.phxcppcd.sh.new.${TS}"
install -m 0755 -o root -g wheel "$CPPCD_SRC" "$TMP_CPPCD"
mv -f "$TMP_CPPCD" "$CPPCD_DST"
CPPCD_SWAPPED=1

CTL_OWNER="${SUDO_USER:-$(stat -f '%Su' /dev/console 2>/dev/null || echo <user>)}"
[[ -z "$CTL_OWNER" || "$CTL_OWNER" == "root" ]] && CTL_OWNER="<user>"
mkdir -p /Users/Shared/gpu/ctl
TMP_CHOOSE="/Users/Shared/gpu/.choose-cpu.new.${TS}"
printf '%s\n' "$INIT_CHOOSE_MODE" > "$TMP_CHOOSE"
chmod 644 "$TMP_CHOOSE"
chown "${CTL_OWNER}:staff" "$TMP_CHOOSE" 2>/dev/null || true
mv -f "$TMP_CHOOSE" "$CHOOSE_CTL"
if [[ "$SET_GPU_RACE" -eq 1 ]]; then
    TMP_GC="/Users/Shared/gpu/.gpu-cap.new.${TS}"
    printf 'race\n' > "$TMP_GC"
    chmod 644 "$TMP_GC"
    chown "${CTL_OWNER}:staff" "$TMP_GC" 2>/dev/null || true
    mv -f "$TMP_GC" "$GPUCAP_CTL"
fi
CTL_SWAPPED=1
launchctl kickstart -k system/local.phxcppcd

echo "=== [6/6] 热更新 /Applications/WujieBar.app 并重启菜单栏 ==="
pkill -x WujieBar 2>/dev/null || true
TMP_APP="/Applications/.WujieBar.app.new.${TS}"
rm -rf "$TMP_APP"
ditto "$APP_SRC" "$TMP_APP"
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
echo "✅ 联合单次重启包部署完成！"
echo "  - PhxS0ix    ${S0IX_VER} (UUID=${S0IX_UUID}, pmChooseCPU + PhxCLPC)"
echo "  - PhxBringup Build 77    (UUID=${BRINGUP_UUID}, GPU Race-to-Idle DPM)"
echo "  - WujieBar   已热重启    (UUID=${APP_UUID}, 含白苹果调度与外接多屏刷新率)"
echo "  - 备份目录:  ${BACKUP_DIR}"
echo "  - 一键回滚:  sudo bash ${REPO_ROOT}/scripts/macos/rollback_white_mac_sched_v22_1_b77.sh"
echo "  - 初始模式:  ctl/choose-cpu=${INIT_CHOOSE_MODE} (1=安全只读遥测；auto=启用优选核调度)"
echo "  - 下一步:    请手动重启一次，重启后运行验证脚本："
echo "      bash ${REPO_ROOT}/scripts/macos/verify_white_mac_sched_v22_1_b77.sh"
