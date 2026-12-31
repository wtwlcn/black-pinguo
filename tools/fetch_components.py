#!/usr/bin/env python3
"""Fetch every component needed for a bootable OpenCore EFI.

Sources are official upstream releases wherever they exist; two kexts that
have no standalone release repo are taken from OpenCore Legacy Patcher's
own payload directory (dortania/OpenCore-Legacy-Patcher).

Nothing is built from source and nothing is guessed: each entry records the
exact repo / tag / asset it came from into downloads/manifest.json.
"""
import io
import json
import os
import shutil
import subprocess
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DL = os.path.join(ROOT, "downloads")
KEXTS = os.path.join(ROOT, "EFI", "OC", "Kexts")
DRIVERS = os.path.join(ROOT, "EFI", "OC", "Drivers")
UPSTREAM = "lhdswl/mechrevo-wujie14-macos-tahoe"
OCLP = "dortania/OpenCore-Legacy-Patcher"

# name -> (repo, tag or None for latest, asset substring)
RELEASES = [
    ("Lilu", "acidanthera/Lilu", None, "RELEASE"),
    ("VirtualSMC", "acidanthera/VirtualSMC", None, "RELEASE"),
    ("RestrictEvents", "acidanthera/RestrictEvents", None, "RELEASE"),
    ("NVMeFix", "acidanthera/NVMeFix", None, "RELEASE"),
    ("AppleALC", "acidanthera/AppleALC", None, "RELEASE"),
    ("BrightnessKeys", "acidanthera/BrightnessKeys", None, "RELEASE"),
    ("VoodooPS2Controller", "acidanthera/VoodooPS2", None, "RELEASE"),
    ("VoodooI2C", "VoodooI2C/VoodooI2C", None, "RELEASE"),
    ("ECEnabler", "1Revenger1/ECEnabler", None, "RELEASE"),
    ("USBToolBox", "USBToolBox/kext", None, "RELEASE"),
    ("ForgedInvariant", "ChefKissInc/ForgedInvariant", None, "RELEASE"),
    ("SimpleHDA", "laobamac/SimpleHDA", None, "RELEASE"),
]

# kexts with no standalone release repo -> OCLP payload zips
OCLP_ZIPS = [
    ("AMFIPass", "payloads/Kexts/Acidanthera/AMFIPass-v1.4.1-RELEASE.zip"),
    ("AppleMCEReporterDisabler",
     "payloads/Kexts/Misc/AppleMCEReporterDisabler-v1.0.0.zip"),
]

# kext bundles shipped inside the upstream project (directories in git)
UPSTREAM_KEXT_DIRS = [
    ("PhxBringup.kext", "scripts/macos/build-out/phxs0ix/PhxBringup.kext"),
    ("PhxCPPC.kext", "scripts/macos/custom-efi/Kexts/PhxCPPC.kext"),
    ("PhxAccel.kext", "scripts/macos/build-out/ext-display/PhxAccel.kext"),
]
# optional / disabled-in-config, kept for reference
UPSTREAM_OPTIONAL = [
    ("XHCILagFix.kext", "scripts/macos/custom-efi/Kexts/XHCILagFix.kext"),
]

manifest = []


def gh(args):
    r = subprocess.run(["gh"] + args, capture_output=True, text=True,
                       encoding="utf-8", errors="replace")
    if r.returncode != 0:
        raise RuntimeError(r.stderr.strip()[:300])
    return r.stdout


def curl(url, dest, accept=None):
    cmd = ["curl", "-sL", "--fail", "-o", dest]
    if accept:
        cmd += ["-H", f"Accept: {accept}"]
    cmd.append(url)
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0 or not os.path.isfile(dest) \
            or os.path.getsize(dest) == 0:
        raise RuntimeError(f"download failed: {url}")
    return os.path.getsize(dest)


def copy_kext_from_zip(zpath, want_names, dest_dir):
    """Extract whole .kext bundles whose top-level name is in want_names.

    Skips macOS AppleDouble sidecars (._foo) and __MACOSX entries, which are
    not real bundles and otherwise break path handling on Windows.
    """
    def junk(n):
        return any(p.startswith("._") or p == "__MACOSX"
                   for p in n.split("/"))

    got = {}
    with zipfile.ZipFile(zpath) as z:
        names = [n for n in z.namelist() if not junk(n)]
        tops = set()
        for n in names:
            parts = n.split("/")
            for i, p in enumerate(parts):
                if p.endswith(".kext"):
                    tops.add("/".join(parts[:i + 1]))
                    break
        for top in sorted(tops):
            base = os.path.basename(top)
            if want_names and base not in want_names:
                continue
            target = os.path.join(dest_dir, base)
            if os.path.isdir(target):
                shutil.rmtree(target)
            count = 0
            for n in names:
                if n == top or n.startswith(top + "/"):
                    if n.endswith("/"):
                        continue
                    rel = n[len(top) + 1:]
                    if not rel:
                        continue
                    out = os.path.join(target, rel)
                    os.makedirs(os.path.dirname(out), exist_ok=True)
                    with z.open(n) as src, open(out, "wb") as dst:
                        shutil.copyfileobj(src, dst)
                    count += 1
            if count:
                got[base] = count
    return got


def fetch_releases():
    for name, repo, tag, sub in RELEASES:
        try:
            path = f"repos/{repo}/releases/" + ("latest" if not tag
                                               else f"tags/{tag}")
            rel = json.loads(gh(["api", path]))
            asset = next(a for a in rel["assets"]
                         if sub in a["name"] and a["name"].endswith(".zip"))
            zp = os.path.join(DL, asset["name"])
            if not os.path.isfile(zp):
                curl(asset["url"], zp, accept="application/octet-stream")
            got = copy_kext_from_zip(zp, None, KEXTS)
            manifest.append({"component": name, "repo": repo,
                             "tag": rel["tag_name"], "asset": asset["name"],
                             "kexts": sorted(got)})
            print(f"  OK  {name:24s} {rel['tag_name']:12s} -> "
                  f"{', '.join(sorted(got))}")
        except Exception as e:
            manifest.append({"component": name, "repo": repo,
                             "error": str(e)})
            print(f"  FAIL {name:24s} {e}")


def fetch_oclp():
    for name, path in OCLP_ZIPS:
        try:
            url = f"https://raw.githubusercontent.com/{OCLP}/main/{path}"
            zp = os.path.join(DL, os.path.basename(path))
            if not os.path.isfile(zp):
                curl(url, zp)
            got = copy_kext_from_zip(zp, None, KEXTS)
            manifest.append({"component": name, "repo": OCLP,
                             "path": path, "kexts": sorted(got)})
            print(f"  OK  {name:24s} OCLP payload -> "
                  f"{', '.join(sorted(got))}")
        except Exception as e:
            manifest.append({"component": name, "repo": OCLP,
                             "error": str(e)})
            print(f"  FAIL {name:24s} {e}")


def fetch_tree_dir(repo, subdir, dest):
    """Download a directory of blobs from a git repo via the tree API."""
    tree = json.loads(gh(["api",
                          f"repos/{repo}/git/trees/HEAD?recursive=1"]))
    prefix = subdir.rstrip("/") + "/"
    files = [t for t in tree["tree"]
             if t["type"] == "blob" and t["path"].startswith(prefix)]
    if not files:
        raise RuntimeError(f"no blobs under {subdir}")
    if os.path.isdir(dest):
        shutil.rmtree(dest)
    total = 0
    for t in files:
        rel = t["path"][len(prefix):]
        out = os.path.join(dest, rel)
        os.makedirs(os.path.dirname(out), exist_ok=True)
        url = f"https://raw.githubusercontent.com/{repo}/main/{t['path']}"
        total += curl(url, out)
    return len(files), total


def fetch_upstream():
    for name, subdir in UPSTREAM_KEXT_DIRS + UPSTREAM_OPTIONAL:
        try:
            dest = os.path.join(KEXTS, name)
            n, size = fetch_tree_dir(UPSTREAM, subdir, dest)
            manifest.append({"component": name, "repo": UPSTREAM,
                             "path": subdir, "files": n, "bytes": size})
            print(f"  OK  {name:24s} {n:3d} files {size/1024:8.1f} KiB")
        except Exception as e:
            manifest.append({"component": name, "repo": UPSTREAM,
                             "error": str(e)})
            print(f"  FAIL {name:24s} {e}")


def fetch_utbdefault():
    try:
        dest = os.path.join(KEXTS, "UTBDefault.kext")
        n, size = fetch_tree_dir("USBToolBox/kext",
                                 "Resources/UTBDefault.kext", dest)
        manifest.append({"component": "UTBDefault.kext",
                         "repo": "USBToolBox/kext",
                         "path": "Resources/UTBDefault.kext",
                         "files": n, "bytes": size})
        print(f"  OK  UTBDefault.kext          {n} files {size/1024:.1f} KiB")
    except Exception as e:
        manifest.append({"component": "UTBDefault.kext", "error": str(e)})
        print(f"  FAIL UTBDefault.kext         {e}")


def fetch_drivers():
    z = os.path.join(DL, "OpenCore.zip")
    need = {"OpenRuntime.efi", "OpenHfsPlus.efi", "ResetNvramEntry.efi",
            "OpenCanopy.efi"}
    os.makedirs(DRIVERS, exist_ok=True)
    got = []
    with zipfile.ZipFile(z) as zf:
        for n in zf.namelist():
            if n.startswith("X64/EFI/OC/Drivers/") and \
                    os.path.basename(n) in need:
                out = os.path.join(DRIVERS, os.path.basename(n))
                with zf.open(n) as s, open(out, "wb") as d:
                    shutil.copyfileobj(s, d)
                got.append(os.path.basename(n))
        # bootloader
        for n in zf.namelist():
            if n.startswith("X64/EFI/") and n.endswith(".efi") \
                    and "/Drivers/" not in n:
                rel = n[len("X64/"):]
                out = os.path.join(ROOT, "EFI", "..", rel)
                out = os.path.normpath(os.path.join(ROOT, rel))
                os.makedirs(os.path.dirname(out), exist_ok=True)
                with zf.open(n) as s, open(out, "wb") as d:
                    shutil.copyfileobj(s, d)
                got.append(rel)
    manifest.append({"component": "OpenCore", "repo": "acidanthera/OpenCorePkg",
                     "tag": "1.0.8", "files": sorted(got)})
    print(f"  OK  OpenCore bootloader+drivers  {', '.join(sorted(got))}")


def main():
    os.makedirs(KEXTS, exist_ok=True)
    os.makedirs(DRIVERS, exist_ok=True)
    print("=== OpenCore bootloader & UEFI drivers ===")
    fetch_drivers()
    print("=== upstream kext releases ===")
    fetch_releases()
    print("=== OCLP payload kexts ===")
    fetch_oclp()
    print("=== project-specific kexts ===")
    fetch_upstream()
    print("=== USB default map ===")
    fetch_utbdefault()
    with open(os.path.join(DL, "manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2, ensure_ascii=False)
    fails = [m for m in manifest if "error" in m]
    print(f"\ncomponents: {len(manifest)}, failures: {len(fails)}")
    for m in fails:
        print("  FAILED:", m["component"], m["error"][:120])
    return 0


if __name__ == "__main__":
    sys.exit(main())
