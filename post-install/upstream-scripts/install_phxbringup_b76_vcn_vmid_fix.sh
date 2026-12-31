#!/usr/bin/env bash
# install_phxbringup_b76_vcn_vmid_fix.sh — Atomic installer for WUJIE 14 VCN 4.0.2 MMHUB VMID Isolation Pack:
#   1. PhxBringup.kext Build 76 (OC_EFI/EFI/OC/Kexts/PhxBringup.kext, takes effect after reboot):
#      - Dedicated MMHUB VMID allocator (VMIDs 1..15, matching Linux gmc_v11_0_sw_init), completely
#        decoupled from GFXHUB VMIDs 8..15: Metal/WindowServer/app VMID thrashing NEVER evicts,
#        flushes, or reprograms a live VCN session's MMHUB VMID, and VCN VMID binds no longer wake GFXOFF.
#      - Idle-ring eviction guard: if >15 concurrent VCN contexts ever trigger MMHUB eviction, waits
#        until VCN0 ring is 100% idle (head==tail && RPTR==WPTR) before reassigning an MMHUB VMID.
#      - VCN unified-ring VMID-switch serialization (debug.phx_vcn_serialize=1 default: drains prior
#        in-flight IB before submitting a DIFFERENT MMHUB VMID; zero penalty on single-stream decode).
#      - Extended debug.phx_vmwalk (1..7 / 101..115 for MMHUB, 8..15 for GFXHUB) and mmvm_stat
#        binds/evicts/serwaits telemetry.
#   2. PhxVADriver.bundle + AMDRadeonVADriver2.bundle + PhxAV1VideoDecoder.bundle (hot-swapped immediately):
#      - 256 KiB unmapped VA guard gap between adjacent VCN BOs (eliminates dpb_bo_end == target_bo alias).
#      - HEVC fixes: highestTid=0xff, isNonRef=!curr_is_ref, CRA valid-slot preservation, SPS log2_ctb hw_ctx_size.
#
# Safety (AGENTS.md red lines):
#   - NEVER touches Linux p1, rEFInd p5, Windows p6/p7, or /System/ SSV.
#   - ALWAYS backs up OC_EFI config.plist (config.plist.bak-YYYYMMDD-HHMMSS), old PhxBringup.kext,
#     and old VCN bundles, plus writes EFI/OC/Kexts-Backup-PreB76/ Ubuntu rescue bundle.
#   - NEVER auto-reboots.
#
# Usage:
#   bash scripts/macos/install_phxbringup_b76_vcn_vmid_fix.sh --preflight-only
#   sudo bash scripts/macos/install_phxbringup_b76_vcn_vmid_fix.sh
#   sudo bash scripts/macos/install_phxbringup_b76_vcn_vmid_fix.sh --rollback [BACKUP_DIR]

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BR_SRC="${REPO_ROOT}/scripts/macos/build-out/phxs0ix/PhxBringup.kext"
PHXVA_SRC="${REPO_ROOT}/scripts/macos/build-out/phxva"
PHXGPU_DIR="/System/Library/CoreServices/CoreTypes.bundle/Contents/Library/PhxGPU"
VPLUG_DIR="${PHXGPU_DIR}/VideoPlugIns"
OC_DEV="/dev/disk0s2"
BACKUP_LINK="/Users/Shared/gpu/backup-pre-b76-latest"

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

atomic_install_bundle() {
    local src="$1" dst="$2" link_path="$3"
    local parent base stage old
    parent="$(dirname "$dst")"
    base="$(basename "$dst")"
    mkdir -p "$parent"
    stage="${parent}/.${base}.new.$$"
    old="${parent}/.${base}.old.$$"
    rm -rf "$stage" "$old"
    ditto --noqtn "$src" "$stage"
    chown -R root:wheel "$stage"
    codesign --force --sign - "$stage" >/dev/null
    codesign --verify --strict "$stage"
    if [[ -e "$dst" ]]; then
        mv "$dst" "$old"
    fi
    mv "$stage" "$dst"
    rm -rf "$old"
    if [[ -n "$link_path" ]]; then
        mkdir -p "$(dirname "$link_path")"
        if [[ -L "$link_path" || ! -e "$link_path" ]]; then
            local tmp_link="${link_path}.tmp.$$"
            rm -f "$tmp_link"
            ln -s "$dst" "$tmp_link"
            mv -fh "$tmp_link" "$link_path"
        fi
    fi
}

preflight() {
    echo "=== [1/4] 预检 PhxBringup Build 76 (独立 MMHUB VMID 1..15) + VCN 硬解包 ==="
    [[ -d "$BR_SRC" && -f "${BR_SRC}/Contents/MacOS/PhxBringup" && -f "${BR_SRC}/Contents/Info.plist" ]] || {
        echo "ERROR: 缺少有效 PhxBringup.kext: ${BR_SRC}" >&2; exit 1
    }
    file "${BR_SRC}/Contents/MacOS/PhxBringup" | grep -Fq "Mach-O 64-bit kext bundle x86_64" || {
        echo "ERROR: PhxBringup 架构异常" >&2; exit 1
    }
    codesign --verify --strict "$BR_SRC"
    plutil -lint "${BR_SRC}/Contents/Info.plist" >/dev/null
    if [[ -n "$(find "$BR_SRC" -name '*.bak*' -o -name '*.orig' -o -name '*.tmp')" ]]; then
        echo "ERROR: PhxBringup.kext 目录内含残留临时文件" >&2; exit 1
    fi

    local br_nm br_str br_uuid
    br_nm="$(nm "${BR_SRC}/Contents/MacOS/PhxBringup")"
    for sym in \
        mmBindTryLocked \
        sysctl__debug_phx_vcn_serialize \
        vmBindTryLocked \
        vcnForget \
        ihArmCpEopLocked \
        gcS0i3RestoreIfReset \
        killWavesBurst; do
        grep -Fq "$sym" <<< "$br_nm" || { echo "ERROR: PhxBringup Build 76 缺少符号 ${sym}" >&2; exit 1; }
    done
    br_str="$(strings "${BR_SRC}/Contents/MacOS/PhxBringup")"
    for needle in \
        "MMHUB VM on (dedicated VMIDs 1..15, bad 0x%x)" \
        "VCN unified-ring VMID serialization"; do
        grep -Fq "$needle" <<< "$br_str" || {
            echo "ERROR: PhxBringup 缺少 Build 76 特征字符串: ${needle}" >&2; exit 1
        }
    done
    br_uuid="$(dwarfdump --uuid "${BR_SRC}/Contents/MacOS/PhxBringup" | awk '{print $2; exit}')"
    echo "  [OK] PhxBringup Build 76 (UUID=${br_uuid})"

    local b bin minos buuid
    for b in PhxVADriver.bundle AMDRadeonVADriver2.bundle PhxAV1VideoDecoder.bundle; do
        bin="${PHXVA_SRC}/${b}/Contents/MacOS/${b%.bundle}"
        [[ -f "$bin" ]] || { echo "ERROR: 缺少 ${bin}" >&2; exit 1; }
        codesign --verify --strict "${PHXVA_SRC}/${b}"
        minos="$(otool -l "$bin" | awk '/LC_BUILD_VERSION/{f=1} f && /minos/{print $2; exit}')"
        [[ "$minos" == "15.0" ]] || { echo "ERROR: ${b} minos=${minos} (期望 15.0)" >&2; exit 1; }
        buuid="$(dwarfdump --uuid "$bin" | awk '{print $2; exit}')"
        echo "  [OK] ${b} (UUID=${buuid}, minos 15.0)"
    done
}

if [[ "$MODE" == "preflight" ]]; then
    preflight
    exit 0
fi

if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

OC_MNT=""
NEED_UNMOUNT=0
COMMITTED=0
BR_SWAPPED=0
VA_SWAPPED=0

mount_oc_efi() {
    local vol
    vol="$(diskutil info "$OC_DEV" | awk -F: '/Volume Name/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
    if [[ "$vol" != "OC_EFI" ]]; then
        echo "ERROR: ${OC_DEV} 卷标为 '${vol}'，并非 OC_EFI，已中止！" >&2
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
    [[ -d "${ROLLBACK_DIR}/PhxBringup.kext" ]] || {
        echo "ERROR: 找不到有效备份目录: ${ROLLBACK_DIR}" >&2; exit 1
    }
    mount_oc_efi
    echo "=== 正在从 ${ROLLBACK_DIR} 回滚 PhxBringup.kext 与 VCN 硬解包 ==="
    rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext"
    ditto "${ROLLBACK_DIR}/PhxBringup.kext" "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext"
    codesign --verify --strict "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext"
    for b in PhxVADriver.bundle AMDRadeonVADriver2.bundle; do
        [[ -d "${ROLLBACK_DIR}/${b}" ]] && atomic_install_bundle "${ROLLBACK_DIR}/${b}" "${PHXGPU_DIR}/${b}" "/Library/GPUBundles/${b}"
    done
    [[ -d "${ROLLBACK_DIR}/PhxAV1VideoDecoder.bundle" ]] && \
        atomic_install_bundle "${ROLLBACK_DIR}/PhxAV1VideoDecoder.bundle" "${VPLUG_DIR}/PhxAV1VideoDecoder.bundle" "/Library/Video/Plug-Ins/PhxAV1VideoDecoder.bundle"
    killall -9 VTDecoderXPCService VTEncoderXPCService com.apple.WebKit.GPU 2>/dev/null || true
    sync
    if [[ "$NEED_UNMOUNT" -eq 1 && -n "$OC_MNT" ]]; then
        diskutil unmount "$OC_DEV" >/dev/null 2>&1 || true
    fi
    echo "✅ 回滚完成！请手动重启恢复 Build 75：sudo shutdown -r now"
    exit 0
fi

preflight

TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="/Users/Shared/gpu/backup-pre-b76-${TS}"

cleanup() {
    local rc=$?
    if [[ "$COMMITTED" -eq 0 ]]; then
        echo "WARNING: 安装中断 (rc=${rc})，正在自动回滚..." >&2
        if [[ "$BR_SWAPPED" -eq 1 && -n "$OC_MNT" && -d "${BACKUP_DIR}/PhxBringup.kext" ]]; then
            rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext" || true
            ditto "${BACKUP_DIR}/PhxBringup.kext" "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext" || true
        fi
        if [[ "$VA_SWAPPED" -eq 1 ]]; then
            for b in PhxVADriver.bundle AMDRadeonVADriver2.bundle; do
                [[ -d "${BACKUP_DIR}/${b}" ]] && atomic_install_bundle "${BACKUP_DIR}/${b}" "${PHXGPU_DIR}/${b}" "/Library/GPUBundles/${b}" || true
            done
            [[ -d "${BACKUP_DIR}/PhxAV1VideoDecoder.bundle" ]] && \
                atomic_install_bundle "${BACKUP_DIR}/PhxAV1VideoDecoder.bundle" "${VPLUG_DIR}/PhxAV1VideoDecoder.bundle" "/Library/Video/Plug-Ins/PhxAV1VideoDecoder.bundle" || true
        fi
    fi
    if [[ "$NEED_UNMOUNT" -eq 1 && -n "$OC_MNT" ]]; then
        sync || true
        diskutil unmount "$OC_DEV" >/dev/null 2>&1 || true
    fi
    return "$rc"
}
trap cleanup EXIT

echo "=== [2/4] 挂载 OC_EFI 并完整备份 config.plist / 旧版 PhxBringup.kext / 旧版 VCN 包 ==="
mount_oc_efi
CFG="${OC_MNT}/EFI/OC/config.plist"
BR_DST="${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext"
[[ -f "$CFG" && -d "$BR_DST" ]] || { echo "ERROR: OC_EFI 缺少 ${CFG} 或 ${BR_DST}" >&2; exit 1; }

mkdir -p "$BACKUP_DIR"
cp -p "$CFG" "${OC_MNT}/EFI/OC/config.plist.bak-${TS}"
cp -p "$CFG" "${BACKUP_DIR}/config.plist"
ditto "$BR_DST" "${BACKUP_DIR}/PhxBringup.kext"
for b in PhxVADriver.bundle AMDRadeonVADriver2.bundle; do
    [[ -d "${PHXGPU_DIR}/${b}" ]] && ditto --noqtn "${PHXGPU_DIR}/${b}" "${BACKUP_DIR}/${b}"
done
[[ -d "${VPLUG_DIR}/PhxAV1VideoDecoder.bundle" ]] && \
    ditto --noqtn "${VPLUG_DIR}/PhxAV1VideoDecoder.bundle" "${BACKUP_DIR}/PhxAV1VideoDecoder.bundle"
ln -sfn "$BACKUP_DIR" "$BACKUP_LINK"

UBU_BAK_DIR="${OC_MNT}/EFI/OC/Kexts-Backup-PreB76"
OC_FREE_KB="$(df -k "$OC_MNT" | awk 'NR==2 {print $4}')"
if [[ "${OC_FREE_KB:-0}" -ge 4096 ]]; then
    rm -rf "$UBU_BAK_DIR"
    mkdir -p "$UBU_BAK_DIR"
    cp -p "$CFG" "${UBU_BAK_DIR}/config.plist"
    ditto "$BR_DST" "${UBU_BAK_DIR}/PhxBringup.kext"
    cat > "${UBU_BAK_DIR}/restore_from_ubuntu.sh" <<'UBUEOF'
#!/bin/bash
set -euo pipefail
BAK_DIR="$(cd "$(dirname "$0")" && pwd)"
OC_DIR="$(cd "${BAK_DIR}/.." && pwd)"
rm -rf "${OC_DIR}/Kexts/PhxBringup.kext"
cp -a "${BAK_DIR}/PhxBringup.kext" "${OC_DIR}/Kexts/PhxBringup.kext"
cp -f "${BAK_DIR}/config.plist" "${OC_DIR}/config.plist"
sync
echo "✅ OC_EFI PhxBringup.kext 已恢复至 Build 75，请卸载后重启。"
UBUEOF
    chmod +x "${UBU_BAK_DIR}/restore_from_ubuntu.sh" 2>/dev/null || true
    echo "  Ubuntu FAT32 应急恢复包: EFI/OC/Kexts-Backup-PreB76/"
fi

echo "=== [3/4] 部署 PhxBringup Build 76 到 OC_EFI ==="
BR_SWAPPED=1
rm -rf "$BR_DST"
ditto "$BR_SRC" "$BR_DST"
codesign --verify --strict "$BR_DST"
echo "  [OK] 已写入 OC_EFI/EFI/OC/Kexts/PhxBringup.kext (Build 76)"

echo "=== [4/4] 原子热更新 VCN 硬解包 (PhxVADriver / AMDRadeonVADriver2 / PhxAV1VideoDecoder) ==="
VA_SWAPPED=1
for b in PhxVADriver.bundle AMDRadeonVADriver2.bundle; do
    atomic_install_bundle "${PHXVA_SRC}/${b}" "${PHXGPU_DIR}/${b}" "/Library/GPUBundles/${b}"
    echo "  [OK] 已热更新 ${PHXGPU_DIR}/${b}"
done
atomic_install_bundle "${PHXVA_SRC}/PhxAV1VideoDecoder.bundle" \
    "${VPLUG_DIR}/PhxAV1VideoDecoder.bundle" \
    "/Library/Video/Plug-Ins/PhxAV1VideoDecoder.bundle"
echo "  [OK] 已热更新 ${VPLUG_DIR}/PhxAV1VideoDecoder.bundle"
killall -9 VTDecoderXPCService VTEncoderXPCService com.apple.WebKit.GPU 2>/dev/null || true
sync
COMMITTED=1

cat <<EOF

✅ PhxBringup Build 76 (独立 MMHUB VMID 1..15) + VCN 硬解加固包已安全部署完成！
  1. PhxBringup.kext Build 76 -> OC_EFI/EFI/OC/Kexts/PhxBringup.kext (需重启生效)
  2. PhxVADriver / AMDRadeonVADriver2 / PhxAV1VideoDecoder -> 已原子热更新 (当前会话立即生效)
- 完整备份：${BACKUP_DIR}（OC_EFI 已留存 config.plist.bak-${TS} 及 Kexts-Backup-PreB76/）
- 请手动重启以加载 Build 76 内核扩展（脚本不会自动重启）：
    sudo shutdown -r now
- 重启后请运行一键实机压测验收（8 路 Metal VMID 颠簸 + 并发 4K10 HEVC 解码 + 1080p H.264 编码）：
    bash ${REPO_ROOT}/scripts/macos/verify_vcn_b76_vmid_isolation.sh
- 如需一键回滚：
    sudo bash ${REPO_ROOT}/scripts/macos/install_phxbringup_b76_vcn_vmid_fix.sh --rollback
EOF
