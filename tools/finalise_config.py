#!/usr/bin/env python3
"""Finalise config.honor-bri.plist into a bootable, machine-correct config.

Applies only changes justified by data dumped from this machine:
  * SMBIOS      : real generated MacBookPro16,1 identifiers (macserial)
  * DeviceProps : NVMe built-in markers moved to THIS box's PCI paths
  * Booter      : DevirtualiseMmio off + whitelist cleared (upstream addresses
                  belong to a different FCH layout: 0xFD000000 vs our 0xFED80000)
  * Misc        : ScanPolicy 0 for first bring-up; OpenShell added as auxiliary
  * Kernel/Add  : drop entries whose bundles we do not ship; HoRNDIS off
                  (upstream ships it as a system .pkg, not an EFI kext)
"""
import json
import os
import plistlib
import secrets
import struct
import subprocess
import sys
import uuid

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CFG = os.path.join(ROOT, "EFI", "config.honor-bri.plist")
KEXTS = os.path.join(ROOT, "EFI", "OC", "Kexts")
MACSERIAL = os.path.join(ROOT, "downloads", "oc", "Utilities", "macserial",
                         "macserial.exe")

# Verified from Windows DEVPKEY_Device_LocationPaths on the reference run:
#   two NVMe drives at PCI root 0, device 01.02 and 02.04 (\_SB.PCI0.GPP1/GPP8.NVME)
# NOTE: the per-machine NVMe built-in markers were removed before open
# sourcing - they disclosed how many drives this machine has. Add your own
# paths here if you want NVMeFix's built-in marker on your own hardware.
NVME_PATHS = []
# AMD HD Audio controller 1022:15E3 = GP17 function 6 (same path as upstream)
AUDIO_PATH = "PciRoot(0x0)/Pci(0x8,0x1)/Pci(0x0,0x6)"
# Upstream WUJIE14 NVMe path that does not exist on this machine
FOREIGN_NVME = "PciRoot(0x0)/Pci(0x2,0x2)/Pci(0x0,0x0)"

# Machine-derived MMIO candidates, kept for documentation / later experiments
MMIO_CANDIDATES = [
    {"Address": 0xFED80000, "Comment": "HONOR FCH/SPI (\\_SB.SMIC, 8 MiB)"},
    {"Address": 0xFEE00000, "Comment": "LAPIC (architectural, 4 KiB)"},
    {"Address": 0xFE0B0000, "Comment": "EC ERAM/SMA2 window"},
]


def gen_smbios():
    out = subprocess.run([MACSERIAL, "-m", "MacBookPro16,1", "-n", "1"],
                         capture_output=True, text=True).stdout.strip()
    line = [l for l in out.splitlines() if "|" in l][-1]
    serial, mlb = [s.strip() for s in line.split("|")[:2]]
    # locally-administered unicast MAC: never the machine's real NIC address
    rom = bytes([0x02]) + secrets.token_bytes(5)
    return serial, mlb, str(uuid.uuid4()).upper(), rom


def main():
    c = plistlib.load(open(CFG, "rb"))
    log = []

    serial, mlb, suid, rom = gen_smbios()
    g = c["PlatformInfo"]["Generic"]
    # keep previously generated identifiers so re-runs do not churn serials
    if g.get("SystemSerialNumber", "").startswith("REDACTED") or \
            not g.get("SystemSerialNumber"):
        g["SystemSerialNumber"] = serial
        g["MLB"] = mlb
        g["SystemUUID"] = suid
        g["ROM"] = rom
        log.append(("SMBIOS", "generated MacBookPro16,1 serial/MLB/UUID/ROM "
                              "(ROM is a random locally-administered MAC, "
                              "NOT this machine's real NIC address)"))
    else:
        log.append(("SMBIOS", "kept existing generated identifiers"))

    dp = c["DeviceProperties"]["Add"]
    if FOREIGN_NVME in dp:
        del dp[FOREIGN_NVME]
        log.append(("DeviceProperties", f"removed foreign NVMe path "
                                        f"{FOREIGN_NVME}"))
    for p in NVME_PATHS:
        dp[p] = {"built-in": b"\x01"}
        log.append(("DeviceProperties", f"built-in marker on real NVMe {p}"))
    if not NVME_PATHS:
        log.append(("DeviceProperties", "no per-machine NVMe markers "
                                        "(redacted for open source)"))
    if AUDIO_PATH in dp:
        log.append(("DeviceProperties", f"audio layout-id kept at {AUDIO_PATH}"))

    c["Booter"]["Quirks"]["DevirtualiseMmio"] = False
    c["Booter"]["MmioWhitelist"] = []
    log.append(("Booter", "DevirtualiseMmio=False, MmioWhitelist cleared: "
                          "upstream 0xFD000000/0xFEE01000 do not match this "
                          "machine (FCH is at 0xFED80000)"))

    c["Misc"]["Security"]["ScanPolicy"] = 0
    log.append(("Misc", "ScanPolicy=0 for first bring-up (auto-detect "
                        "Windows + macOS installer; tighten later)"))

    tools = c["Misc"].setdefault("Tools", [])
    tools[:] = [t for t in tools if t.get("Path") != "OpenShell.efi"]
    tools.append({
        "Arguments": "",
        "Auxiliary": True,
        "Comment": "OpenShell for debugging",
        "Enabled": True,
        "Flavour": "OpenShell:UEFIShell:Shell",
        "FullNvramAccess": False,
        "Name": "OpenShell",
        "Path": "OpenShell.efi",
        "RealPath": False,
        "TextMode": False,
    })
    log.append(("Misc", "added OpenShell.efi as auxiliary tool "
                        "(OpenCore 1.0.8 Tools schema)"))

    c["UEFI"]["Audio"]["AudioDevice"] = AUDIO_PATH
    log.append(("UEFI", f"AudioDevice path corrected to {AUDIO_PATH} "
                        f"(AudioSupport stays False)"))

    kept, dropped = [], []
    for k in c["Kernel"]["Add"]:
        bp = k["BundlePath"]
        if bp == "HoRNDIS.kext":
            k["Enabled"] = False
            log.append(("Kernel", "HoRNDIS disabled: upstream ships a system "
                                  ".pkg installer, not an EFI kext"))
        if os.path.isdir(os.path.join(KEXTS, bp)):
            kept.append(k)
        else:
            dropped.append(bp)
    c["Kernel"]["Add"] = kept
    log.append(("Kernel", f"removed {len(dropped)} entries with no bundle: "
                          + ", ".join(dropped)))

    acpi = []
    for name, en, cm in [
        ("SSDT-USBX.aml", True, "USB power properties (no USBX in this DSDT)"),
        ("SSDT-KBD-CID.aml", True, "KBC0 _HID=FUJ7401 has no _CID; add PNP0303"),
        ("SSDT-USB-Reset.aml", True, "upstream table; RHUB paths identical here"),
        ("SSDT-ALS0.aml", False, "optional dummy ALS; enable if slider misbehaves"),
    ]:
        p = os.path.join(ROOT, "EFI", "ACPI", name)
        if os.path.isfile(p):
            acpi.append({"Comment": cm, "Enabled": en, "Path": name})
    c["ACPI"]["Add"] = acpi
    log.append(("ACPI", "Add = " + ", ".join(a["Path"] for a in acpi)))

    with open(CFG, "wb") as f:
        plistlib.dump(c, f)
    with open(os.path.join(ROOT, "EFI", "finalise-log.json"), "w",
              encoding="utf-8") as f:
        json.dump([{"area": a, "detail": b} for a, b in log], f,
                  indent=2, ensure_ascii=False)
    with open(os.path.join(ROOT, "EFI", "mmio-candidates.json"), "w",
              encoding="utf-8") as f:
        json.dump({"note": "Only if you later re-enable DevirtualiseMmio. "
                           "Derived from this machine's DSDT operation "
                           "regions; unverified on macOS.",
                   "candidates": MMIO_CANDIDATES}, f, indent=2)

    for a, b in log:
        print(f"  [{a}] {b}")
    print(f"\nSMBIOS: {c['PlatformInfo']['Generic']['SystemProductName']}  "
          f"serial={serial}  MLB={mlb}")
    print(f"enabled kexts: {sum(1 for k in kept if k.get('Enabled'))}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
