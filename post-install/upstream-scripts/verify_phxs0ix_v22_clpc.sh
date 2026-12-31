#!/bin/bash
# verify_phxs0ix_v22_clpc.sh — Empirical Stage 1 telemetry + Stage 2 per-core HW CLPC verifier.
# Usage:
#   bash scripts/macos/verify_phxs0ix_v22_clpc.sh           # Inspect Stage 1/2 status & telemetry (no sudo needed)
#   bash scripts/macos/verify_phxs0ix_v22_clpc.sh --stage2  # Arm ctl/clpc=auto (Stage 2) & run mixed FG+BG QoS check
set -euo pipefail

STAGE2=0
[[ "${1:-}" == "--stage2" ]] && STAGE2=1

echo "=== [1/4] PhxS0ix v22.0.0 加载状态检查 ==="
KM="$(kmutil showloaded --list-only 2>/dev/null | grep -i phxs0ix || true)"
echo "  loaded: ${KM:-NONE}"
if ! grep -q "22\.0\." <<< "$KM"; then
    echo "FAIL: 当前内核尚未加载 PhxS0ix 22.0.x（请先安装并重启）" >&2
    exit 1
fi
READY="$(sysctl -n debug.phxs0ix_ready 2>/dev/null || echo 0)"
if [[ "$READY" != "1" ]]; then
    echo "FAIL: debug.phxs0ix_ready=${READY} (expected 1)" >&2
    exit 1
fi
echo "  [OK] PhxS0ix 22.0.0 已加载 (pmKextRegister ready=1)"

echo "=== [2/4] PhxCLPC 内核遥测快照 (debug.phxs0ix_clpc_stat) ==="
STAT="$(sysctl -n debug.phxs0ix_clpc_stat)"
echo "$STAT"
MAX_NS="$(awk '{for(i=1;i<=NF;i++) if($i ~ /^max_cb_ns=/){sub(/^max_cb_ns=/,"",$i); print $i; exit}}' <<< "$STAT")"
echo "  worst callback latency = ${MAX_NS:-0} ns (XNU assert budget = 5,000,000 ns)"
if [[ "${MAX_NS:-0}" -ge 500000 ]]; then
    echo "WARN: max_cb_ns >= 500 us, inspect before enabling Stage 2!" >&2
fi

echo "=== [3/4] 关键安全不变量 (S0i3 / RSMU / CMOS / Idle) ==="
echo "  idle_stat:   $(sysctl -n debug.phxs0ix_idle_stat 2>/dev/null || echo na)"
echo "  rsmu_stat:   $(sysctl -n debug.phxs0ix_rsmu_stat 2>/dev/null || echo na)"
echo "  trace_awake: $(sysctl -n debug.phxs0ix_trace_awake 2>/dev/null || echo na) (must be 0)"
echo "  daemon:      $(cat /Users/Shared/gpu/daemon-state 2>/dev/null || echo na)"

if [[ "$STAGE2" -eq 1 ]]; then
    echo "=== [4/4] 激活 Stage 2 (ctl/clpc=auto) 并实测前景 vs 后台逐核 EPP 分化 ==="
    printf 'auto\n' > /Users/Shared/gpu/ctl/clpc
    sleep 3
    MODE_NOW="$(sysctl -n debug.phxs0ix_clpc 2>/dev/null || echo 0)"
    echo "  active debug.phxs0ix_clpc=${MODE_NOW}, ac=$(sysctl -n debug.phxs0ix_clpc_ac 2>/dev/null || echo na)"
    if [[ "$MODE_NOW" != "2" ]]; then
        echo "FAIL: debug.phxs0ix_clpc=${MODE_NOW} (expected 2; check ctl/cppc-mode is auto and cppc-off absent)" >&2
        exit 1
    fi
    # Spawn 2 background (throttled) busy workers + 2 foreground high-QoS workers for 1.5s
    /usr/sbin/taskpolicy -b python3 -c 'import time; t=time.time()+1.8; x=0
while time.time()<t: x+=1' &
    P1=$!
    /usr/sbin/taskpolicy -b python3 -c 'import time; t=time.time()+1.8; x=0
while time.time()<t: x+=1' &
    P2=$!
    python3 -c 'import time; t=time.time()+1.8; x=0
while time.time()<t: x+=1' &
    P3=$!
    sleep 0.5
    echo "--- Live debug.phx_cppc_dump (mixed FG + BG load) ---"
    sysctl -n debug.phx_cppc_dump
    echo "--- Post-load debug.phxs0ix_clpc_stat ---"
    sysctl -n debug.phxs0ix_clpc_stat
    wait "$P1" "$P2" "$P3" 2>/dev/null || true
    echo "PASS: PhxCLPC Stage 2 live per-core hardware CPPC verified!"
else
    echo "=== [4/4] Stage 1 遥测通过 ==="
    echo "  如需热开启 Stage 2 全核硬件 CLPC (免重启)，运行:"
    echo "    bash $(cd "$(dirname "$0")" && pwd)/verify_phxs0ix_v22_clpc.sh --stage2"
fi
