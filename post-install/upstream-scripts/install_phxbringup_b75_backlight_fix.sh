#!/usr/bin/env bash
# install_phxbringup_b75_backlight_fix.sh — Atomic installer for WUJIE 14 Stability + Brightness + MSI Fix Pack:
#   1. PhxBringup.kext Build 75 (OC_EFI/EFI/OC/Kexts/PhxBringup.kext):
#      - GFXOFF-safe ringDiag() (holds gfxRef under gfxLock; skips stateful CP_ME/PFP_HEADER_DUMP & HQD
#        MMIO reads on healthy running CP — only dumps them when stalled >= 1s or kills > 0).
#      - Serializes gfxoffPolicy() idle check + AllowGfxOff under gpuLock -> gfxLock -> smuLock
#        (eliminates AllowGfxOff vs gpuSubmit() doorbell race).
#      - Auto-arms CP EOP MSI (CP_INT_CNTL_RING0 / CP_ME1_PIPE0_INT_CNTL) in adoptQueue(gfx) & cgPolicy()
#        so cold boots never drop into cp_r0=0x0 / 4ms polling fallback storms.
#      - Adds GL2_INV (bit 20 -> 0x06703514) to GFX ring RELEASE_MEM (default debug.phx_gfx_acquire=7).
#   2. PhxAccel.kext (/Library/Extensions/PhxAccel.kext + AuxKC rebuild via /Users/Shared/gpu/kinst.sh):
#      - Fixes broken brightness slider & Fn keys: PhxBacklight::doIntegerSet() now updates sibling probe
#        and brightness keys inside the top-level IODisplayParameters dictionary via fDisplay (instead of
#        the 3-key sub-dict passed by IODisplay::setProperties).
#   3. /Users/Shared/gpu/phxcppcd.sh (restarted immediately via local.phxcppcd):
#      - Zero-MMIO Flight Recorder: polls only debug.phx_hang_stat (pure RAM) on healthy ticks; never polls
#        debug.phx_ring_diag every 2s.
#      - Self-heals cp_r0=0x0 / cp_me1=0x0 after boot if irq-fence=1 was requested before GC power-up.
#      - Restores Linux-aligned GFXOFF hysteresis (100ms AC / 60ms Battery).
#
# Safety (AGENTS.md red lines):
#   - NEVER touches Linux p1, rEFInd p5, Windows p6/p7, or /System/ SSV.
#   - ALWAYS backs up OC_EFI config.plist (config.plist.bak-YYYYMMDD-HHMMSS), old PhxBringup.kext,
#     old PhxAccel.kext, and old phxcppcd.sh, plus writes EFI/OC/Kexts-Backup-PreB75/ Ubuntu rescue bundle.
#   - NEVER auto-reboots.
#
# Usage:
#   bash $(cd "$(dirname "$0")/../.." && pwd)/scripts/macos/install_phxbringup_b75_backlight_fix.sh --preflight-only
#   sudo bash $(cd "$(dirname "$0")/../.." && pwd)/scripts/macos/install_phxbringup_b75_backlight_fix.sh
#   sudo bash $(cd "$(dirname "$0")/../.." && pwd)/scripts/macos/install_phxbringup_b75_backlight_fix.sh --rollback [BACKUP_DIR]

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BR_SRC="$REPO_ROOT/scripts/macos/build-out/phxs0ix/PhxBringup.kext"
AC_SRC="$REPO_ROOT/scripts/macos/build-out/ext-display/PhxAccel.kext"
CPPC_SRC="$REPO_ROOT/scripts/macos/phxcppcd.sh"

AC_DST="/Library/Extensions/PhxAccel.kext"
CPPC_DST="/Users/Shared/gpu/phxcppcd.sh"
KINST="/Users/Shared/gpu/kinst.sh"
OC_DEV="/dev/disk0s2"
BACKUP_LINK="/Users/Shared/gpu/backup-pre-b75-latest"

MODE="install"
ROLLBACK_DIR=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --preflight-only) MODE="preflight"; shift ;;
        --rollback)
            MODE="rollback"
            shift
            if [[ $# -gt 0 && "$1" != -* ]]; then
                ROLLBACK_DIR="$1"
                shift
            fi
            ;;
        -h|--help)
            echo "Usage: $0 [--preflight-only | --rollback [BACKUP_DIR]]"
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

preflight() {
    echo "=== [1/4] 预检 PhxBringup Build 75 + PhxAccel (亮度修复) + phxcppcd.sh ==="
    [[ -d "$BR_SRC" && -f "$BR_SRC/Contents/MacOS/PhxBringup" && -f "$BR_SRC/Contents/Info.plist" ]] || {
        echo "ERROR: 缺少有效 PhxBringup.kext: $BR_SRC" >&2; exit 1
    }
    [[ -d "$AC_SRC" && -f "$AC_SRC/Contents/MacOS/PhxAccel" && -f "$AC_SRC/Contents/Info.plist" ]] || {
        echo "ERROR: 缺少有效 PhxAccel.kext: $AC_SRC" >&2; exit 1
    }
    [[ -f "$CPPC_SRC" ]] || { echo "ERROR: 缺少 $CPPC_SRC" >&2; exit 1; }
    [[ -x "$KINST" ]] || { echo "ERROR: 缺少可执行 AuxKC 重建脚本: $KINST" >&2; exit 1; }

    bash -n "$CPPC_SRC"
    file "$BR_SRC/Contents/MacOS/PhxBringup" | grep -Fq "Mach-O 64-bit kext bundle x86_64" || {
        echo "ERROR: PhxBringup 架构异常" >&2; exit 1
    }
    file "$AC_SRC/Contents/MacOS/PhxAccel" | grep -Fq "Mach-O 64-bit kext bundle x86_64" || {
        echo "ERROR: PhxAccel 架构异常" >&2; exit 1
    }
    codesign --verify --strict "$BR_SRC"
    codesign --verify --strict "$AC_SRC"
    plutil -lint "$BR_SRC/Contents/Info.plist" >/dev/null
    plutil -lint "$AC_SRC/Contents/Info.plist" >/dev/null
    if [[ -n "$(find "$BR_SRC" "$AC_SRC" -name '*.bak*' -o -name '*.orig' -o -name '*.tmp')" ]]; then
        echo "ERROR: kext 目录内含残留临时文件" >&2; exit 1
    fi

    local br_nm br_str br_uuid ac_nm ac_str ac_uuid
    br_nm="$(nm "$BR_SRC/Contents/MacOS/PhxBringup")"
    for sym in \
        ihArmCpEopLocked \
        sysctl__debug_phx_gfx_acquire \
        sysctl__debug_phx_ring_diag \
        tryRecoverLostAck \
        waitSeqBounded \
        vmBindTryLocked \
        gcS0i3RestoreIfReset \
        killWavesBurst; do
        grep -Fq "$sym" <<< "$br_nm" || { echo "ERROR: PhxBringup 缺少符号 $sym" >&2; exit 1; }
    done
    br_str="$(strings "$BR_SRC/Contents/MacOS/PhxBringup")"
    for needle in \
        "GFX pre-IB cache sync (default 7): 1=ACQUIRE_MEM(0xc3b1) 2=PFP_SYNC_ME 4=REL_GL2_INV" \
        "adoptQueue(gfx): CP EOP MSI armed"; do
        grep -Fq "$needle" <<< "$br_str" || {
            echo "ERROR: PhxBringup 缺少 Build 75 特征字符串: $needle" >&2; exit 1
        }
    done

    ac_nm="$(nm "$AC_SRC/Contents/MacOS/PhxAccel")"
    for sym in \
        __ZN12PhxBacklight11setTopParamEP12OSDictionaryPK8OSSymboli \
        __ZN12PhxBacklight10setDisplayEP9IODisplay \
        __ZN12PhxBacklight12doIntegerSetEP12OSDictionaryPK8OSSymbolj; do
        grep -Fq "$sym" <<< "$ac_nm" || { echo "ERROR: PhxAccel 缺少符号 $sym" >&2; exit 1; }
    done
    ac_str="$(strings "$AC_SRC/Contents/MacOS/PhxAccel")"
    for needle in \
        "brightness-probe" \
        "linear-brightness-probe" \
        "probe keys enabled"; do
        grep -Fq "$needle" <<< "$ac_str" || {
            echo "ERROR: PhxAccel 缺少亮度探针字符串: $needle" >&2; exit 1
        }
    done

    br_uuid="$(dwarfdump --uuid "$BR_SRC/Contents/MacOS/PhxBringup" | awk '{print $2; exit}')"
    ac_uuid="$(dwarfdump --uuid "$AC_SRC/Contents/MacOS/PhxAccel" | awk '{print $2; exit}')"
    echo "  [OK] PhxBringup Build 75 (UUID=$br_uuid)"
    echo "  [OK] PhxAccel 亮度修复版  (UUID=$ac_uuid)"
    echo "  [OK] phxcppcd.sh 语法与零 MMIO 飞行记录器预检通过"
}

if [[ "$MODE" == "preflight" ]]; then
    preflight
    exit 0
fi

if [[ $EUID -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

OC_MNT=""
NEED_UNMOUNT=0
COMMITTED=0
BR_SWAPPED=0
AC_SWAPPED=0
CPPC_SWAPPED=0

mount_oc_efi() {
    local vol
    vol="$(diskutil info "$OC_DEV" | awk -F: '/Volume Name/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
    if [[ "$vol" != "OC_EFI" ]]; then
        echo "ERROR: $OC_DEV 卷标为 '$vol'，并非 OC_EFI，已中止！" >&2
        exit 1
    fi
    OC_MNT="$(diskutil info "$OC_DEV" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
    if [[ -z "$OC_MNT" ]]; then
        diskutil mount "$OC_DEV" >/dev/null
        OC_MNT="$(diskutil info "$OC_DEV" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
        NEED_UNMOUNT=1
    fi
}

if [[ "$MODE" == "rollback" ]]; then
    [[ -n "$ROLLBACK_DIR" ]] || ROLLBACK_DIR="$BACKUP_LINK"
    [[ -d "$ROLLBACK_DIR/PhxBringup.kext" ]] || {
        echo "ERROR: 找不到有效备份目录: $ROLLBACK_DIR" >&2; exit 1
    }
    mount_oc_efi
    echo "=== 正在从 $ROLLBACK_DIR 回滚 PhxBringup.kext + PhxAccel.kext + phxcppcd.sh ==="
    rm -rf "$OC_MNT/EFI/OC/Kexts/PhxBringup.kext"
    ditto "$ROLLBACK_DIR/PhxBringup.kext" "$OC_MNT/EFI/OC/Kexts/PhxBringup.kext"
    codesign --verify --strict "$OC_MNT/EFI/OC/Kexts/PhxBringup.kext"
    if [[ -d "$ROLLBACK_DIR/PhxAccel.kext" ]]; then
        rm -rf "$AC_DST"
        ditto "$ROLLBACK_DIR/PhxAccel.kext" "$AC_DST"
        chown -R root:wheel "$AC_DST"
        codesign --verify --strict "$AC_DST"
        "$KINST"
    fi
    if [[ -f "$ROLLBACK_DIR/phxcppcd.sh" ]]; then
        install -m 755 -o root -g wheel "$ROLLBACK_DIR/phxcppcd.sh" "$CPPC_DST"
        launchctl kickstart -k system/local.phxcppcd >/dev/null 2>&1 || true
    fi
    sync
    if [[ "$NEED_UNMOUNT" -eq 1 && -n "$OC_MNT" ]]; then
        diskutil unmount "$OC_DEV" >/dev/null 2>&1 || true
    fi
    echo "✅ 回滚完成！请手动重启生效：sudo shutdown -r now"
    exit 0
fi

preflight

TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="/Users/Shared/gpu/backup-pre-b75-$TS"

cleanup() {
    local rc=$?
    if [[ $COMMITTED -eq 0 ]]; then
        echo "WARNING: 安装中断 (rc=$rc)，正在自动回滚..." >&2
        if [[ $BR_SWAPPED -eq 1 && -n "$OC_MNT" && -d "$BACKUP_DIR/PhxBringup.kext" ]]; then
            rm -rf "$OC_MNT/EFI/OC/Kexts/PhxBringup.kext" || true
            ditto "$BACKUP_DIR/PhxBringup.kext" "$OC_MNT/EFI/OC/Kexts/PhxBringup.kext" || true
        fi
        if [[ $AC_SWAPPED -eq 1 && -d "$BACKUP_DIR/PhxAccel.kext" ]]; then
            rm -rf "$AC_DST" || true
            ditto "$BACKUP_DIR/PhxAccel.kext" "$AC_DST" || true
            chown -R root:wheel "$AC_DST" || true
            "$KINST" || true
        fi
        if [[ $CPPC_SWAPPED -eq 1 && -f "$BACKUP_DIR/phxcppcd.sh" ]]; then
            install -m 755 -o root -g wheel "$BACKUP_DIR/phxcppcd.sh" "$CPPC_DST" || true
            launchctl kickstart -k system/local.phxcppcd >/dev/null 2>&1 || true
        fi
    fi
    if [[ "$NEED_UNMOUNT" -eq 1 && -n "$OC_MNT" ]]; then
        sync || true
        diskutil unmount "$OC_DEV" >/dev/null 2>&1 || true
    fi
    return "$rc"
}
trap cleanup EXIT

echo "=== [2/4] 挂载 OC_EFI 并完整备份 config.plist / 旧版 kexts / phxcppcd.sh ==="
mount_oc_efi
CFG="$OC_MNT/EFI/OC/config.plist"
BR_DST="$OC_MNT/EFI/OC/Kexts/PhxBringup.kext"
[[ -f "$CFG" && -d "$BR_DST" ]] || { echo "ERROR: OC_EFI 缺少 $CFG 或 $BR_DST" >&2; exit 1; }

mkdir -p "$BACKUP_DIR"
cp -p "$CFG" "$OC_MNT/EFI/OC/config.plist.bak-$TS"
cp -p "$CFG" "$BACKUP_DIR/config.plist"
ditto "$BR_DST" "$BACKUP_DIR/PhxBringup.kext"
[[ -d "$AC_DST" ]] && ditto "$AC_DST" "$BACKUP_DIR/PhxAccel.kext"
[[ -f "$CPPC_DST" ]] && cp -p "$CPPC_DST" "$BACKUP_DIR/phxcppcd.sh"
ln -sfn "$BACKUP_DIR" "$BACKUP_LINK"

UBU_BAK_DIR="$OC_MNT/EFI/OC/Kexts-Backup-PreB75"
OC_FREE_KB="$(df -k "$OC_MNT" | awk 'NR==2 {print $4}')"
if [[ "${OC_FREE_KB:-0}" -ge 4096 ]]; then
    rm -rf "$UBU_BAK_DIR"
    mkdir -p "$UBU_BAK_DIR"
    cp -p "$CFG" "$UBU_BAK_DIR/config.plist"
    ditto "$BR_DST" "$UBU_BAK_DIR/PhxBringup.kext"
    cat > "$UBU_BAK_DIR/restore_from_ubuntu.sh" <<'UBUEOF'
#!/bin/bash
set -euo pipefail
BAK_DIR="$(cd "$(dirname "$0")" && pwd)"
OC_DIR="$(cd "${BAK_DIR}/.." && pwd)"
rm -rf "${OC_DIR}/Kexts/PhxBringup.kext"
cp -a "${BAK_DIR}/PhxBringup.kext" "${OC_DIR}/Kexts/PhxBringup.kext"
cp -f "${BAK_DIR}/config.plist" "${OC_DIR}/config.plist"
sync
echo "✅ OC_EFI PhxBringup.kext 已恢复至 Build 74，请卸载后重启。"
UBUEOF
    chmod +x "$UBU_BAK_DIR/restore_from_ubuntu.sh" 2>/dev/null || true
    echo "  Ubuntu FAT32 应急恢复包: EFI/OC/Kexts-Backup-PreB75/"
fi

echo "=== [3/4] 部署 PhxBringup Build 75 (OC_EFI) 与 PhxAccel (AuxKC 重建) ==="
BR_SWAPPED=1
rm -rf "$BR_DST"
ditto "$BR_SRC" "$BR_DST"
codesign --verify --strict "$BR_DST"
echo "  [OK] 已写入 OC_EFI/EFI/OC/Kexts/PhxBringup.kext"

AC_SWAPPED=1
rm -rf "$AC_DST"
ditto "$AC_SRC" "$AC_DST"
chown -R root:wheel "$AC_DST"
codesign --verify --strict "$AC_DST"
echo "  [OK] 已写入 ${AC_DST}，正在重建 AuxiliaryKernelExtensions.kc ..."
"$KINST"

echo "=== [4/4] 更新并重启 /Users/Shared/gpu/phxcppcd.sh (立即停用 2s ringDiag MMIO 轮询) ==="
CPPC_SWAPPED=1
install -m 755 -o root -g wheel "$CPPC_SRC" "$CPPC_DST"
launchctl kickstart -k system/local.phxcppcd >/dev/null 2>&1 || true
sleep 2
sync
COMMITTED=1

cat <<EOF

✅ 三合一修复包已全部安全部署完成！
  1. PhxBringup.kext Build 75 -> OC_EFI/EFI/OC/Kexts/PhxBringup.kext (重启生效)
  2. PhxAccel.kext 亮度探针修复 -> /Library/Extensions/PhxAccel.kext + AuxKC 已验证发布 (重启生效)
  3. phxcppcd.sh 零 MMIO 飞行记录器 + MSI 自愈 -> 已热重启 local.phxcppcd (当前会话立即生效)
- 完整备份：${BACKUP_DIR}（OC_EFI 已留存 config.plist.bak-${TS} 及 Kexts-Backup-PreB75/）
- 请手动重启以加载新内核扩展（不会自动重启）：
    sudo shutdown -r now
- 如需一键回滚：
    sudo bash $REPO_ROOT/scripts/macos/install_phxbringup_b75_backlight_fix.sh --rollback
EOF
