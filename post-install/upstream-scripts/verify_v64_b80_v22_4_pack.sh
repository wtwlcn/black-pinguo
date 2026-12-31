#!/bin/bash
# verify_v64_b80_v22_4_pack.sh — Empirical post-reboot verifier for:
#   PhxBringup Build 80 (Deferred GFXHUB TLB + 10ms Battery GFXOFF)
#   + PhxS0ix v22.4.0 (Battery BG/UTIL SMT Packing + 3.5ms Battery down-EPP hysteresis)
#   + PhxAccel DRR (opt-in debug.phxfb_drr=0 default + debug.phxfb_drr_stat)
#   + PhxNativeMetal v64 (M16 Metal 3.2 MTLResidencySet + Metal 3 MTLIOCommandQueue)
#   + WujieBar ProMotion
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
S0_VER="$(awk '{gsub(/[()]/,"",$7); print $7}' <<< "${S0_LINE}")"
TLB_DEFER="$(sysctl -n debug.phx_tlb_defer 2>/dev/null || echo -1)"
GFXOFF_MS="$(sysctl -n debug.phx_pm_gfxoff_delay_ms 2>/dev/null || echo -1)"
GFXOFF_FAST="$(sysctl -n debug.phx_pm_gfxoff_fast 2>/dev/null || echo -1)"
GFXOFF_FAST_CNT="$(sysctl -n debug.phx_pm_gfxoff_fast_allows 2>/dev/null || echo -1)"
RACE_BB="$(sysctl -n debug.phx_pm_race_burst_busy 2>/dev/null || echo -1)"
BG_SMT="$(sysctl -n debug.phxs0ix_choose_bg_smt 2>/dev/null || echo -1)"
ECORE_CNT="$(sysctl -n debug.phxs0ix_ecore_cnt 2>/dev/null || echo -1)"
ECORE_CAP="$(sysctl -n debug.phxs0ix_ecore_max_perf 2>/dev/null || echo -1)"
DC_FG="$(sysctl -n debug.phxs0ix_clpc_dc_max_fg 2>/dev/null || echo -1)"
DC_NM="$(sysctl -n debug.phxs0ix_clpc_dc_max_norm 2>/dev/null || echo -1)"
HOLD_US="$(sysctl -n debug.phxs0ix_clpc_down_hold_us 2>/dev/null || echo -1)"
IE_AC="$(sysctl -n debug.phxs0ix_clpc_idle_epp_ac 2>/dev/null || echo 999)"
IE_DC="$(sysctl -n debug.phxs0ix_clpc_idle_epp_dc 2>/dev/null || echo 999)"
DCN_S0I3="$(sysctl -n debug.phx_pm_dcn_s0i3 2>/dev/null || echo 0)"
DRR_EN="$(sysctl -n debug.phxfb_drr 2>/dev/null || echo -1)"
DRR_AUTO="$(sysctl -n debug.phxfb_drr_auto 2>/dev/null || echo -1)"
DRR_STAT="$(sysctl -n debug.phxfb_drr_stat 2>/dev/null || true)"
GAMMA_EN="$(sysctl -n debug.phxfb_gamma 2>/dev/null || echo -1)"
GAMMA_RGB="$(sysctl -n debug.phxfb_gamma_rgb 2>/dev/null || echo -1)"
GAMMA_STAT="$(sysctl -n debug.phxfb_gamma_stat 2>/dev/null || true)"
VM_FRAG="$(sysctl -n debug.phx_vm_frag 2>/dev/null || echo -1)"
BO_CONTIG="$(sysctl -n debug.phx_bo_contig 2>/dev/null || echo -1)"
VM_DIAG="$(sysctl -n debug.phx_vm_diag 2>/dev/null || true)"
VCN_UP="$(sysctl -n debug.phxvcn 2>/dev/null || echo -1)"
DEFLASH_AR="$(sysctl -n debug.phxfb_deflash_autoresume 2>/dev/null || echo -1)"
PHX_BUILD="$(ioreg -rc PhxBringup -d 1 2>/dev/null | awk -F'= ' '/"phx-build"/{print $2}')"
GC_STAT="$(sysctl -n debug.phx_gcfault_stat 2>/dev/null || true)"
CLPC_STAT="$(sysctl -n debug.phxs0ix_clpc_stat 2>/dev/null || true)"
HANG_STAT="$(sysctl -n debug.phx_hang_stat 2>/dev/null || true)"

echo "  PhxBringup=B${PHX_BUILD:-?}  PhxS0ix=${S0_VER:-unknown}  tlb_defer=${TLB_DEFER}  vm_frag=${VM_FRAG}  bo_contig=${BO_CONTIG}  gfxoff_ms=${GFXOFF_MS}(fast=${GFXOFF_FAST},cnt=${GFXOFF_FAST_CNT})  burst_busy=${RACE_BB}  bg_smt=${BG_SMT}  ecore=${ECORE_CNT}(cap=${ECORE_CAP})  dc_cap=${DC_FG}/${DC_NM}  drr=${DRR_EN}(auto=${DRR_AUTO})  gamma=${GAMMA_EN}(rgb=${GAMMA_RGB})  vcn=${VCN_UP}"
echo "  DRR  : ${DRR_STAT}"
echo "  GAMMA: ${GAMMA_STAT}"
echo "  VM   : ${VM_DIAG}"
chk "PhxBringup Build >= 85 loaded (B${PHX_BUILD:-0})" test "${PHX_BUILD:-0}" -ge 85
chk "PhxBringup Build 85 fast GFXOFF timer & Mode 3 burst_busy active" test "${GFXOFF_FAST}" -eq 1 -a "${RACE_BB}" -ge 20
chk "PhxBringup Build 83+ vm_frag == 1 & bo_contig == 1 & contig_ok telemetry present" bash -c 'test "$1" -eq 1 -a "$2" -eq 1 && grep -q "contig_ok=" <<< "$3"' _ "${VM_FRAG}" "${BO_CONTIG}" "${VM_DIAG}"
chk "PhxS0ix v22.7.0 loaded (22.7.0)" test "${S0_VER}" = "22.7.0"
chk "PhxS0ix v22.7.0 Virtual E-Core sysctls & ecorepack telemetry present (ecore=${ECORE_CNT}, cap=${ECORE_CAP})" bash -c 'test "$1" -ge 0 -a "$2" -ge 0 && grep -q "ecorepack=" <<< "$3"' _ "${ECORE_CNT}" "${ECORE_CAP}" "${CLPC_STAT}"
chk "PhxS0ix v22.6.0 Race-to-Idle Battery sysctls present (dcfg=${DC_FG}, dcnm=${DC_NM})" test "${DC_FG}" -ge 0 -a "${DC_NM}" -ge 0
chk "PhxS0ix v22.4.0 choose_bg_smt == 1" test "${BG_SMT}" -eq 1
chk "PhxS0ix v22.4.0 bgsmt telemetry present" grep -q "bgsmt=" <<< "${CLPC_STAT}"
chk "PhxBringup Build 80+ tlb_defer == 1" test "${TLB_DEFER}" -eq 1
chk "PhxBringup Build 80+ deferred TLB telemetry present (defer/coal)" grep -qE "defer [0-9]+ coal [0-9]+" <<< "${GC_STAT}"
chk "PhxAccel DCN 3.1.4 hardware Gamma LUT v2 active (gamma=${GAMMA_EN}, scale= telemetry present)" bash -c 'test "$1" -eq 1 && grep -q "scale=" <<< "$2"' _ "${GAMMA_EN}" "${GAMMA_STAT}"
chk "PhxAccel eDP HW-DRR v2.1 sysctls present (drr=${DRR_EN}, auto=${DRR_AUTO})" test "${DRR_EN}" -ge 0 -a "${DRR_AUTO}" -ge 0
chk "PhxAccel Issue #5 deflash auto-resume sysctl present" test "${DEFLASH_AR}" -ge 0
chk "VCN 4.0.2 active (debug.phxvcn == 1)" test "${VCN_UP}" -eq 1
chk "0-WRMSR idle invariant (idle_epp_ac=-1, idle_epp_dc=-1)" test "${IE_AC}" -eq -1 -a "${IE_DC}" -eq -1
if [[ "${DCN_S0I3}" -ne 127 && -e /var/db/phxboot.pending ]]; then
    echo "  [PASS] S0i3 DCN invariant (刚开机 90s 安全观察期 phxboot.pending 生效中，观察期结束自动武装为 127)"
    PASS=$((PASS + 1))
else
    chk "S0i3 DCN invariant (debug.phx_pm_dcn_s0i3 == 127)" test "${DCN_S0I3}" -eq 127
fi
chk "GPU hang kills == 0" grep -q "kills=0 " <<< "${HANG_STAT}"
chk "GFXHUB fault status == 0x0" grep -q "STATUS 0x00000000" <<< "${GC_STAT}"

echo "=== [2/4] Active Metal v79 Bundle Check ==="
ACTIVE_NV="/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver"
NV_UUID="$(dwarfdump --uuid "${ACTIVE_NV}" 2>/dev/null | awk 'NR==1{print $2}')"
echo "  Active NVMTLDriver UUID=${NV_UUID:-none}"
chk "Active NVMTLDriver.bundle contains v79 (WindowServer Shadow-Blit-State 0-Hang & FastDraw Fix + v78 Same-BPE Zero-Lock IOSurf/SnapPool/Zero-ARC + v77 CB Coalescing/Split-Window rtbl + v76 In-Place MSAA + v75 Memoryless/RPD + v74 12-CU fill_u32 + v73 Compute stage_in + v72 Sandbox Cache + MTLIO + SharedEvent)" bash -c 's="$(strings "$1" 2>/dev/null)"; grep -Fq "v79 render_shadow_blit_state_fastdraw_fix" <<< "$s" && grep -Fq "v78 snap_pool_iosurf_bpe_nolock_zero_arc" <<< "$s" && grep -Fq "v77 cb_coalesce_split_rtbl_iosurf_srd" <<< "$s" && grep -Fq "v76 inplace_msaa_serial_cb_pool" <<< "$s" && grep -Fq "v75 memoryless_rpd_iosurf" <<< "$s" && grep -Fq "v74 compute_fill_u32" <<< "$s" && grep -Fq "v73 compute_stage_in" <<< "$s" && grep -Fq "v72 sandbox_bundle_cache" <<< "$s" && grep -Fq "PHX_NO_COMPUTE_CLEAR" <<< "$s" && grep -Fq "setStageInRegion:" <<< "$s" && grep -Fq "phxRegisterPendingDccClear" <<< "$s" && grep -Fq "PhxMTLLogState" <<< "$s" && grep -Fq "PhxMTLIOCommandQueue" <<< "$s" && grep -Fq "newSharedEventHandle" <<< "$s"' _ "${ACTIVE_NV}"

echo "=== [3/4] 5s Live Deferred TLB + Scheduler + GFXOFF Telemetry Sample ==="
G0="$(sysctl -n debug.phx_gcfault_stat 2>/dev/null || true)"
C0="$(sysctl -n debug.phxs0ix_clpc_stat 2>/dev/null | awk 'NR<=2')"
P0="$(sysctl -n debug.phx_pm_stat 2>/dev/null || true)"
sleep 5
G1="$(sysctl -n debug.phx_gcfault_stat 2>/dev/null || true)"
C1="$(sysctl -n debug.phxs0ix_clpc_stat 2>/dev/null | awk 'NR<=2')"
P1="$(sysctl -n debug.phx_pm_stat 2>/dev/null || true)"

python3 - <<PY
import re
p = lambda s: {k: int(v) for k, v in re.findall(r'(\w+)=(\d+)', s)}
def sp(s, key):
    m = re.search(rf'\b{key}\s+(\d+)', s)
    return int(m.group(1)) if m else 0
ca, cb = p("""${C0}"""), p("""${C1}""")
df = sp("""${G1}""", 'flushes') - sp("""${G0}""", 'flushes')
ddef = sp("""${G1}""", 'defer') - sp("""${G0}""", 'defer')
dcoal = sp("""${G1}""", 'coal') - sp("""${G0}""", 'coal')
dw = cb.get('wr', 0) - ca.get('wr', 0)
ds = cb.get('skip', 0) - ca.get('skip', 0)
dh = cb.get('hyst', 0) - ca.get('hyst', 0)
dtot = dw + ds + dh
dedup = ((ds + dh) * 100.0 / dtot) if dtot else 0.0
tot_req = df + dcoal
coal_pct = (dcoal * 100.0 / tot_req) if tot_req else 0.0
print(f"  TLB  5s: hw_flushes=+{df} ({df/5:.1f}/s), deferred=+{ddef}, coalesced_skipped=+{dcoal} ({coal_pct:.1f}% saved)")
print(f"  CLPC 5s: WRMSR/s={dw/5:.0f}, dedup+hyst={dedup:.1f}%, cc6pack=+{cb.get('cc6pack',0)-ca.get('cc6pack',0)}, bgsmt=+{cb.get('bgsmt',0)-ca.get('bgsmt',0)}, ecorepack=+{cb.get('ecorepack',0)-ca.get('ecorepack',0)}, max_cb={cb.get('max_cb_ns',0)/1000:.2f} us")
PY

echo "=== [4/4] Summary: PASS=${PASS} FAIL=${FAIL} ==="
[[ "${FAIL}" -eq 0 ]]
