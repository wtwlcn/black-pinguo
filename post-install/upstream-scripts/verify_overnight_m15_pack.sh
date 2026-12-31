#!/bin/bash
# verify_overnight_m15_pack.sh — Live verification after install_overnight_m15_pack.sh
# (works immediately after userspace install AND after optional reboot for PhxS0ix v22.2.0)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
NM_BUILD="${REPO_ROOT}/native-metal/build"
PHXGPU_DIR="/System/Library/CoreServices/CoreTypes.bundle/Contents/Library/PhxGPU"

echo "=== [1/4] 检查已安装的驱动、VCN 插件与 WujieBar UUID ==="
dwarfdump --uuid "${PHXGPU_DIR}/Native/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver"
dwarfdump --uuid "${PHXGPU_DIR}/PhxVADriver.bundle/Contents/MacOS/PhxVADriver"
dwarfdump --uuid "${PHXGPU_DIR}/VideoPlugIns/PhxAV1VideoDecoder.bundle/Contents/MacOS/PhxAV1VideoDecoder"
dwarfdump --uuid "${PHXGPU_DIR}/VideoPlugIns/PhxAV1VideoEncoder.bundle/Contents/MacOS/PhxAV1VideoEncoder"
dwarfdump --uuid "/Applications/WujieBar.app/Contents/MacOS/WujieBar"

echo "=== [2/4] 实机验证 PhxNativeMetal v58 (M15A Metal 3 + M15B LLM) ==="
"${NM_BUILD}/test_m15a_metal3_gaps"
"${NM_BUILD}/test_m15b_llm_inference" --quick

echo "=== [3/4] 实机验证系统级 VideoToolbox AV1 硬编 -> 硬解 (无需 --bundle) ==="
if [[ -x "${NM_BUILD}/av1_vt_enc_selftest" ]]; then
    "${NM_BUILD}/av1_vt_enc_selftest"
else
    echo "  [INFO] 构建 av1_vt_enc_selftest..."
    clang -arch x86_64 -mmacosx-version-min=15.0 -O2 -fobjc-arc \
      -framework Foundation -framework CoreMedia -framework CoreVideo -framework Metal -framework VideoToolbox -framework IOSurface \
      "${REPO_ROOT}/scripts/macmini/phxva/av1_vt_enc_selftest.m" -o "${NM_BUILD}/av1_vt_enc_selftest"
    "${NM_BUILD}/av1_vt_enc_selftest"
fi

echo "=== [4/4] 内核健康度与 PhxS0ix v22.2.0 状态 ==="
sysctl debug.phx_hang_stat debug.phx_gcfault_stat debug.phxvcn_stat debug.phxmmvm_stat
if sysctl -i debug.phxs0ix_offcore debug.phxs0ix_idle_adapt_c3 debug.phxs0ix_clpc_therm_c debug.phxs0ix_clpc_therm_en 2>/dev/null | grep -q "offcore"; then
    echo "  [LIVE] PhxS0ix v22.2.0 已重启激活："
    sysctl debug.phxs0ix_offcore debug.phxs0ix_idle_adapt_c3 debug.phxs0ix_clpc_therm_c debug.phxs0ix_clpc_therm_en debug.phxs0ix_clpc_stat debug.phxs0ix_idle_stat
else
    echo "  [STAGED] PhxS0ix v22.2.0 已写入 OC_EFI，当前仍运行旧版 kext；下次重启后将自动激活。"
fi
echo "PASS: Overnight M15 全栈实机验收通过！"
