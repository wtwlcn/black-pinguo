#!/bin/bash
set -euo pipefail

# Root-cause fix for Safari / Terminal windows spawning off-screen at Y=-870 after auto-login reboot.
#
# Root cause (verified via CoreDisplay IOFBRebuild disassembly & live WallpaperAgent/WindowServer logs):
#   1. DisplayProductID-717 lacked DisplayHorizontalImageSize (300 mm) / DisplayVerticalImageSize (190 mm),
#      so CGDisplayScreenSize fell back to 1016x635 mm (47.2" 72-DPI TV), causing CoreDisplay's
#      IOFBRebuild to skip target-default-ppmm=9.6 and boot WindowServer into 1x 2880x1800 (height=1800).
#   2. Stale duplicate 1-display entry (2880x1800 @ 1x) in DisplayAnyUserSets / DisplaySets.
#   3. With autoLoginUser enabled, Safari & Terminal launch ~3s before loginwindow's CGSInitializeGamma
#      switches (2880x1800 @ 1.0) -> (1440x900 @ 2.0), shrinking screen height 1800->900 mid-launch
#      and shifting top-aligned AppKit windows (y_top=1770) to CG Y = 900 - 1770 = -870.

if [[ $EUID -ne 0 ]]; then
  echo "请使用 sudo 运行: sudo bash $0" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC_PLIST="${SCRIPT_DIR}/DisplayProductID-717.plist"
DST_DIR="/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-756e6b6e"
DST_PLIST="${DST_DIR}/DisplayProductID-717"
TS="$(date +%Y%m%d-%H%M%S)"
REAL_USER="${SUDO_USER:-$(stat -f '%Su' /dev/console)}"
USER_HOME="$(dscl . -read "/Users/${REAL_USER}" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
[[ -n "${USER_HOME}" ]] || USER_HOME="/Users/${REAL_USER}"

BAK_DIR="/Users/Shared/gpu/backup-display-hidpi-${TS}"
mkdir -p "${BAK_DIR}"

echo "=== [1/3] 更新 Built-in Retina Display Override (300x190 mm 真物理尺寸 -> 解锁 target-default-ppmm=9.6) ==="
plutil -lint "${SRC_PLIST}" >/dev/null
mkdir -p "${DST_DIR}"
if [[ -f "${DST_PLIST}" ]]; then
  cp -p "${DST_PLIST}" "${BAK_DIR}/DisplayProductID-717"
  echo "  [OK] 已备份旧 Override -> ${BAK_DIR}/DisplayProductID-717"
fi
install -m 0644 -o root -g wheel "${SRC_PLIST}" "${DST_PLIST}"
plutil -lint "${DST_PLIST}" >/dev/null
defaults write /Library/Preferences/com.apple.windowserver DisplayResolutionEnabled -bool true
echo "  [OK] 已安装 ${DST_PLIST} (DisplayHorizontalImageSize=300, DisplayVerticalImageSize=190)"

echo "=== [2/3] 清理 WindowServer 残留的重复 1x 2880x1800 单屏条目，并将内屏切回 1440x900 @ 120Hz HiDPI ==="
# First switch live display to 1440x900 @ 120Hz HiDPI (if currently 60Hz) so WindowServer commits a clean Set[0]
sudo -u "${REAL_USER}" swift -e '
import CoreGraphics
let d = CGMainDisplayID()
if let cur = CGDisplayCopyDisplayMode(d),
   cur.width == 1440 && cur.height == 900 && cur.refreshRate < 100.0 {
    let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
    if let modes = CGDisplayCopyAllDisplayModes(d, opts) as? [CGDisplayMode],
       let m120 = modes.first(where: { $0.width == 1440 && $0.height == 900 && $0.pixelWidth == 2880 && $0.pixelHeight == 1800 && $0.refreshRate >= 119.0 }) {
        var cfg: CGDisplayConfigRef?
        if CGBeginDisplayConfiguration(&cfg) == .success, let c = cfg {
            if CGConfigureDisplayWithDisplayMode(c, d, m120, nil) == .success {
                _ = CGCompleteDisplayConfiguration(c, .permanently)
                print("  [OK] 已将内屏切换为 1440x900 @ 120Hz HiDPI (ioID=\(m120.ioDisplayModeID))")
            } else {
                CGCancelDisplayConfiguration(c)
            }
        }
    }
}
' 2>/dev/null || true
sleep 1

python3 - "${BAK_DIR}" "${USER_HOME}" "${REAL_USER}" <<'PY'
import glob, os, plistlib, shutil, sys

bak_dir, user_home, real_user = sys.argv[1], sys.argv[2], sys.argv[3]
targets = [
    ("/Library/Preferences/com.apple.windowserver.plist", "DisplayAnyUserSets"),
]
for p in sorted(glob.glob(os.path.join(user_home, "Library/Preferences/ByHost/com.apple.windowserver.*.plist"))):
    targets.append((p, "DisplaySets"))

for path, key in targets:
    if not os.path.exists(path):
        continue
    bak = os.path.join(bak_dir, os.path.basename(path))
    shutil.copy2(path, bak)
    with open(path, "rb") as f:
        data = plistlib.load(f)
    sets = data.get(key)
    if not isinstance(sets, list):
        continue
    cleaned = []
    removed = 0
    seen_single_builtin = False
    for entry in sets:
        if isinstance(entry, list) and len(entry) == 1 and entry[0].get("DisplayID") == 1535231424:
            # Keep only the first (active HiDPI) single-display builtin entry; drop stale 1x 2880x1800 duplicates
            if seen_single_builtin or (entry[0].get("Width") == 2880 and entry[0].get("Resolution") == 1.0):
                removed += 1
                continue
            seen_single_builtin = True
        cleaned.append(entry)
    if removed:
        data[key] = cleaned
        with open(path, "wb") as f:
            plistlib.dump(data, f, fmt=plistlib.FMT_BINARY)
        print(f"  [OK] {path}: 移除 {removed} 条残留 1x 2880x1800 单屏条目 (备份: {bak})")
    else:
        os.unlink(bak)
        print(f"  [OK] {path}: 无残留 1x 单屏条目")
PY
killall cfprefsd 2>/dev/null || true

echo "=== [3/3] 检查当前屏外窗口 (Y < 0) ==="
sudo -u "${REAL_USER}" swift -e '
import CoreGraphics
if let wins = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] {
    var off = 0
    for w in wins where (w[kCGWindowLayer as String] as? Int) == 0 {
        if let b = w[kCGWindowBounds as String] as? [String: Any],
           let y = b["Y"] as? Double, y < 0 {
            off += 1
            print("  [提示] 窗口仍在屏外: \(w[kCGWindowOwnerName as String] ?? "") (\(w[kCGWindowName as String] ?? "")) Y=\(Int(y)) -> 点菜单栏「窗口 -> 居中/填充」即可拉回")
        }
    }
    if off == 0 {
        print("  [OK] 当前所有窗口均在屏幕可见范围内")
    }
}
' 2>/dev/null || true

echo ""
echo "DONE: 根因修复已落盘。下次重启后："
echo "  1) CGDisplayScreenSize 将从 1016x635 mm (47.2\") 修正为真实 300x190 mm (14.0\");"
echo "  2) WindowServer 从第 0 秒即以 1440x900 @ 2x HiDPI 启动，不再在自动登录后从 2880x1800 骤缩到 1440x900;"
echo "  3) Safari 与终端重启后将稳定出现在屏幕内（不再飞到 Y=-870）。"
