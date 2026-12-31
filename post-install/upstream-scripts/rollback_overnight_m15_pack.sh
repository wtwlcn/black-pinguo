#!/bin/bash
# rollback_overnight_m15_pack.sh — One-click atomic rollback for install_overnight_m15_pack.sh
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

BACKUP_DIR="${1:-/Users/Shared/gpu/backup-pre-overnight-m15-latest}"
if [[ ! -d "$BACKUP_DIR" ]]; then
    echo "ERROR: 未找到备份目录: ${BACKUP_DIR}" >&2
    exit 1
fi
BACKUP_DIR="$(cd "$BACKUP_DIR" && pwd)"

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PHXGPU_DIR="/System/Library/CoreServices/CoreTypes.bundle/Contents/Library/PhxGPU"
VPLUG_DIR="${PHXGPU_DIR}/VideoPlugIns"
CPPCD_DST="/Users/Shared/gpu/phxcppcd.sh"
APP_DST="/Applications/WujieBar.app"
OC_DEV="/dev/disk0s2"
OC_MNT=""
NEED_UNMOUNT=0

cleanup() {
    if [[ "$NEED_UNMOUNT" -eq 1 && -n "$OC_MNT" ]]; then
        sync
        diskutil unmount "$OC_DEV" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

echo "=== 从备份回滚: ${BACKUP_DIR} ==="

if [[ -d "${BACKUP_DIR}/PhxS0ix.kext" ]]; then
    VOL_NAME="$(diskutil info "$OC_DEV" | awk -F: '/Volume Name/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
    if [[ "$VOL_NAME" == "OC_EFI" ]]; then
        OC_MNT="$(diskutil info "$OC_DEV" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
        if [[ -z "$OC_MNT" ]]; then
            diskutil mount "$OC_DEV" >/dev/null
            OC_MNT="$(diskutil info "$OC_DEV" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
            NEED_UNMOUNT=1
        fi
        rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
        ditto "${BACKUP_DIR}/PhxS0ix.kext" "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
        sync
        echo "  [OK] 已恢复 OC_EFI PhxS0ix.kext"
    fi
fi

if [[ -d "${BACKUP_DIR}/NVMTLDriver.bundle" ]]; then
    TMP_NV="${PHXGPU_DIR}/Native/.NVMTLDriver.bundle.rb.$$"
    rm -rf "$TMP_NV"
    ditto --noqtn "${BACKUP_DIR}/NVMTLDriver.bundle" "$TMP_NV"
    chown -R root:wheel "$TMP_NV"
    codesign --force --sign - "$TMP_NV" >/dev/null 2>&1
    codesign --verify --strict "$TMP_NV"
    rm -rf "${PHXGPU_DIR}/Native/NVMTLDriver.bundle"
    mv "$TMP_NV" "${PHXGPU_DIR}/Native/NVMTLDriver.bundle"
    ln -sfn "${PHXGPU_DIR}/Native/NVMTLDriver.bundle" "/Library/GPUBundles/NVMTLDriver.bundle"
    echo "  [OK] 已恢复 NVMTLDriver.bundle"
fi

for b in PhxVADriver.bundle AMDRadeonVADriver2.bundle; do
    if [[ -d "${BACKUP_DIR}/${b}" ]]; then
        rm -rf "${PHXGPU_DIR}/${b}"
        ditto "${BACKUP_DIR}/${b}" "${PHXGPU_DIR}/${b}"
        ln -sfn "${PHXGPU_DIR}/${b}" "/Library/GPUBundles/${b}"
    fi
done
if [[ -d "${BACKUP_DIR}/PhxAV1VideoDecoder.bundle" ]]; then
    rm -rf "${VPLUG_DIR}/PhxAV1VideoDecoder.bundle"
    ditto "${BACKUP_DIR}/PhxAV1VideoDecoder.bundle" "${VPLUG_DIR}/PhxAV1VideoDecoder.bundle"
    ln -sfn "${VPLUG_DIR}/PhxAV1VideoDecoder.bundle" "/Library/Video/Plug-Ins/PhxAV1VideoDecoder.bundle"
fi
if [[ -d "${BACKUP_DIR}/PhxAV1VideoEncoder.bundle" ]]; then
    rm -rf "${VPLUG_DIR}/PhxAV1VideoEncoder.bundle"
    ditto "${BACKUP_DIR}/PhxAV1VideoEncoder.bundle" "${VPLUG_DIR}/PhxAV1VideoEncoder.bundle"
    ln -sfn "${VPLUG_DIR}/PhxAV1VideoEncoder.bundle" "/Library/Video/Plug-Ins/PhxAV1VideoEncoder.bundle"
else
    rm -rf "${VPLUG_DIR}/PhxAV1VideoEncoder.bundle" "/Library/Video/Plug-Ins/PhxAV1VideoEncoder.bundle"
fi
killall VTDecoderXPCService VTEncoderXPCService 2>/dev/null || true
echo "  [OK] 已恢复 VCN 插件"

if [[ -f "${BACKUP_DIR}/phxcppcd.sh" ]]; then
    install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxcppcd.sh" "$CPPCD_DST"
    launchctl kickstart -k system/local.phxcppcd
    echo "  [OK] 已恢复 phxcppcd.sh"
fi

if [[ -d "${BACKUP_DIR}/WujieBar.app" ]]; then
    CTL_OWNER="${SUDO_USER:-$(stat -f '%Su' /dev/console 2>/dev/null || echo <user>)}"
    [[ -z "$CTL_OWNER" || "$CTL_OWNER" == "root" ]] && CTL_OWNER="<user>"
    pkill -x WujieBar 2>/dev/null || true
    rm -rf "$APP_DST"
    ditto "${BACKUP_DIR}/WujieBar.app" "$APP_DST"
    TARGET_UID="$(id -u "$CTL_OWNER" 2>/dev/null || echo 501)"
    sudo -u "$CTL_OWNER" open -a "$APP_DST" 2>/dev/null || launchctl asuser "$TARGET_UID" open -a "$APP_DST" 2>/dev/null || true
    echo "  [OK] 已恢复 WujieBar.app"
fi

echo "✅ 回滚完成（如已重启进 v22.2.0，请再重启一次恢复旧版 PhxS0ix.kext）。"
