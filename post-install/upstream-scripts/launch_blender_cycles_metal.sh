#!/usr/bin/env bash
# launch_blender_cycles_metal.sh — Launch Blender 4.5+ with Cycles Metal GPU (MetalRT HW BVH4 default, bit-exact)
# on MECHREVO WUJIE 14 (AMD Radeon 780M / PhxNativeMetal M10B v36).
#
# Notes:
#   - Default mode uses RDNA 3 Hardware Ray Tracing MetalRT (CYCLES_METALRT=1, "Apple M3 (Radeon 780M)")
#     with real PhxMTLBinaryArchive enabled (CYCLES_METAL_DISABLE_BINARY_ARCHIVES=0): bit-exact vs CPU
#     (MAE=0.00/255, PSNR=82.87 dB) and ~26% faster GPU trace than SW-BVH (512x512 32spp: 1.09s GPU trace,
#     4.56s warm end-to-end vs 1.47s SW-BVH trace).
#   - Pass CYCLES_METALRT=0 PHX_MTL_DEVICE_NAME="Apple M2 (Radeon 780M)" to use SW-BVH (MAE=0.00/255,
#     PSNR=83.78 dB).
#
# Usage:
#   bash $(cd "$(dirname "$0")/../.." && pwd)/scripts/macos/launch_blender_cycles_metal.sh [Blender args...]
#   CYCLES_METALRT=0 PHX_MTL_DEVICE_NAME="Apple M2 (Radeon 780M)" bash $(cd "$(dirname "$0")/../.." && pwd)/scripts/macos/launch_blender_cycles_metal.sh [Blender args...]

set -euo pipefail

BLENDER_BIN="${BLENDER_BIN:-/Applications/Blender.app/Contents/MacOS/Blender}"
if [[ ! -x "$BLENDER_BIN" ]]; then
    echo "ERROR: Blender binary not found at $BLENDER_BIN" >&2
    exit 1
fi

export CYCLES_METALRT="${CYCLES_METALRT:-1}"
if [[ "$CYCLES_METALRT" == "1" ]]; then
    export PHX_MTL_DEVICE_NAME="${PHX_MTL_DEVICE_NAME:-Apple M3 (Radeon 780M)}"
else
    export PHX_MTL_DEVICE_NAME="${PHX_MTL_DEVICE_NAME:-Apple M2 (Radeon 780M)}"
fi
export CYCLES_METAL_DISABLE_BINARY_ARCHIVES="${CYCLES_METAL_DISABLE_BINARY_ARCHIVES:-0}"

exec "$BLENDER_BIN" "$@"
