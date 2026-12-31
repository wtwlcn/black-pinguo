#!/bin/bash
# rollback_s0i3_hidpi_hotfix.sh — One-click atomic rollback for install_s0i3_hidpi_hotfix.sh
set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

BACKUP_DIR="${1:-/Users/Shared/gpu/backup-pre-s0i3-hidpi-hotfix-latest}"
if [[ ! -d "${BACKUP_DIR}" ]]; then
    echo "ERROR: 未找到备份目录: ${BACKUP_DIR}" >&2
    exit 1
fi
BACKUP_DIR="$(cd "${BACKUP_DIR}" && pwd)"

AC_DST="/Library/Extensions/PhxAccel.kext"
KINST="/Users/Shared/gpu/kinst.sh"
CPPCD_DST="/Users/Shared/gpu/phxcppcd.sh"
DISP_DST="/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-756e6b6e/DisplayProductID-717"
OC_DEV="/dev/disk0s2"
OC_MNT=""
NEED_UNMOUNT=0

cleanup() {
    if [[ "${NEED_UNMOUNT}" -eq 1 && -n "${OC_MNT}" ]]; then
        sync || true
        diskutil unmount "${OC_DEV}" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

echo "=== 正在从备份回滚: ${BACKUP_DIR} ==="

if [[ -d "${BACKUP_DIR}/PhxS0ix.kext" ]]; then
    VOL_NAME="$(diskutil info "${OC_DEV}" | awk -F: '/Volume Name/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
    if [[ "${VOL_NAME}" == "OC_EFI" ]]; then
        OC_MNT="$(diskutil info "${OC_DEV}" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
        if [[ -z "${OC_MNT}" ]]; then
            diskutil mount "${OC_DEV}" >/dev/null
            OC_MNT="$(diskutil info "${OC_DEV}" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
            NEED_UNMOUNT=1
        fi
        rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
        ditto "${BACKUP_DIR}/PhxS0ix.kext" "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
        codesign --verify --strict "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
        sync
        echo "  [OK] 已恢复 OC_EFI PhxS0ix.kext"
    fi
fi

if [[ -d "${BACKUP_DIR}/PhxAccel.kext" ]]; then
    rm -rf "${AC_DST}"
    ditto "${BACKUP_DIR}/PhxAccel.kext" "${AC_DST}"
    chown -R root:wheel "${AC_DST}"
    codesign --verify --strict "${AC_DST}"
    "${KINST}"
    echo "  [OK] 已恢复 PhxAccel.kext 并重建 AuxKC"
fi

if [[ -f "${BACKUP_DIR}/phxcppcd.sh" ]]; then
    install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxcppcd.sh" "${CPPCD_DST}"
    launchctl kickstart -k system/local.phxcppcd
    echo "  [OK] 已恢复 phxcppcd.sh"
fi

if [[ -f "${BACKUP_DIR}/DisplayProductID-717" ]]; then
    install -m 0644 -o root -g wheel "${BACKUP_DIR}/DisplayProductID-717" "${DISP_DST}"
    echo "  [OK] 已恢复 DisplayProductID-717"
fi

if [[ -f "${BACKUP_DIR}/com.apple.windowserver.plist" ]]; then
    cp -p "${BACKUP_DIR}/com.apple.windowserver.plist" "/Library/Preferences/com.apple.windowserver.plist"
    killall cfprefsd 2>/dev/null || true
    echo "  [OK] 已恢复 com.apple.windowserver.plist"
fi

echo "✅ 回滚完成（请执行 sudo shutdown -r now 恢复旧版内核扩展）。"
