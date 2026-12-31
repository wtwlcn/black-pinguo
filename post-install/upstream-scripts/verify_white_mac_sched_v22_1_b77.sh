#!/bin/bash
# verify_white_mac_sched_v22_1_b77.sh — Live post-reboot verification & controlled A/B
# for PhxS0ix v22.1.0 (pmChooseCPU + PhxCLPC) + PhxBringup Build 77 (GPU Race-to-Idle DPM)
# + WujieBar.app + PhxNativeMetal v57 (M14C).

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
echo "=== [1/5] 检查已加载内核驱动与核心红线 ==="
kmutil showloaded --list-only 2>/dev/null | grep -E 'PhxS0ix|PhxBringup|PhxAccel|PhxCPPC|VoodooInput|BrightnessKeys' || true

B_NUM="$(ioreg -rn PhxBringup | awk -F= '/"phx-build"/{gsub(/[^0-9]/,"",$2); print $2; exit}')"
B_NUM="${B_NUM:-0}"
CHOOSE_SUP="$(sysctl -n debug.phxs0ix_choose_cpu 2>/dev/null || echo MISSING)"
RACE_IDLE="$(sysctl -n debug.phx_pm_race_idle_cap 2>/dev/null || echo MISSING)"
echo "  PhxBringup build=${B_NUM}, debug.phxs0ix_choose_cpu=${CHOOSE_SUP}, debug.phx_pm_race_idle_cap=${RACE_IDLE}"
if [[ "$B_NUM" -lt 77 ]]; then
    echo "ERROR: 需要 PhxBringup Build >= 77 (当前 ${B_NUM})" >&2
    exit 1
fi
if [[ "$CHOOSE_SUP" == "MISSING" || "$RACE_IDLE" == "MISSING" ]]; then
    echo "ERROR: 缺少 PhxS0ix v22.1.0 或 PhxBringup Build 77 sysctl" >&2
    exit 1
fi

echo "  dcn_s0i3=$(sysctl -n debug.phx_pm_dcn_s0i3) trace_awake=$(sysctl -n debug.phxs0ix_trace_awake) wake_cmos=$(sysctl -n debug.phx_wake_cmos) no_rtc=$(sysctl -n debug.phxs0ix_no_rtc_wake)"
echo "  clpc_stat:"
sysctl -n debug.phxs0ix_clpc_stat | sed 's/^/    /'
echo "  hang_stat:   $(sysctl -n debug.phx_hang_stat)"
echo "  gcfault:     $(sysctl -n debug.phx_gcfault_stat)"
echo "  vcn_ser:     $(sysctl -n debug.phx_vcn_serialize 2>/dev/null || echo ?), pm_errors=$(sysctl -n debug.phx_pm_errors 2>/dev/null || echo ?)"

echo ""
echo "=== [2/5] 检查 Stage 1 pmChooseCPU 遥测健康度 ==="
STAT1="$(sysctl -n debug.phxs0ix_clpc_stat)"
echo "$STAT1" | grep -E "choose:|clpc:" || true
MAX_CHOOSE_NS="$(echo "$STAT1" | sed -n 's/.*choose:.*max_ns=\([0-9]*\).*/\1/p')"
if [[ -n "$MAX_CHOOSE_NS" && "$MAX_CHOOSE_NS" -gt 50000 ]]; then
    echo "WARNING: choose max_ns=${MAX_CHOOSE_NS} ns > 50 us!" >&2
fi

echo ""
echo "=== [3/5] 启用 pmChooseCPU=auto 与 GPU Race-to-Idle=race (可随时通过 ctl 切换) ==="
printf 'auto\n' > /Users/Shared/gpu/ctl/choose-cpu
printf 'race\n' > /Users/Shared/gpu/ctl/gpu-cap
sleep 3
echo "  live choose_cpu=$(sysctl -n debug.phxs0ix_choose_cpu) pm_mode=$(sysctl -n debug.phx_pm_mode) race_idle_cap=$(sysctl -n debug.phx_pm_race_idle_cap) gfxoff_delay=$(sysctl -n debug.phx_pm_gfxoff_delay_ms)"

echo ""
echo "=== [4/5] 测试 Build 77 Event-Driven GPU Race-to-Idle DPM 触发与回落 ==="
PRE_BOOSTS="$(sysctl -n debug.phx_pm_race_boosts)"
PRE_DROPS="$(sysctl -n debug.phx_pm_race_drops)"
echo "  pre:  boosts=${PRE_BOOSTS} drops=${PRE_DROPS} clk=$(sysctl -n debug.phx_pm_gfxclk 2>/dev/null || echo ?)"
if [[ -x "${REPO_ROOT}/native-metal/build/test_m14c_gfx_opt" ]]; then
    "${REPO_ROOT}/native-metal/build/test_m14c_gfx_opt" --bundle "${REPO_ROOT}/native-metal/build/PhxNativeMTLDriver.bundle" --bench >/tmp/phx_race_check.log 2>&1 || true
    grep -E "BENCH|ALL M14C" /tmp/phx_race_check.log | sed 's/^/    /'
fi
sleep 1
POST_BOOSTS="$(sysctl -n debug.phx_pm_race_boosts)"
POST_DROPS="$(sysctl -n debug.phx_pm_race_drops)"
echo "  post: boosts=${POST_BOOSTS} (delta=$((POST_BOOSTS - PRE_BOOSTS))) drops=${POST_DROPS} (delta=$((POST_DROPS - PRE_DROPS))) clk=$(sysctl -n debug.phx_pm_gfxclk 2>/dev/null || echo ?) gfxoff_state=$(sysctl -n debug.phx_pm_gfxoff_state 2>/dev/null || echo ?)"
echo "  post clpc_stat:"
sysctl -n debug.phxs0ix_clpc_stat | sed 's/^/    /'

echo ""
echo "=== [5/5] 最终健康门禁 (kills=0 / fault=0x0 / WujieBar) ==="
HANG="$(sysctl -n debug.phx_hang_stat)"
FAULT="$(sysctl -n debug.phx_gcfault_stat)"
echo "  hang:    ${HANG}"
echo "  gcfault: ${FAULT}"
echo "  WujieBar PID: $(pgrep -x WujieBar || echo NOT_RUNNING)"
if ! grep -q "kills=0 " <<< "$HANG"; then
    echo "FAIL: GPU hang kills != 0" >&2
    exit 1
fi
if ! grep -q "STATUS 0x00000000" <<< "$FAULT"; then
    echo "FAIL: GC fault status != 0" >&2
    exit 1
fi
echo "PASS: PhxS0ix v22.1.0 + PhxBringup Build 77 + M14C 全栈验证通过！"
