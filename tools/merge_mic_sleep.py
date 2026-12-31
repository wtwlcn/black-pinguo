#!/usr/bin/env python3
"""Merge the community AMD ACP microphone and S4 sleep solution into the EFI.

Sources (both archived under community/ and verified on Phoenix 1002:1900 class hardware):
  * Mic   : bbbbrt/mechrevo-wujie14pro-7840hs-780m-hackintosh-efi -> AMDMicrophone.kext
            (ACP 6.3 Phoenix branch, 7840HS / Tahoe 26.7.3 tested)
  * Sleep : yuyufeimike-commits/MECHREVO-Xingyao14-255-780M... -> SSDT-S3-FAKE.aml + PhxSleepPolicy.kext
            (1002:1900 Phoenix, Tahoe 26.6.2; deployed + static-verified, not sleep-tested yet)

Changes applied to config.plist:
  * ACPI -> Add           : SSDT-S3-FAKE.aml (Darwin-only _S3)
  * Kernel -> Add         : PhxSleepPolicy.kext (enabled, after Lilu)
  * Kernel -> Add         : AMDMicrophone.kext (DISABLED: needs /Library/Extensions
                            because IOAudioFamily loads late on Tahoe; see community/README.md)
  * Misc -> Boot          : HibernateMode = Auto
  * Booter -> Quirks      : DiscardHibernateMap = True

Idempotent. Does not touch SMBIOS identifiers.
"""
import os
import plistlib
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CFG = os.path.join(ROOT, "EFI", "OC", "config.plist")
KEXTS = os.path.join(ROOT, "EFI", "OC", "Kexts")
ACPI = os.path.join(ROOT, "EFI", "OC", "ACPI")

S3_SSDT = "SSDT-S3-FAKE.aml"
SLEEP_KEXT = "PhxSleepPolicy.kext"
MIC_KEXT = "AMDMicrophone.kext"


def add_acpi(c, log):
    entries = c["ACPI"]["Add"]
    if any(e.get("Path") == S3_SSDT for e in entries):
        log.append(("ACPI/Add", f"{S3_SSDT} already present"))
        return
    entries.append({
        "Comment": "fake _S3 for Darwin (S4 hibernate on firmware without S3)",
        "Enabled": True,
        "Path": S3_SSDT,
    })
    log.append(("ACPI/Add", f"added {S3_SSDT} (Darwin-only _S3)"))


def add_kext(c, log):
    add = c["Kernel"]["Add"]
    present = {e["BundlePath"] for e in add}

    if SLEEP_KEXT not in present:
        if not os.path.isdir(os.path.join(KEXTS, SLEEP_KEXT)):
            raise SystemExit(f"missing bundle: {SLEEP_KEXT}")
        idx = next((i for i, e in enumerate(add)
                    if e["BundlePath"] == "Lilu.kext"), -1)
        add.insert(idx + 1, {
            "Arch": "x86_64",
            "BundlePath": SLEEP_KEXT,
            "Comment": "PhxSleepPolicy 1.0.0 (only allows kTypeHibernate; S4 sleep)",
            "Enabled": True,
            "ExecutablePath": "Contents/MacOS/PhxSleepPolicy",
            "MaxKernel": "",
            "MinKernel": "",
            "PlistPath": "Contents/Info.plist",
        })
        log.append(("Kernel/Add", f"inserted {SLEEP_KEXT} after Lilu (enabled)"))

    if MIC_KEXT not in present:
        if not os.path.isdir(os.path.join(KEXTS, MIC_KEXT)):
            raise SystemExit(f"missing bundle: {MIC_KEXT}")
        add.append({
            "Arch": "x86_64",
            "BundlePath": MIC_KEXT,
            "Comment": "AMDMicrophone ACP 6.3 Phoenix - DISABLED: install to "
                       "/Library/Extensions instead (IOAudioFamily loads late)",
            "Enabled": False,
            "ExecutablePath": "Contents/MacOS/AMDMicrophone",
            "MaxKernel": "",
            "MinKernel": "25.0.0",
            "PlistPath": "Contents/Info.plist",
        })
        log.append(("Kernel/Add",
                    f"added {MIC_KEXT} (disabled; install to /Library/Extensions)"))


def main():
    c = plistlib.load(open(CFG, "rb"))
    log = []

    add_acpi(c, log)
    add_kext(c, log)

    boot = c["Misc"]["Boot"]
    if boot.get("HibernateMode") != "Auto":
        boot["HibernateMode"] = "Auto"
        log.append(("Misc/Boot", "HibernateMode = Auto"))
    else:
        log.append(("Misc/Boot", "HibernateMode already Auto"))

    q = c["Booter"]["Quirks"]
    if not q.get("DiscardHibernateMap"):
        q["DiscardHibernateMap"] = True
        log.append(("Booter/Quirks", "DiscardHibernateMap = True"))
    else:
        log.append(("Booter/Quirks", "DiscardHibernateMap already True"))

    with open(CFG, "wb") as f:
        plistlib.dump(c, f)

    src_copy = os.path.join(ROOT, "EFI", "config.honor-bri.plist")
    if os.path.isfile(src_copy) and os.path.abspath(src_copy) != os.path.abspath(CFG):
        with open(src_copy, "wb") as f:
            plistlib.dump(c, f)

    for a, b in log:
        print(f"  [{a}] {b}")
    print(f"enabled kexts: {sum(1 for k in c['Kernel']['Add'] if k.get('Enabled'))}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
