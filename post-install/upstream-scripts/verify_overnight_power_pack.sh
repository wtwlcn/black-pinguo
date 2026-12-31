#!/bin/bash
# verify_overnight_power_pack.sh — Read-only live verification after install_overnight_power_pack.sh
# (works immediately after hot-upgrade AND after reboot for PhxBringup Build 78 + PhxAccel fast-boot)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
NM_BUILD="${REPO_ROOT}/native-metal/build"
PHXGPU_DIR="/System/Library/CoreServices/CoreTypes.bundle/Contents/Library/PhxGPU"

FAIL=0
pass() { echo "  [PASS] $*"; }
warn() { echo "  [WARN] $*"; }
fail() { echo "  [FAIL] $*"; FAIL=$((FAIL + 1)); }

echo "=== [1/5] 校验已安装驱动、App 与内核扩展 UUID ==="
WANT_NV="$(dwarfdump --uuid "${REPO_ROOT}/scripts/macos/build-out/native-metal/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver" | awk '{print $2; exit}')"
LIVE_NV="$(dwarfdump --uuid "${PHXGPU_DIR}/Native/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver" | awk '{print $2; exit}')"
if [[ "${LIVE_NV}" == "${WANT_NV}" ]]; then
    pass "PhxNativeMetal v59 LIVE UUID=${LIVE_NV}"
else
    fail "NVMTLDriver UUID 不一致 (live=${LIVE_NV}, want=${WANT_NV})"
fi

WANT_APP="$(dwarfdump --uuid "${REPO_ROOT}/apps/WujieBar/WujieBar.app/Contents/MacOS/WujieBar" | awk '{print $2; exit}')"
LIVE_APP="$(dwarfdump --uuid "/Applications/WujieBar.app/Contents/MacOS/WujieBar" | awk '{print $2; exit}')"
if [[ "${LIVE_APP}" == "${WANT_APP}" ]]; then
    pass "WujieBar.app LIVE UUID=${LIVE_APP}"
else
    fail "WujieBar.app UUID 不一致 (live=${LIVE_APP}, want=${WANT_APP})"
fi

KEXT_OUT="$(kextstat 2>/dev/null | grep -E 'PhxBringup|PhxAccel|PhxS0ix|PhxCPPC' || true)"
echo "${KEXT_OUT}"
WANT_BR="$(dwarfdump --uuid "${REPO_ROOT}/scripts/macos/build-out/phxs0ix/PhxBringup.kext/Contents/MacOS/PhxBringup" | awk '{print $2; exit}')"
WANT_AC="$(dwarfdump --uuid "${REPO_ROOT}/scripts/macos/build-out/ext-display/PhxAccel.kext/Contents/MacOS/PhxAccel" | awk '{print $2; exit}')"
if grep -q "${WANT_BR}" <<< "${KEXT_OUT}"; then
    pass "PhxBringup Build 78 已重启激活 (UUID=${WANT_BR})"
else
    warn "PhxBringup Build 78 尚未重启激活 (当前非 ${WANT_BR}，重启后生效)"
fi
if grep -q "${WANT_AC}" <<< "${KEXT_OUT}"; then
    pass "PhxAccel Fast-Boot 已重启激活 (UUID=${WANT_AC})"
else
    warn "PhxAccel Fast-Boot 尚未重启激活 (当前非 ${WANT_AC}，重启后生效)"
fi

echo "=== [2/5] 校验安全红线、CLPC AC 空闲 EPP 与 GPU Race-to-Idle ==="
check_eq() {
    local key="$1" want="$2" got
    got="$(sysctl -n "${key}" 2>/dev/null || echo MISSING)"
    if [[ "${got}" == "${want}" ]]; then
        pass "${key}=${got}"
    else
        fail "${key}=${got} (期望 ${want})"
    fi
}
check_eq debug.phx_pm_dcn_s0i3 127
check_eq debug.phxs0ix_trace_awake 0
check_eq debug.phx_wake_cmos 0

IDLE_EPP_AC="$(sysctl -n debug.phxs0ix_clpc_idle_epp_ac 2>/dev/null || echo MISSING)"
if [[ "${IDLE_EPP_AC}" == "-1" ]]; then
    pass "debug.phxs0ix_clpc_idle_epp_ac=-1 (插电 0-WRMSR 空闲稳态，零 SMU 邮箱风暴与 S0i3 卡死)"
else
    fail "debug.phxs0ix_clpc_idle_epp_ac=${IDLE_EPP_AC} (插电应保持 -1 避免 10k+ WRMSR/s 与 1.45ms IF=0 停顿)"
fi

PM_MODE="$(sysctl -n debug.phx_pm_mode 2>/dev/null || echo MISSING)"
RACE_CAP="$(sysctl -n debug.phx_pm_race_idle_cap 2>/dev/null || echo MISSING)"
RACE_SUBS="$(sysctl -n debug.phx_pm_race_burst_subs 2>/dev/null || echo MISSING)"
echo "  GPU DPM: mode=${PM_MODE} race_idle_cap=${RACE_CAP} burst_subs=${RACE_SUBS}"
sysctl debug.phx_hang_stat debug.phx_gcfault_stat debug.phxvcn_stat debug.phxmmvm_stat debug.phxs0ix_idle_stat 2>/dev/null || true

HANG_STAT="$(sysctl -n debug.phx_hang_stat 2>/dev/null || true)"
GC_STAT="$(sysctl -n debug.phx_gcfault_stat 2>/dev/null || true)"
VCN_STAT="$(sysctl -n debug.phxvcn_stat 2>/dev/null || true)"
[[ "${HANG_STAT}" == *"kills=0"* ]] && pass "GPU kills=0" || warn "GPU hang_stat: ${HANG_STAT}"
[[ "${GC_STAT}" == *"STATUS 0x00000000"* ]] && pass "GFXHUB fault STATUS=0x0" || fail "GFXHUB fault: ${GC_STAT}"
[[ "${VCN_STAT}" == *"stuck 0"* ]] && pass "VCN stuck=0" || fail "VCN status: ${VCN_STAT}"

echo "=== [3/5] 校验 commerce 死循环修复与 DisplayProductID-717 HiDPI ==="
COMM_LANG="$(defaults read com.apple.commerce AppleLanguages 2>/dev/null | tr '\n' ' ' || true)"
if [[ "${COMM_LANG}" == *"en-US"* ]]; then
    pass "com.apple.commerce AppleLanguages=(\"en-US\") 已生效"
else
    fail "com.apple.commerce AppleLanguages 未配置 (${COMM_LANG})"
fi
ps -axo pid,%cpu,comm | grep -E 'commerce$|accountsd$|secd$|itunescloudd$|WujieBar$' || true

DISP_DST="/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-756e6b6e/DisplayProductID-717"
if [[ -f "${DISP_DST}" ]] && grep -q "DisplayHorizontalImageSize" "${DISP_DST}"; then
    pass "DisplayProductID-717 (300x190 mm) 已就位"
else
    fail "DisplayProductID-717 缺失 300x190 mm 物理尺寸"
fi

echo "=== [4/5] 实机校验 PhxNativeMetal v59 (含冷启 resolveCounters 防死锁回归) ==="
if [[ -x "${NM_BUILD}/test_m15a_metal3_gaps" ]]; then
    if "${NM_BUILD}/test_m15a_metal3_gaps"; then
        pass "test_m15a_metal3_gaps (LIVE v59) PASS"
    else
        fail "test_m15a_metal3_gaps FAIL"
    fi
else
    warn "未找到 ${NM_BUILD}/test_m15a_metal3_gaps，跳过 LIVE Metal 回归"
fi

echo "=== [5/5] 采样当前 APU 温度、功率、GFXOFF 与后台唤醒状态 ==="
sysctl debug.phx_pm_soc_temp debug.phx_pm_stat debug.phxs0ix_clpc_stat 2>/dev/null | head -n 12 || true

if [[ "${FAIL}" -gt 0 ]]; then
    echo "FAIL: 发现 ${FAIL} 项未通过，请查看上方输出。" >&2
    exit 1
fi
echo "PASS: 极低功耗 + 零卡顿全栈验收通过！"
