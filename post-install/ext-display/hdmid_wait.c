/*
 * hdmid_wait.c — Zero-fork idle watcher for local.hdmid external display ports.
 *
 * When no monitor is attached to a head (HPD=0, lit=0, offline), hdmid.sh used
 * to fork/exec sysctl + sleep every 3s across 3 bash daemons (~240 forks/min,
 * ~1.9% CPU, breaking Zen 4 CC6). hdmid_wait stays resident in C, polling
 * debug.phxfb1_hw and debug.nvaccel_heads_online directly via sysctlbyname()
 * (pure kernel-memory read, zero GPU MMIO, zero fork/exec) until a hotplug
 * edge, online head, off-file appearance, or SIGTERM arrives (<1 ms exit).
 *
 * Usage: hdmid_wait <head_idx> <hw_mask> <off_file> [interval_ms]
 * Exit codes:
 *   0   : HPD/lit bit in hw_mask went non-zero, head came online, or hw < 0
 *   2   : off_file appeared (hdmid paused)
 *   143 : SIGTERM / SIGINT received (immediate clean shutdown)
 */
#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

static volatile sig_atomic_t g_stop = 0;

static void on_sig(int sig) {
    (void)sig;
    g_stop = 1;
}

static int read_sysctl_i32(const char *name, int32_t *out) {
    int32_t v = 0;
    size_t sz = sizeof(v);
    if (sysctlbyname(name, &v, &sz, NULL, 0) != 0)
        return -1;
    *out = v;
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 4) {
        fprintf(stderr, "usage: %s <head_idx> <hw_mask> <off_file> [interval_ms]\n", argv[0]);
        return 64;
    }

    const int head = atoi(argv[1]);
    const uint32_t mask = (uint32_t)strtoul(argv[2], NULL, 0);
    const char *off_file = argv[3];
    long interval_ms = (argc >= 5) ? atol(argv[4]) : 2500L;
    if (interval_ms < 200L) interval_ms = 200L;
    if (interval_ms > 10000L) interval_ms = 10000L;

    struct sigaction sa;
    sa.sa_handler = on_sig;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = 0; /* no SA_RESTART so nanosleep wakes immediately on SIGTERM */
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGHUP, &sa, NULL);

    const uint32_t head_bit = (head >= 0 && head < 31) ? (1u << head) : 0u;
    struct timespec ts;
    ts.tv_sec = interval_ms / 1000L;
    ts.tv_nsec = (interval_ms % 1000L) * 1000000L;

    while (!g_stop) {
        if (off_file[0] != '\0' && access(off_file, F_OK) == 0)
            return 2;

        int32_t hw = -1;
        if (read_sysctl_i32("debug.phxfb1_hw", &hw) != 0 || hw < 0)
            return 0;
        if (((uint32_t)hw & mask) != 0u)
            return 0;

        int32_t onl = 0;
        if (head_bit != 0u && read_sysctl_i32("debug.nvaccel_heads_online", &onl) == 0) {
            if (((uint32_t)onl & head_bit) != 0u)
                return 0;
        }

        if (nanosleep(&ts, NULL) != 0 && errno == EINTR && g_stop)
            break;
    }
    return 143;
}
