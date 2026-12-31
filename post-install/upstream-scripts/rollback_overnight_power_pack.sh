#!/bin/bash
# rollback_overnight_power_pack.sh — One-click atomic rollback for install_overnight_power_pack.sh
set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

BACKUP_DIR="${1:-/Users/Shared/gpu/backup-pre-overnight-power-latest}"
if [[ ! -d "${BACKUP_DIR}" ]]; then
    echo "ERROR: 未找到备份目录: ${BACKUP_DIR}" >&2
    exit 1
fi
BACKUP_DIR="$(cd "${BACKUP_DIR}" && pwd)"

PHXGPU_DIR="/System/Library/CoreServices/CoreTypes.bundle/Contents/Library/PhxGPU"
AC_DST="/Library/Extensions/PhxAccel.kext"
KINST="/Users/Shared/gpu/kinst.sh"
CPPCD_DST="/Users/Shared/gpu/phxcppcd.sh"
HDMID_DST="/Users/Shared/gpu/hdmi/hdmid.sh"
BOOT_DST="/Users/Shared/gpu/phxboot.sh"
APP_DST="/Applications/WujieBar.app"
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

if [[ -d "${BACKUP_DIR}/PhxBringup.kext" ]]; then
    VOL_NAME="$(diskutil info "${OC_DEV}" | awk -F: '/Volume Name/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
    if [[ "${VOL_NAME}" == "OC_EFI" ]]; then
        OC_MNT="$(diskutil info "${OC_DEV}" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
        if [[ -z "${OC_MNT}" ]]; then
            diskutil mount "${OC_DEV}" >/dev/null
            OC_MNT="$(diskutil info "${OC_DEV}" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
            NEED_UNMOUNT=1
        fi
        rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext"
        ditto "${BACKUP_DIR}/PhxBringup.kext" "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext"
        codesign --verify --strict "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext"
        sync
        echo "  [OK] 已恢复 OC_EFI PhxBringup.kext"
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

if [[ -d "${BACKUP_DIR}/NVMTLDriver.bundle" ]]; then
    TMP_NV="${PHXGPU_DIR}/Native/.NVMTLDriver.bundle.rb.$$"
    rm -rf "${TMP_NV}"
    ditto --noqtn "${BACKUP_DIR}/NVMTLDriver.bundle" "${TMP_NV}"
    chown -R root:wheel "${TMP_NV}"
    codesign --force --sign - "${TMP_NV}" >/dev/null 2>&1
    codesign --verify --strict "${TMP_NV}"
    rm -rf "${PHXGPU_DIR}/Native/NVMTLDriver.bundle"
    mv "${TMP_NV}" "${PHXGPU_DIR}/Native/NVMTLDriver.bundle"
    ln -sfn "${PHXGPU_DIR}/Native/NVMTLDriver.bundle" "/Library/GPUBundles/NVMTLDriver.bundle"
    echo "  [OK] 已恢复 NVMTLDriver.bundle"
fi

if [[ -f "${BACKUP_DIR}/phxcppcd.sh" ]]; then
    install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxcppcd.sh" "${CPPCD_DST}"
    launchctl kickstart -k system/local.phxcppcd
    echo "  [OK] 已恢复 phxcppcd.sh"
fi

if [[ -f "${BACKUP_DIR}/hdmid.sh" ]]; then
    install -m 0755 -o root -g wheel "${BACKUP_DIR}/hdmid.sh" "${HDMID_DST}"
    pkill -f "hdmid.sh dp" 2>/dev/null || true
    launchctl kickstart -k system/local.hdmid
    echo "  [OK] 已恢复 hdmid.sh"
fi

if [[ -f "${BACKUP_DIR}/phxboot.sh" ]]; then
    install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxboot.sh" "${BOOT_DST}"
    echo "  [OK] 已恢复 phxboot.sh"
fi

if [[ -d "${BACKUP_DIR}/WujieBar.app" ]]; then
    CTL_OWNER="${SUDO_USER:-$(stat -f '%Su' /dev/console 2>/dev/null || true)}"
    if [[ -z "${CTL_OWNER}" || "${CTL_OWNER}" == "root" ]]; then
        CTL_OWNER="$(dscl . -list /Users UniqueID 2>/dev/null | awk '$2 == 501 {print $1; exit}')"
    fi
    TARGET_UID="$(id -u "${CTL_OWNER}" 2>/dev/null || echo 501)"
    pkill -x WujieBar 2>/dev/null || true
    rm -rf "${APP_DST}"
    ditto "${BACKUP_DIR}/WujieBar.app" "${APP_DST}"
    sudo -u "${CTL_OWNER}" open -a "${APP_DST}" 2>/dev/null || launchctl asuser "${TARGET_UID}" open -a "${APP_DST}" 2>/dev/null || true
    echo "  [OK] 已恢复 WujieBar.app"
fi

if [[ -f "${BACKUP_DIR}/DisplayProductID-717" ]]; then
    install -m 0644 -o root -g wheel "${BACKUP_DIR}/DisplayProductID-717" "${DISP_DST}"
    echo "  [OK] 已恢复 DisplayProductID-717"
fi

echo "✅ 回滚完成（如需恢复已重启加载的 kext，请再执行 sudo shutdown -r now；commerce 语言设置可按需运行 defaults delete com.apple.commerce AppleLanguages）。"
