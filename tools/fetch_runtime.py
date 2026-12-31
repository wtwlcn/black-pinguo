#!/usr/bin/env python3
"""Fetch the GPU firmware + runtime orchestration pieces missed in round 1.

These are functionally required, not optional:
  * hardware-profile/linux-firmware-wujie14/  -> PSP/GFX/SDMA/VCN/DMCUB microcode
    that PhxBringup loads to power up the GPU and display engine
  * scripts/macos/runtime/                   -> phxboot / kinst / vcnup / LaunchDaemons
  * scripts/macos/ext-display/               -> dmubboot / hdmid_wait / edp-on / fb1cfg
  * apps/WujieBar/                           -> menu-bar control centre
  * scripts/macos/*.sh                       -> install / rollback / driver switch

Records the upstream commit SHA so the version is pinned and auditable.
"""
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import fetch_components as f  # noqa: E402

R = "lhdswl/mechrevo-wujie14-macos-tahoe"

GROUPS = [
    ("firmware", "hardware-profile/linux-firmware-wujie14/"),
    ("runtime", "scripts/macos/runtime/"),
    ("ext-display", "scripts/macos/ext-display/"),
    ("wujiebar", "apps/WujieBar/"),
]
# top-level install / rollback / switch scripts (files directly under macos/)
SCRIPT_PREFIX = "scripts/macos/"


def main():
    sha = json.loads(f.gh(["api", f"repos/{R}/commits/main"]))["sha"]
    tree = json.loads(f.gh(["api", f"repos/{R}/git/trees/HEAD?recursive=1"]))
    blobs = [t for t in tree["tree"] if t["type"] == "blob"]
    out_root = os.path.join(ROOT, "post-install")
    manifest = {"upstream_repo": R, "upstream_commit": sha, "groups": []}

    for name, prefix in GROUPS:
        sel = [t for t in blobs if t["path"].startswith(prefix)]
        if not sel:
            print(f"  SKIP {name}: nothing matched")
            continue
        n = size = 0
        for t in sel:
            rel = t["path"][len(prefix):]
            dest = os.path.join(out_root, name, rel)
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            size += f.curl(
                f"https://raw.githubusercontent.com/{R}/{sha}/{t['path']}", dest)
            n += 1
        manifest["groups"].append({"name": name, "upstream_path": prefix,
                                   "files": n, "bytes": size})
        print(f"  OK  {name:14s} {n:3d} files {size/1024/1024:7.2f} MiB")

    # install / rollback / switch scripts sitting directly under scripts/macos/
    sel = [t for t in blobs
           if t["path"].startswith(SCRIPT_PREFIX)
           and t["path"].count("/") == 2
           and t["path"].endswith((".sh", ".py"))]
    n = size = 0
    for t in sel:
        rel = t["path"][len(SCRIPT_PREFIX):]
        dest = os.path.join(out_root, "upstream-scripts", rel)
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        size += f.curl(
            f"https://raw.githubusercontent.com/{R}/{sha}/{t['path']}", dest)
        n += 1
    manifest["groups"].append({"name": "upstream-scripts",
                               "upstream_path": SCRIPT_PREFIX,
                               "files": n, "bytes": size})
    print(f"  OK  upstream-scripts {n:3d} files {size/1024/1024:7.2f} MiB")

    with open(os.path.join(out_root, "manifest.json"), "w",
              encoding="utf-8") as fh:
        json.dump(manifest, fh, indent=2, ensure_ascii=False)
    print(f"\npinned upstream commit: {sha}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
