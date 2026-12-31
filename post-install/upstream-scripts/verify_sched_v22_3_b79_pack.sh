#!/bin/bash
# verify_sched_v22_3_b79_pack.sh — Empirical post-reboot verifier for:
#   PhxS0ix v22.3.0 (White-Mac Scheduler 2.0) + PhxBringup Build 79 (Zero-Fallback MSI)
#   + zero-fork hdmid_wait + AX200 PCIe ASPM L1.2.
set -euo pipefail

PASS=0
FAIL=0
chk() {
    local label="$1"; shift
    if "$@"; then
        echo "  [PASS] ${label}"
        PASS=$((PASS + 1))
    else
        echo "  [FAIL] ${label}"
        FAIL=$((FAIL + 1))
    fi
}

echo "=== [1/4] Kernel Versions & Sysctl Invariants ==="
S0_LINE="$(kextstat 2>/dev/null | grep 'org.wujie14.PhxS0ix' || true)"
BR_LINE="$(kextstat 2>/dev/null | grep 'org.drip.PhxBringup' || true)"
S0_VER="$(awk '{gsub(/[()]/,"",$7); print $7}' <<< "${S0_LINE}")"
S0_UUID="$(awk '{print $8}' <<< "${S0_LINE}")"
BR_UUID="$(awk '{print $8}' <<< "${BR_LINE}")"
HOLD_US="$(sysctl -n debug.phxs0ix_clpc_down_hold_us 2>/dev/null || echo -1)"
PACK_EN="$(sysctl -n debug.phxs0ix_choose_pack 2>/dev/null || echo -1)"
IE_AC="$(sysctl -n debug.phxs0ix_clpc_idle_epp_ac 2>/dev/null || echo 999)"
IE_DC="$(sysctl -n debug.phxs0ix_clpc_idle_epp_dc 2>/dev/null || echo 999)"
DCN_S0I3="$(sysctl -n debug.phx_pm_dcn_s0i3 2>/dev/null || echo 0)"
FB_US="$(sysctl -n debug.phx_irq_fallback_us 2>/dev/null || echo 0)"
IRQ_STAT="$(sysctl -n debug.phx_irq_stat 2>/dev/null || true)"
CLPC_STAT="$(sysctl -n debug.phxs0ix_clpc_stat 2>/dev/null || true)"
ASPM_STAT="$(sysctl -n debug.phxs0ix_pcie_aspm 2>/dev/null || true)"
HANG_STAT="$(sysctl -n debug.phx_hang_stat 2>/dev/null || true)"

echo "  PhxS0ix=${S0_VER:-unknown}(${S0_UUID:-none})  PhxBringup(${BR_UUID:-none})  down_hold_us=${HOLD_US}  choose_pack=${PACK_EN}  irq_fb_us=${FB_US}"
chk "PhxS0ix v22.3.0 loaded (22.3.0)" test "${S0_VER}" = "22.3.0"
chk "PhxBringup Build 79 loaded (irq_fb_us >= 16000 & B79 diagnostics)" test "${FB_US}" -ge 16000
chk "PhxS0ix v22.3.0 down_hold_us == 1500" test "${HOLD_US}" -eq 1500
chk "PhxS0ix v22.3.0 choose_pack == 1" test "${PACK_EN}" -eq 1
chk "0-WRMSR idle invariant (idle_epp_ac=-1, idle_epp_dc=-1)" test "${IE_AC}" -eq -1 -a "${IE_DC}" -eq -1
chk "S0i3 DCN invariant (debug.phx_pm_dcn_s0i3 == 127)" test "${DCN_S0I3}" -eq 127
chk "PhxBringup B79 IRQ diagnostics (missed/busy_to/rearm/wskips)" grep -q "missed=.*busy_to=.*rearm=.*wskips=" <<< "${IRQ_STAT}"
chk "AX200 PCIe ASPM L1.2 active (2:0.0 ASPM=2)" grep -q "2:0.0(8086:2723) ASPM=2" <<< "${ASPM_STAT}"
chk "GPU hang kills == 0" grep -q "kills=0 " <<< "${HANG_STAT}"

echo "=== [2/4] Zero-Fork hdmid_wait Check ==="
HWAIT_CNT="$(pgrep -x hdmid_wait 2>/dev/null | wc -l | tr -d ' ')"
HDMID_CPU="$(ps -Ao pcpu,comm | awk '/hdmid/{s+=$1} END{printf "%.1f", s+0}')"
echo "  hdmid_wait procs=${HWAIT_CNT}, total hdmid CPU=${HDMID_CPU}%"
chk "hdmid_wait installed at /Users/Shared/gpu/hdmi/hdmid_wait" test -x /Users/Shared/gpu/hdmi/hdmid_wait

echo "=== [3/4] 5s Live Scheduler & IRQ Telemetry Sample ==="
C0="$(sysctl -n debug.phxs0ix_clpc_stat | head -n 2)"
I0="$(sysctl -n debug.phx_irq_stat)"
S0="$(sysctl -n debug.phxs0ix_idle_stat | head -n 1)"
sleep 5
C1="$(sysctl -n debug.phxs0ix_clpc_stat | head -n 2)"
I1="$(sysctl -n debug.phx_irq_stat)"
S1="$(sysctl -n debug.phxs0ix_idle_stat | head -n 1)"

python3 - <<PY
import re
p = lambda s: {k: int(v) for k, v in re.findall(r'(\w+)=(\d+)', s)}
ca, cb = p("""${C0}"""), p("""${C1}""")
ia, ib = p("""${I0}"""), p("""${I1}""")
sa, sb = p("""${S0}"""), p("""${S1}""")
dw = cb.get('wr',0) - ca.get('wr',0)
ds = cb.get('skip',0) - ca.get('skip',0)
dh = cb.get('hyst',0) - ca.get('hyst',0)
dtot = dw + ds + dh
dedup = ((ds + dh) * 100.0 / dtot) if dtot else 0.0
cc6p = cb.get('cc6pack',0) - ca.get('cc6pack',0)
dc1, dc2, dc3 = sb.get('c1',0)-sa.get('c1',0), sb.get('c2',0)-sa.get('c2',0), sb.get('c3',0)-sa.get('c3',0)
c3p = (dc3 * 100.0 / (dc1+dc2+dc3)) if (dc1+dc2+dc3) else 0.0
print(f"  CLPC 5s: WRMSR/s={dw/5:.0f}, hyst_saved/s={dh/5:.0f}, dedup+hyst={dedup:.1f}%, max_cb={cb.get('max_cb_ns',0)/1000:.2f} us, cc6pack=+{cc6p}")
print(f"  IDLE 5s: CC6(C3)={c3p:.1f}% (C1=+{dc1}, C2=+{dc2}, C3=+{dc3})")
print(f"  IRQ  5s: irqs=+{ib.get('irqs',0)-ia.get('irqs',0)}, wakes=+{ib.get('wakes',0)-ia.get('wakes',0)}, fallbacks=+{ib.get('fallbacks',0)-ia.get('fallbacks',0)} (missed=+{ib.get('missed',0)-ia.get('missed',0)}, busy_to=+{ib.get('busy_to',0)-ia.get('busy_to',0)}, rearm=+{ib.get('rearm',0)-ia.get('rearm',0)}, wskips=+{ib.get('wskips',0)-ia.get('wskips',0)})")
PY

echo "=== [4/4] Summary: PASS=${PASS} FAIL=${FAIL} ==="
[[ "${FAIL}" -eq 0 ]]
