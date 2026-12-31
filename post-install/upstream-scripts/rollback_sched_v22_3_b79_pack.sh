#!/bin/bash
# rollback_sched_v22_3_b79_pack.sh — One-command rollback for install_sched_v22_3_b79_pack.sh
set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

BACKUP_DIR="${1:-/Users/Shared/gpu/backup-pre-sched-v22_3-b79-latest}"
[[ -d "${BACKUP_DIR}" ]] || { echo "ERROR: 找不到备份目录 ${BACKUP_DIR}" >&2; exit 1; }

OC_DEV="/dev/disk0s2"
OC_MNT="$(diskutil info "${OC_DEV}" | awk -F': +' '/Mount Point/{print $2}')"
NEED_UNMOUNT=0
if [[ -z "${OC_MNT}" ]]; then
    diskutil mount "${OC_DEV}" >/dev/null
    NEED_UNMOUNT=1
    OC_MNT="$(diskutil info "${OC_DEV}" | awk -F': +' '/Mount Point/{print $2}')"
fi
cleanup() {
    if [[ "${NEED_UNMOUNT}" -eq 1 && -n "${OC_MNT}" ]]; then
        sync || true
        diskutil unmount "${OC_DEV}" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

if [[ -d "${BACKUP_DIR}/PhxS0ix.kext" ]]; then
    rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
    ditto "${BACKUP_DIR}/PhxS0ix.kext" "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
fi
if [[ -d "${BACKUP_DIR}/PhxBringup.kext" ]]; then
    rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext"
    ditto "${BACKUP_DIR}/PhxBringup.kext" "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext"
fi
if [[ -f "${BACKUP_DIR}/hdmid.sh" ]]; then
    install -m 0755 -o root -g wheel "${BACKUP_DIR}/hdmid.sh" /Users/Shared/gpu/hdmi/hdmid.sh
fi
if [[ -f "${BACKUP_DIR}/hdmid_wait" ]]; then
    install -m 0755 -o root -g wheel "${BACKUP_DIR}/hdmid_wait" /Users/Shared/gpu/hdmi/hdmid_wait
else
    rm -f /Users/Shared/gpu/hdmi/hdmid_wait
fi
launchctl kickstart -k system/local.hdmid >/dev/null 2>&1 || true

if [[ -f "${BACKUP_DIR}/phxcppcd.sh" ]]; then
    install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxcppcd.sh" /Users/Shared/gpu/phxcppcd.sh
fi
if [[ -f "${BACKUP_DIR}/ax200-aspm" ]]; then
    cp "${BACKUP_DIR}/ax200-aspm" /Users/Shared/gpu/ctl/ax200-aspm
fi
launchctl kickstart -k system/local.phxcppcd >/dev/null 2>&1 || true

sync
echo "OK: 已完整回滚至 ${BACKUP_DIR}；重启后内核恢复原版本。"
