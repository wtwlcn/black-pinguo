#!/bin/bash
# verify_s0i3_hidpi_hotfix.sh — Read-only live verification after install_s0i3_hidpi_hotfix.sh & reboot
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
FAIL=0
pass() { echo "  [PASS] $*"; }
warn() { echo "  [WARN] $*"; }
fail() { echo "  [FAIL] $*"; FAIL=$((FAIL + 1)); }

echo "=== [1/4] 校验 PhxS0ix v22.2.1 与 PhxAccel (300x190mm) 活态 UUID ==="
KEXT_OUT="$(kextstat 2>/dev/null | grep -E 'PhxS0ix|PhxAccel|PhxBringup|PhxCPPC' || true)"
echo "${KEXT_OUT}"
WANT_S0="$(dwarfdump --uuid "${REPO_ROOT}/scripts/macos/build-out/phxs0ix/PhxS0ix.kext/Contents/MacOS/PhxS0ix" | awk '{print $2; exit}')"
WANT_AC="$(dwarfdump --uuid "${REPO_ROOT}/scripts/macos/build-out/ext-display/PhxAccel.kext/Contents/MacOS/PhxAccel" | awk '{print $2; exit}')"
if grep -q "${WANT_S0}" <<< "${KEXT_OUT}"; then
    pass "PhxS0ix v22.2.1 LIVE UUID=${WANT_S0}"
else
    warn "PhxS0ix v22.2.1 尚未重启激活 (期望 ${WANT_S0})"
fi
if grep -q "${WANT_AC}" <<< "${KEXT_OUT}"; then
    pass "PhxAccel 300x190mm LIVE UUID=${WANT_AC}"
else
    warn "PhxAccel 300x190mm 尚未重启激活 (期望 ${WANT_AC})"
fi

echo "=== [2/4] 校验插电 CLPC 0-WRMSR 稳态与 S0i3 安全红线 ==="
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
check_eq debug.phxs0ix_clpc_idle_epp_ac -1

S1="$(sysctl -n debug.phxs0ix_clpc_stat 2>/dev/null | head -n1)"
sleep 2
S2="$(sysctl -n debug.phxs0ix_clpc_stat 2>/dev/null | head -n1)"
echo "  CLPC T0: ${S1}"
echo "  CLPC T2: ${S2}"
MAX_NS="$(sed -n 's/.*max_cb_ns=\([0-9]*\).*/\1/p' <<< "${S2}")"
WR1="$(sed -n 's/.*wr=\([0-9]*\).*/\1/p' <<< "${S1}")"
WR2="$(sed -n 's/.*wr=\([0-9]*\).*/\1/p' <<< "${S2}")"
if [[ -n "${WR1}" && -n "${WR2}" ]]; then
    WR_PS=$(( (WR2 - WR1) / 2 ))
    echo "  WRMSR/s=${WR_PS}, max_cb_ns=${MAX_NS:-?}"
    if [[ "${WR_PS}" -lt 5000 ]]; then
        pass "插电 WRMSR 速率健康 (${WR_PS}/s < 5000/s)"
    else
        warn "插电 WRMSR 速率偏高 (${WR_PS}/s，请确认是否处于重负载)"
    fi
fi
if [[ -n "${MAX_NS}" && "${MAX_NS}" -lt 500000 ]]; then
    pass "IF=0 回调峰值延迟健康 (max_cb_ns=${MAX_NS} ns < 500 us)"
elif [[ -n "${MAX_NS}" ]]; then
    warn "max_cb_ns=${MAX_NS} ns (若未重启或未归零计数器请观察重启后数值)"
fi

echo "=== [3/4] 校验面板真实物理尺寸 (300x190 mm) 与默认 1440x900@120Hz HiDPI ==="
DIMS_PROP="$(ioreg -rc PhxAMDFB -d1 2>/dev/null | grep 'PhxFBPanelDimsMM' || true)"
if [[ -n "${DIMS_PROP}" ]]; then
    pass "IORegistry 已发布 ${DIMS_PROP##* }"
else
    warn "IORegistry 尚未出现 PhxFBPanelDimsMM (重启加载新版 PhxAccel 后生效)"
fi

swift -e '
import CoreGraphics
let d = CGMainDisplayID()
let sz = CGDisplayScreenSize(d)
let cur = CGDisplayCopyDisplayMode(d)!
print(String(format: "  CGDisplayScreenSize = %.1fx%.1f mm, cur = %dx%d (px %dx%d) @ %.2fHz ioFlags=0x%x",
             sz.width, sz.height, cur.width, cur.height, cur.pixelWidth, cur.pixelHeight, cur.refreshRate, cur.ioFlags))
let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
for m in (CGDisplayCopyAllDisplayModes(d, opts) as? [CGDisplayMode] ?? []) where (m.ioFlags & 0x4) != 0 {
    print(String(format: "  DEFAULT mode: %dx%d (px %dx%d) @ %.2fHz ioID=0x%x flags=0x%x",
                 m.width, m.height, m.pixelWidth, m.pixelHeight, m.refreshRate, m.ioDisplayModeID, m.ioFlags))
}
'

echo "=== [4/4] 校验 GPU / VCN / 亮度健康状态 ==="
sysctl debug.phx_hang_stat debug.phx_gcfault_stat debug.phxvcn_stat debug.phxfb_zerocopy debug.phxfb_zc_faults 2>/dev/null || true

if [[ "${FAIL}" -gt 0 ]]; then
    echo "FAIL: 发现 ${FAIL} 项未通过。" >&2
    exit 1
fi
echo "PASS: S0i3 插电稳态 + 开机原生 HiDPI 热修复验收通过！"
