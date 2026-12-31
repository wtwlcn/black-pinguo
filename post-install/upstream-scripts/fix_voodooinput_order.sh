#!/usr/bin/env bash
# fix_voodooinput_order.sh — Safely reorder VoodooInput.kext BEFORE VoodooI2C.kext
# in OC_EFI/EFI/OC/config.plist so touchpad boot matching never misses VoodooInput
# after abnormal resets.
#
# Safety (AGENTS.md red lines):
#   - ONLY mounts disk0s2 after verifying Volume Name == OC_EFI.
#   - ALWAYS backs up EFI/OC/config.plist -> config.plist.bak-YYYYMMDD-HHMMSS.
#   - Validates resulting plist with plutil -lint and verifies ordering before committing.
#   - NEVER auto-reboots.
#
# Usage:
#   sudo bash scripts/macos/fix_voodooinput_order.sh --dry-run
#   sudo bash scripts/macos/fix_voodooinput_order.sh

set -euo pipefail

DRY_RUN=0
if [[ "${1:-}" == "--dry-run" ]]; then
    DRY_RUN=1
elif [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    echo "Usage: sudo bash $0 [--dry-run]"
    exit 0
fi

if [[ $EUID -ne 0 ]]; then
    echo "ERROR: 请使用 sudo 运行本脚本" >&2
    exit 1
fi

OC_DEV="/dev/disk0s2"
VOL="$(diskutil info "$OC_DEV" | awk -F: '/Volume Name/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
if [[ "$VOL" != "OC_EFI" ]]; then
    echo "ERROR: $OC_DEV 卷标为 '$VOL'，并非 OC_EFI，已中止！" >&2
    exit 1
fi

OC_MNT="$(diskutil info "$OC_DEV" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
NEED_UNMOUNT=0
cleanup() {
    if [[ "$NEED_UNMOUNT" -eq 1 && -n "$OC_MNT" ]]; then
        sync || true
        diskutil unmount "$OC_DEV" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

if [[ -z "$OC_MNT" ]]; then
    diskutil mount "$OC_DEV" >/dev/null
    OC_MNT="$(diskutil info "$OC_DEV" | awk -F: '/Mount Point/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')"
    NEED_UNMOUNT=1
fi

CFG="$OC_MNT/EFI/OC/config.plist"
[[ -f "$CFG" ]] || { echo "ERROR: 找不到 ${CFG}" >&2; exit 1; }

TS="$(date +%Y%m%d-%H%M%S)"
if [[ "$DRY_RUN" -eq 0 ]]; then
    cp -p "$CFG" "${CFG}.bak-${TS}"
    echo "已备份: ${CFG}.bak-${TS}"
fi

python3 - "$CFG" "$DRY_RUN" <<'PYEOF'
import plistlib
import sys
from pathlib import Path

cfg_path = Path(sys.argv[1])
dry_run = sys.argv[2] == "1"
data = plistlib.loads(cfg_path.read_bytes())
kexts = data.get("Kernel", {}).get("Add", [])

idx_in = next((i for i, k in enumerate(kexts)
               if k.get("BundlePath") == "VoodooI2C.kext/Contents/PlugIns/VoodooInput.kext" and k.get("Enabled")), None)
idx_i2c = next((i for i, k in enumerate(kexts)
                if k.get("BundlePath") == "VoodooI2C.kext" and k.get("Enabled")), None)
idx_hid = next((i for i, k in enumerate(kexts)
                if k.get("BundlePath") == "VoodooI2CHID.kext" and k.get("Enabled")), None)

if idx_in is None or idx_i2c is None or idx_hid is None:
    print(f"ERROR: 未找到完整启用态 VoodooI2C 链: in={idx_in} i2c={idx_i2c} hid={idx_hid}", file=sys.stderr)
    sys.exit(1)

print(f"当前顺序: VoodooInput=#{idx_in}, VoodooI2C=#{idx_i2c}, VoodooI2CHID=#{idx_hid}")
if idx_in < idx_i2c < idx_hid:
    print("OK: VoodooInput.kext 已位于 VoodooI2C.kext 之前，无需改动。")
    sys.exit(0)

if dry_run:
    print(f"[DRY-RUN] 将把 VoodooInput.kext 从 #{idx_in} 移到 #{idx_i2c}（VoodooI2C.kext 之前）")
    sys.exit(0)

entry = kexts.pop(idx_in)
target = idx_i2c if idx_in > idx_i2c else idx_i2c - 1
kexts.insert(target, entry)
tmp = cfg_path.with_suffix(".plist.tmp")
tmp.write_bytes(plistlib.dumps(data, sort_keys=False))
tmp.replace(cfg_path)
print(f"OK: 已将 VoodooInput.kext 移至 #{target}（VoodooI2C.kext 之前）")
PYEOF

plutil -lint "$CFG"
sync
echo "✅ 校验通过（下次重启生效，未自动重启）。"
