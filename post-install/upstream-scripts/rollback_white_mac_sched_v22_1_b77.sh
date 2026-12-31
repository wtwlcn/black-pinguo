#!/bin/bash
# rollback_white_mac_sched_v22_1_b77.sh — One-command rollback for PhxS0ix v22.1.0 + PhxBringup Build 77 + WujieBar.
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

BACKUP_DIR="${1:-/Users/Shared/gpu/backup-pre-v22_1-b77-latest}"
if [[ ! -d "$BACKUP_DIR" || ! -d "${BACKUP_DIR}/PhxS0ix.kext" || ! -d "${BACKUP_DIR}/PhxBringup.kext" ]]; then
    echo "ERROR: 未找到有效备份目录: ${BACKUP_DIR}" >&2
    exit 1
fi

OC_DEV="/dev/disk0s2"
VOL_NAME="$(diskutil info "$OC_DEV" | awk -F: '/Volume Name/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
if [[ "$VOL_NAME" != "OC_EFI" ]]; then
    echo "ERROR: ${OC_DEV} 卷标为 '${VOL_NAME}'，并非 OC_EFI，已中止！" >&2
    exit 1
fi

OC_MNT="$(diskutil info "$OC_DEV" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
NEED_UNMOUNT=0
if [[ -z "$OC_MNT" ]]; then
    diskutil mount "$OC_DEV" >/dev/null
    OC_MNT="$(diskutil info "$OC_DEV" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
    NEED_UNMOUNT=1
fi
trap 'if [[ "$NEED_UNMOUNT" -eq 1 && -n "$OC_MNT" ]]; then sync; diskutil unmount "$OC_DEV" >/dev/null 2>&1 || true; fi' EXIT

echo "=== 正在从 ${BACKUP_DIR} 回滚 PhxS0ix + PhxBringup + phxcppcd.sh + WujieBar ==="
for k in PhxS0ix.kext PhxBringup.kext; do
    rm -rf "${OC_MNT}/EFI/OC/Kexts/${k}"
    ditto "${BACKUP_DIR}/${k}" "${OC_MNT}/EFI/OC/Kexts/${k}"
    codesign --verify --strict "${OC_MNT}/EFI/OC/Kexts/${k}"
done
sync

if [[ -f "${BACKUP_DIR}/phxcppcd.sh" ]]; then
    install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxcppcd.sh" /Users/Shared/gpu/phxcppcd.sh
fi
if [[ -f "${BACKUP_DIR}/choose-cpu" ]]; then
    cp -p "${BACKUP_DIR}/choose-cpu" /Users/Shared/gpu/ctl/choose-cpu
else
    rm -f /Users/Shared/gpu/ctl/choose-cpu
fi
if [[ -f "${BACKUP_DIR}/gpu-cap" ]]; then
    cp -p "${BACKUP_DIR}/gpu-cap" /Users/Shared/gpu/ctl/gpu-cap
fi
launchctl kickstart -k system/local.phxcppcd

if [[ -d "${BACKUP_DIR}/WujieBar.app" ]]; then
    pkill -x WujieBar 2>/dev/null || true
    rm -rf /Applications/WujieBar.app
    ditto "${BACKUP_DIR}/WujieBar.app" /Applications/WujieBar.app
    codesign --verify --strict /Applications/WujieBar.app
fi

echo "✅ 回滚完成！重启后恢复旧版 PhxS0ix + PhxBringup。"
