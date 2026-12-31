#!/usr/bin/env python3
"""Check / upgrade OpenCore to the newest official release, then re-validate.

Usage:
    python tools/update_opencore.py            # report only
    python tools/update_opencore.py --apply    # download + replace + validate

Replaces only the bootloader, UEFI drivers and OpenShell tool. Kexts and
config.plist are left untouched; ocvalidate is re-run afterwards because a new
OpenCore can introduce schema changes.
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import fetch_components as f  # noqa: E402

MANIFEST = os.path.join(ROOT, "EFI", "components-manifest.json")
OCVALIDATE = os.path.join(ROOT, "tools", "upstream-utils", "ocvalidate.exe")
CONFIG = os.path.join(ROOT, "EFI", "OC", "config.plist")

DRIVERS = {"OpenRuntime.efi", "OpenHfsPlus.efi", "ResetNvramEntry.efi",
           "OpenCanopy.efi"}


def current():
    try:
        m = json.load(open(MANIFEST, encoding="utf-8"))
        for x in m:
            if x.get("component") == "OpenCore":
                return x.get("tag")
    except (OSError, json.JSONDecodeError):
        pass
    return None


def latest():
    rel = json.loads(f.gh(["api",
                           "repos/acidanthera/OpenCorePkg/releases/latest"]))
    asset = next(a for a in rel["assets"]
                 if "RELEASE" in a["name"] and a["name"].endswith(".zip"))
    return rel["tag_name"], asset, rel.get("published_at")


def apply(tag, asset):
    zp = os.path.join(ROOT, "downloads", asset["name"])
    os.makedirs(os.path.dirname(zp), exist_ok=True)
    f.curl(asset["url"], zp, accept="application/octet-stream")
    with zipfile.ZipFile(zp) as z:
        for n in z.namelist():
            base = os.path.basename(n)
            out = None
            if n.startswith("X64/EFI/OC/Drivers/") and base in DRIVERS:
                out = os.path.join(ROOT, "EFI", "OC", "Drivers", base)
            elif n == "X64/EFI/OC/OpenCore.efi":
                out = os.path.join(ROOT, "EFI", "OC", "OpenCore.efi")
            elif n == "X64/EFI/BOOT/BOOTx64.efi":
                out = os.path.join(ROOT, "EFI", "BOOT", "BOOTx64.efi")
            elif n == "X64/EFI/OC/Tools/OpenShell.efi":
                out = os.path.join(ROOT, "EFI", "OC", "Tools", "OpenShell.efi")
            elif n.startswith("Utilities/ocvalidate/") and base == "ocvalidate.exe":
                out = OCVALIDATE
            elif n.startswith("Utilities/macserial/") and base == "macserial.exe":
                out = os.path.join(ROOT, "tools", "upstream-utils",
                                   "macserial.exe")
            if out:
                os.makedirs(os.path.dirname(out), exist_ok=True)
                with z.open(n) as s, open(out, "wb") as d:
                    shutil.copyfileobj(s, d)
                print("  updated", os.path.relpath(out, ROOT))
    # refresh manifest entry
    try:
        m = json.load(open(MANIFEST, encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        m = []
    m = [x for x in m if x.get("component") != "OpenCore"]
    m.append({"component": "OpenCore", "repo": "acidanthera/OpenCorePkg",
              "tag": tag})
    json.dump(m, open(MANIFEST, "w", encoding="utf-8"), indent=2,
              ensure_ascii=False)


def validate():
    r = subprocess.run([OCVALIDATE, CONFIG], capture_output=True, text=True)
    print(r.stdout.strip())
    return r.returncode == 0 and "No issues found" in r.stdout


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--apply", action="store_true")
    a = ap.parse_args()
    cur = current()
    tag, asset, pub = latest()
    print(f"current : {cur}")
    print(f"latest  : {tag}  (published {pub})")
    if cur == tag:
        print("already on the newest official release")
        return 0 if validate() else 1
    if not a.apply:
        print("run with --apply to upgrade")
        return 0
    apply(tag, asset)
    ok = validate()
    print("validation:", "PASS" if ok else "FAIL — review schema changes")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
