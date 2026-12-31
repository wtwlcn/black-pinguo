#!/usr/bin/env bash
# install_phxbringup_b73.sh — Deploy PhxBringup.kext Build 73 (GFX GL2 Stale-IB & Active-Render GFXOFF Fix) to OC_EFI (/dev/disk0s2)
# Improvements over Build 72:
#   1. Permanently fixes the desktop GFX CP PFP permanent wedge (GRBM_STATUS=0xA800302C, GRBM_STATUS2=0x5000000C,
#      CP_STAT=0x80008600, STATUS=0x0) empirically reproduced on live Radeon 780M silicon:
#      - Root cause: MTYPE 4 (GL2-cached) system BOs + RELEASE_MEM (GL2_WB only, no GL2_INV) left previously executed
#        GFX IB cache lines hot in GPU GL2; when 16-slot reused IB BOs (PhxNativeMetal / RADV) wrapped under burst load,
#        CPF/PFP prefetched stale GL2 lines mixed with fresh RAM lines (5/500 & 1/500 hits live, even when the IB itself
#        started with ACQUIRE_MEM), corrupting PM4 packet framing and wedging CP PFP permanently.
#      - Fix: debug.phx_gfx_acquire (default 3) emits GFX11 CPG ACQUIRE_MEM (GCR 0xC3B1: GLI/GLM/GLK/GLV/GL1/GL2 inv+wb)
#        + PACKET3_PFP_SYNC_ME in the GFX ring right before GFX INDIRECT_BUFFER packets (matching upstream PR #32
#        gComputeAcquire=1 on gq[0], zero ENG0_REQ/ACK RLC power-gating trap).
#   2. Fixes active-render GFXOFF/CG thrashing:
#      - Updates atomic gfxLastUse at the end of every gpuSubmit().
#      - Guards gfxoffPolicy() against calling AllowGfxOff while gq[0]/gq[1] has unfinished in-flight work or within
#        the idle delay window (unsigned-underflow safe; S0i3 direct AllowGfxOff untouched).
#   3. Retains all Build 70-72 wins (default debug.phx_gfx_ringflush=0, lock-dropping waits, per-queue HwVmid::lastSeq[3],
#      ENG17 no-VMID0, waitSeqBounded before vmUnmap, lost-ACK recovery, M10A dynamic UMA pools & 8192 PTs).
#
# Safety (AGENTS.md red lines):
#   - ONLY updates OC_EFI/EFI/OC/Kexts/PhxBringup.kext & /Users/Shared/gpu/hdmi/edp-on.sh
#     (NEVER touches config.plist, Linux p1, rEFInd p5, Windows p6/p7, or /System/ SSV).
#   - Backs up OC_EFI config.plist (config.plist.bak-YYYYMMDD-HHMMSS) + old PhxBringup.kext + old edp-on.sh
#     to both /Users/Shared/gpu/backup-pre-b73-* and OC_EFI/EFI/OC/Kexts-Backup-PreB73/ (Ubuntu rescue).
#   - NEVER auto-reboots.
#
# Usage:
#   bash $(cd "$(dirname "$0")/../.." && pwd)/scripts/macos/install_phxbringup_b73.sh --preflight-only
#   sudo bash $(cd "$(dirname "$0")/../.." && pwd)/scripts/macos/install_phxbringup_b73.sh
#   sudo bash $(cd "$(dirname "$0")/../.." && pwd)/scripts/macos/install_phxbringup_b73.sh --rollback [BACKUP_DIR]

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BR_SRC="$REPO_ROOT/scripts/macos/build-out/phxs0ix/PhxBringup.kext"
EDP_SRC="$REPO_ROOT/scripts/macos/ext-display/edp-on.sh"
EDP_DST="/Users/Shared/gpu/hdmi/edp-on.sh"
OC_DEV="/dev/disk0s2"
BACKUP_LINK="/Users/Shared/gpu/backup-pre-b73-latest"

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
    echo "=== [1/3] 预检 PhxBringup.kext Build 73 (GFX GL2 Stale-IB & Active-Render GFXOFF Fix) ==="
    [[ -d "$BR_SRC" && -f "$BR_SRC/Contents/MacOS/PhxBringup" && -f "$BR_SRC/Contents/Info.plist" ]] || {
        echo "ERROR: 缺少有效 kext: $BR_SRC" >&2; exit 1
    }
    [[ -f "$EDP_SRC" ]] || { echo "ERROR: 缺少 $EDP_SRC" >&2; exit 1; }
    bash -n "$EDP_SRC"
    file "$BR_SRC/Contents/MacOS/PhxBringup" | grep -Fq "Mach-O 64-bit kext bundle x86_64" || {
        echo "ERROR: PhxBringup 架构异常" >&2; exit 1
    }
    codesign --verify --strict "$BR_SRC"
    plutil -lint "$BR_SRC/Contents/Info.plist" >/dev/null
    if [[ -n "$(find "$BR_SRC" -name '*.bak*' -o -name '*.orig' -o -name '*.tmp')" ]]; then
        echo "ERROR: $BR_SRC 内含残留临时文件" >&2; exit 1
    fi

    local br_nm br_str br_uuid
    br_nm="$(nm "$BR_SRC/Contents/MacOS/PhxBringup")"
    for sym in \
        sysctl__debug_phx_gfx_acquire \
        tryRecoverLostAck \
        sysctl__debug_phx_uma_budget_mb \
        sysctl__debug_phx_ring_diag \
        waitSeqBounded \
        sysctl__debug_phx_gfx_ringflush \
        vmBindTryLocked \
        gcS0i3RestoreIfReset \
        sysctl__debug_phx_wake_fence_ok \
        sysctl__debug_phx_compute_acquire \
        sysctl__debug_phx_irq_stat \
        sysctl__debug_phx_vm_diag \
        killWavesBurst; do
        grep -Fq "$sym" <<< "$br_nm" || { echo "ERROR: 缺少符号 $sym" >&2; exit 1; }
    done
    br_str="$(strings "$BR_SRC/Contents/MacOS/PhxBringup")"
    for needle in \
        "GFX pre-IB cache sync (default 3): 1=ACQUIRE_MEM(0xc3b1) 2=PFP_SYNC_ME" \
        "ack_recovers=%d" \
        "recovered via lost-ACK pulse" \
        "pfp_hdr=0x%08x me_hdr=0x%08x" \
        "8=ENG0_SEM 16=ctx_only" \
        "wired_cap_hit=" \
        "uma_mb="; do
        grep -Fq "$needle" <<< "$br_str" || {
            echo "ERROR: PhxBringup 缺少 Build 73 诊断字符串: $needle" >&2; exit 1
        }
    done
    br_uuid="$(otool -l "$BR_SRC/Contents/MacOS/PhxBringup" | awk '/uuid /{print $2; exit}')"
    echo "  [OK] PhxBringup Build 73 (UUID=$br_uuid) + edp-on.sh 签名/架构/符号预检全部通过"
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
    echo "=== 正在从 $ROLLBACK_DIR 回滚 PhxBringup.kext ==="
    rm -rf "$OC_MNT/EFI/OC/Kexts/PhxBringup.kext"
    ditto "$ROLLBACK_DIR/PhxBringup.kext" "$OC_MNT/EFI/OC/Kexts/PhxBringup.kext"
    codesign --verify --strict "$OC_MNT/EFI/OC/Kexts/PhxBringup.kext"
    if [[ -f "$ROLLBACK_DIR/edp-on.sh" && -d "$(dirname "$EDP_DST")" ]]; then
        cp -p "$ROLLBACK_DIR/edp-on.sh" "$EDP_DST"
    fi
    sync
    if [[ "$NEED_UNMOUNT" -eq 1 && -n "$OC_MNT" ]]; then
        diskutil unmount "$OC_DEV" >/dev/null 2>&1 || true
    fi
    echo "✅ 回滚完成！请重启生效：sudo shutdown -r now"
    exit 0
fi

preflight

TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="/Users/Shared/gpu/backup-pre-b73-$TS"

cleanup() {
    local rc=$?
    if [[ $COMMITTED -eq 0 ]]; then
        echo "WARNING: 安装中断 (rc=$rc)，正在自动回滚..." >&2
        if [[ $BR_SWAPPED -eq 1 && -n "$OC_MNT" && -d "$BACKUP_DIR/PhxBringup.kext" ]]; then
            rm -rf "$OC_MNT/EFI/OC/Kexts/PhxBringup.kext" || true
            ditto "$BACKUP_DIR/PhxBringup.kext" "$OC_MNT/EFI/OC/Kexts/PhxBringup.kext" || true
        fi
    fi
    if [[ "$NEED_UNMOUNT" -eq 1 && -n "$OC_MNT" ]]; then
        sync || true
        diskutil unmount "$OC_DEV" >/dev/null 2>&1 || true
    fi
    return "$rc"
}
trap cleanup EXIT

echo "=== [2/3] 挂载 OC_EFI 并备份 config.plist、旧版 PhxBringup.kext 与 edp-on.sh ==="
mount_oc_efi
CFG="$OC_MNT/EFI/OC/config.plist"
BR_DST="$OC_MNT/EFI/OC/Kexts/PhxBringup.kext"
[[ -f "$CFG" && -d "$BR_DST" ]] || { echo "ERROR: OC_EFI 缺少 $CFG 或 $BR_DST" >&2; exit 1; }

mkdir -p "$BACKUP_DIR"
cp -p "$CFG" "$OC_MNT/EFI/OC/config.plist.bak-$TS"
cp -p "$CFG" "$BACKUP_DIR/config.plist"
ditto "$BR_DST" "$BACKUP_DIR/PhxBringup.kext"
if [[ -f "$EDP_DST" ]]; then
    cp -p "$EDP_DST" "$BACKUP_DIR/edp-on.sh"
fi
ln -sfn "$BACKUP_DIR" "$BACKUP_LINK"

UBU_BAK_DIR="$OC_MNT/EFI/OC/Kexts-Backup-PreB73"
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
echo "✅ OC_EFI PhxBringup.kext 已恢复至 Build 72，请卸载后重启。"
UBUEOF
    chmod +x "$UBU_BAK_DIR/restore_from_ubuntu.sh" 2>/dev/null || true
    echo "  Ubuntu FAT32 应急恢复包: EFI/OC/Kexts-Backup-PreB73/"
fi

echo "=== [3/3] 部署 PhxBringup.kext Build 73 至 OC_EFI ==="
BR_SWAPPED=1
rm -rf "$BR_DST"
ditto "$BR_SRC" "$BR_DST"
codesign --verify --strict "$BR_DST"
if [[ -d "$(dirname "$EDP_DST")" ]]; then
    install -m 755 -o root -g wheel "$EDP_SRC" "$EDP_DST"
    echo "  [OK] 已同步 $EDP_DST"
fi
sync
COMMITTED=1

cat <<EOF

✅ PhxBringup.kext Build 73 (GFX GL2 Stale-IB & Active-Render GFXOFF Fix) 已部署到 OC_EFI！
- 默认启用 debug.phx_gfx_acquire=3（GFX ring pre-IB ACQUIRE_MEM 0xC3B1 + PFP_SYNC_ME）与渲染中 GFXOFF 防抖动保护
- 备份目录：$BACKUP_DIR
- 请手动重启以加载 Build 73（不会自动重启）：sudo shutdown -r now
- 如需一键回滚：sudo bash $REPO_ROOT/scripts/macos/install_phxbringup_b73.sh --rollback
EOF
