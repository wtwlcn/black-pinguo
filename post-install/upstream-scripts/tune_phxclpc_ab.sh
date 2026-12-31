#!/bin/bash
# tune_phxclpc_ab.sh — Live zero-reboot Battery A/B tuning for PhxCLPC (PhxS0ix v22.0.1).
# Compares:
#   [A] Legacy Flat PhxCPPC (EPP=208 on all 16 cores)
#   [B] PhxCLPC Apple-XCPM mode (use_task_qos=2, idle_epp_dc=248, rt=32 fg=64 norm=168 util=216 bg=248)
#   [C] PhxCLPC Balanced-FG mode (use_task_qos=1, idle_epp_dc=248, rt=32 fg=96 norm=176 util=224 bg=248)
#   [D] PhxCLPC Aggressive-Sprint + Idle-Drop (use_task_qos=2, idle_epp_dc=255, rt=16 fg=48 norm=144 util=208 bg=248)
# Measures quiet SMU core/APU mW + solo burst + sustained 1T + 6x BG contention + max_cb_ns + dedup%.
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

TMP_SRC="$(mktemp /tmp/phxclpc_ab.XXXXXX.c)"
TMP_BIN="${TMP_SRC%.c}"
trap 'rm -f "$TMP_SRC" "$TMP_BIN"' EXIT

cat <<'EOF' > "$TMP_SRC"
#include <pthread.h>
#include <pthread/qos.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <unistd.h>

static uint64_t now_ns(void) {
    static mach_timebase_info_data_t tb = {0, 0};
    if (!tb.denom) mach_timebase_info(&tb);
    return mach_absolute_time() * tb.numer / tb.denom;
}

static volatile int g_stop = 0;
static volatile uint64_t g_bg_work = 0;

static void *sc_work(void *arg) {
    int reps = *(int *)arg;
    volatile double a = 1.0001, b = 1.0002;
    for (int r = 0; r < reps; r++) {
        for (int i = 0; i < 500000; i++) {
            a = a * 1.0000001 + b * 0.0000002;
            b = b * 0.9999999 + 0.0000003;
            if (a > 1e5) a *= 1e-5;
        }
    }
    return NULL;
}

static void *bg_spin(void *arg) {
    (void)arg;
    pthread_set_qos_class_self_np(QOS_CLASS_BACKGROUND, 0);
    volatile double x = 1.1;
    uint64_t n = 0;
    while (!g_stop) {
        for (int i = 0; i < 100000; i++) x = x * 1.0000001 + 0.0000001;
        n++;
    }
    __atomic_fetch_add(&g_bg_work, n, __ATOMIC_RELAXED);
    return NULL;
}

int main(void) {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    double b_sum = 0, b_best = 1e9, b_worst = 0;
    int reps = 30;
    for (int k = 0; k < 6; k++) {
        usleep(60000);
        uint64_t t0 = now_ns();
        sc_work(&reps);
        double ms = (double)(now_ns() - t0) / 1e6;
        b_sum += ms; if (ms < b_best) b_best = ms; if (ms > b_worst) b_worst = ms;
    }
    int sc_reps = 250;
    uint64_t t0 = now_ns();
    sc_work(&sc_reps);
    double sc_ms = (double)(now_ns() - t0) / 1e6;

    pthread_t bgs[6];
    g_stop = 0; g_bg_work = 0;
    for (int i = 0; i < 6; i++) pthread_create(&bgs[i], NULL, bg_spin, NULL);
    usleep(200000);
    double m_sum = 0, m_worst = 0;
    for (int k = 0; k < 5; k++) {
        usleep(50000);
        uint64_t s0 = now_ns();
        sc_work(&reps);
        double ms = (double)(now_ns() - s0) / 1e6;
        m_sum += ms; if (ms > m_worst) m_worst = ms;
    }
    g_stop = 1;
    for (int i = 0; i < 6; i++) pthread_join(bgs[i], NULL);

    printf("burst=%.1fms(best=%.1f,worst=%.1f) sc=%.0fms mixed=%.1fms(worst=%.1f,bg=%llu)",
           b_sum/6.0, b_best, b_worst, sc_ms, m_sum/5.0, m_worst, (unsigned long long)g_bg_work);
    return 0;
}
EOF
clang -arch x86_64 -mmacosx-version-min=15.0 -O2 "$TMP_SRC" -o "$TMP_BIN" -lpthread

measure_quiet_smu() {
    # Wait 10s so SMU moving average settles cleanly after prior workload, then sample 3x
    sleep 10
    local c_sum=0 a_sum=0 c0_sum=0
    for _ in 1 2 3; do
        local cm am c0
        cm="$(sysctl -n debug.phx_pm_core_mw_avg)"
        am="$(sysctl -n debug.phx_pm_apu_mw)"
        c0="$(sysctl -n debug.phx_pm_c0)"
        c_sum=$((c_sum + cm))
        a_sum=$((a_sum + am))
        c0_sum=$((c0_sum + c0))
        sleep 2
    done
    printf "quiet_core=%dmW quiet_apu=%dmW c0=%d%%" $((c_sum / 3)) $((a_sum / 3)) $((c0_sum / 3))
}

run_profile() {
    local label="$1" mode="$2" utq="$3" ie="$4" rt="$5" fg="$6" nm="$7" ut="$8" bg="$9"
    echo ""
    echo "=== ${label} ==="
    if [[ "$mode" == "1" ]]; then
        printf '1\n' > /Users/Shared/gpu/ctl/clpc
        sleep 3
        sysctl -w debug.phxs0ix_clpc=1 >/dev/null
        sysctl -w debug.phx_cppc_max=-2 debug.phx_cppc_min=-2 debug.phx_cppc_epp=208 debug.phx_cppc_apply=1 >/dev/null
    else
        printf 'auto\n' > /Users/Shared/gpu/ctl/clpc
        sleep 3
        sysctl -w \
            "debug.phxs0ix_clpc_use_task_qos=${utq}" \
            "debug.phxs0ix_clpc_idle_epp_dc=${ie}" \
            "debug.phxs0ix_clpc_epp_rt_dc=${rt}" \
            "debug.phxs0ix_clpc_epp_fg_dc=${fg}" \
            "debug.phxs0ix_clpc_epp_norm_dc=${nm}" \
            "debug.phxs0ix_clpc_epp_util_dc=${ut}" \
            "debug.phxs0ix_clpc_epp_bg_dc=${bg}" \
            "debug.phxs0ix_clpc_bg_cap=1" \
            "debug.phxs0ix_clpc_ac=0" \
            "debug.phxs0ix_clpc=2" >/dev/null
        sysctl -w debug.phxs0ix_clpc=-1 >/dev/null
    fi
    local q b st
    q="$(measure_quiet_smu)"
    b="$("$TMP_BIN")"
    st="$(sysctl -n debug.phxs0ix_clpc_stat | head -n 1)"
    echo "  IDLE : ${q}"
    echo "  PERF : ${b}"
    echo "  STAT : ${st}"
}

echo "PhxCLPC v22.0.1 Live Battery Tuning A/B ($(pmset -g ps | head -n 1))"
run_profile "[A] Flat PhxCPPC (EPP=208)" 1 1 -1 32 64 128 208 248
run_profile "[B] Apple-XCPM + IdleDrop248 (utq=2 ie=248 rt=32 fg=64 nm=168 ut=216 bg=248)" 2 2 248 32 64 168 216 248
run_profile "[C] Balanced-FG + IdleDrop248 (utq=1 ie=248 rt=32 fg=96 nm=176 ut=224 bg=248)" 2 1 248 32 96 176 224 248
run_profile "[D] Sprint-Norm + IdleDrop255 (utq=2 ie=255 rt=16 fg=48 nm=144 ut=208 bg=248)" 2 2 255 16 48 144 208 248

echo ""
echo "=== 恢复 [B] 推荐配置并确认健康 ==="
sysctl -w \
    debug.phxs0ix_clpc_use_task_qos=2 \
    debug.phxs0ix_clpc_idle_epp_dc=248 \
    debug.phxs0ix_clpc_epp_rt_dc=32 \
    debug.phxs0ix_clpc_epp_fg_dc=64 \
    debug.phxs0ix_clpc_epp_norm_dc=168 \
    debug.phxs0ix_clpc_epp_util_dc=216 \
    debug.phxs0ix_clpc_epp_bg_dc=248 \
    debug.phxs0ix_clpc_bg_cap=1 \
    debug.phxs0ix_clpc=2 >/dev/null
echo "hang: $(sysctl -n debug.phx_hang_stat)"
echo "DONE"
