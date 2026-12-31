#!/bin/bash
# rollback_v64_b80_v22_4_pack.sh — One-command rollback for install_v64_b80_v22_4_pack.sh
set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

BACKUP_DIR="${1:-/Users/Shared/gpu/backup-pre-v64-b80-v22_4-latest}"
[[ -d "${BACKUP_DIR}" ]] || { echo "ERROR: 找不到备份目录 ${BACKUP_DIR}" >&2; exit 1; }

PHXGPU_DIR="/System/Library/CoreServices/CoreTypes.bundle/Contents/Library/PhxGPU"
AC_DST="/Library/Extensions/PhxAccel.kext"
KINST="/Users/Shared/gpu/kinst.sh"
APP_DST="/Applications/WujieBar.app"
TS="$(date +%Y%m%d-%H%M%S)"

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

if [[ -d "${BACKUP_DIR}/PhxS0ix.kext" || -d "${BACKUP_DIR}/PhxBringup.kext" ]]; then
    OC_MNT="$(diskutil info "${OC_DEV}" | awk -F': +' '/Mount Point/{print $2}')"
    if [[ -z "${OC_MNT}" ]]; then
        diskutil mount "${OC_DEV}" >/dev/null
        NEED_UNMOUNT=1
        OC_MNT="$(diskutil info "${OC_DEV}" | awk -F': +' '/Mount Point/{print $2}')"
    fi
    if [[ -d "${BACKUP_DIR}/PhxS0ix.kext" ]]; then
        rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
        ditto "${BACKUP_DIR}/PhxS0ix.kext" "${OC_MNT}/EFI/OC/Kexts/PhxS0ix.kext"
    fi
    if [[ -d "${BACKUP_DIR}/PhxBringup.kext" ]]; then
        rm -rf "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext"
        ditto "${BACKUP_DIR}/PhxBringup.kext" "${OC_MNT}/EFI/OC/Kexts/PhxBringup.kext"
    fi
fi

if [[ -d "${BACKUP_DIR}/PhxAccel.kext" ]]; then
    rm -rf "${AC_DST}"
    ditto "${BACKUP_DIR}/PhxAccel.kext" "${AC_DST}"
    chown -R root:wheel "${AC_DST}"
    [[ -x "${KINST}" ]] && "${KINST}"
fi

if [[ -d "${BACKUP_DIR}/NVMTLDriver.bundle" ]]; then
    rb_tmp="${PHXGPU_DIR}/Native/.NVMTLDriver.bundle.rb.${TS}"
    rm -rf "${rb_tmp}"
    ditto --noqtn "${BACKUP_DIR}/NVMTLDriver.bundle" "${rb_tmp}"
    chown -R root:wheel "${rb_tmp}"
    codesign --force --sign - "${rb_tmp}" >/dev/null 2>&1 || true
    rm -rf "${PHXGPU_DIR}/Native/NVMTLDriver.bundle"
    mv "${rb_tmp}" "${PHXGPU_DIR}/Native/NVMTLDriver.bundle"
    ln -sfn "${PHXGPU_DIR}/Native/NVMTLDriver.bundle" "/Library/GPUBundles/NVMTLDriver.bundle"
fi

VPLUG_DIR="${PHXGPU_DIR}/VideoPlugIns"
for vb in PhxVADriver.bundle AMDRadeonVADriver2.bundle; do
    if [[ -d "${BACKUP_DIR}/${vb}" ]]; then
        rm -rf "${PHXGPU_DIR}/${vb}"
        ditto --noqtn "${BACKUP_DIR}/${vb}" "${PHXGPU_DIR}/${vb}"
        chown -R root:wheel "${PHXGPU_DIR}/${vb}"
        codesign --force --sign - "${PHXGPU_DIR}/${vb}" >/dev/null 2>&1 || true
        ln -sfn "${PHXGPU_DIR}/${vb}" "/Library/GPUBundles/${vb}"
    fi
done
for vb in PhxAV1VideoDecoder.bundle PhxAV1VideoEncoder.bundle; do
    if [[ -d "${BACKUP_DIR}/${vb}" ]]; then
        rm -rf "${VPLUG_DIR}/${vb}"
        ditto --noqtn "${BACKUP_DIR}/${vb}" "${VPLUG_DIR}/${vb}"
        chown -R root:wheel "${VPLUG_DIR}/${vb}"
        codesign --force --sign - "${VPLUG_DIR}/${vb}" >/dev/null 2>&1 || true
        ln -sfn "${VPLUG_DIR}/${vb}" "/Library/Video/Plug-Ins/${vb}"
    fi
done
if [[ -f "${BACKUP_DIR}/recover_vcn.sh" ]]; then
    install -m 0755 -o root -g wheel "${BACKUP_DIR}/recover_vcn.sh" /Users/Shared/gpu/vcnup/recover_vcn.sh
fi

if [[ -f "${BACKUP_DIR}/phxcppcd.sh" ]]; then
    install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxcppcd.sh" /Users/Shared/gpu/phxcppcd.sh
    launchctl kickstart -k system/local.phxcppcd >/dev/null 2>&1 || true
fi

if [[ -f "${BACKUP_DIR}/phxs0ixd" ]]; then
    install -m 0755 -o root -g wheel "${BACKUP_DIR}/phxs0ixd" /Users/Shared/gpu/hdmi/phxs0ixd
    launchctl kickstart -k system/local.phxs0ixd >/dev/null 2>&1 || true
fi

if [[ -d "${BACKUP_DIR}/WujieBar.app" ]]; then
    pkill -x WujieBar 2>/dev/null || true
    rm -rf "${APP_DST}"
    ditto "${BACKUP_DIR}/WujieBar.app" "${APP_DST}"
fi

sync
echo "OK: 已完整回滚至 ${BACKUP_DIR}；重启后内核恢复原版本。"
