#!/usr/bin/env python3
"""Merge the community Wi-Fi/Bluetooth and SN6140 audio solution into the EFI.

Applies only changes backed by the machine facts dumped from HONOR BRI-XX:

  * Audio : replace official AppleALC 1.9.8 (no 14F1:1F87 entry) with
            chenhggu6475/Senary-SN6140-AppleALC-Hackintosh release
            SN6140-Test-v1 (CodecID 0x14F11F87, layout 15), set alcid=15.
  * Wi-Fi : add tianang051-art/WCN6855-macOS release v0.0.11 kexts
            (AirportWCN6855 matches this card's 0x110317cb), DeviceProperties
            for the Wi-Fi card, and the WCN6855 boot-args.
  * BT    : add the WCN6855 Bluetooth stack, plus a 0489:e0e1 personality
            (this machine's BT USB ID, classified BTUSB_QCA_WCN6855 by Linux
            btusb) to BluetoothWCN6855.kext's Info.plist.

Idempotent: safe to re-run. Does not touch SMBIOS identifiers.
"""
import json
import os
import plistlib
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CFG = os.path.join(ROOT, "EFI", "OC", "config.plist")
KEXTS = os.path.join(ROOT, "EFI", "OC", "Kexts")
BTLIST = os.path.join(KEXTS, "BluetoothWCN6855.kext", "Contents", "Info.plist")

GUID = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
# \_SB.PCI0.GPP6.WLAN: GPP6 _ADR=0x00020002 -> Pci(0x2,0x2), WLAN _ADR=0
WIFI_PATH = "PciRoot(0x0)/Pci(0x2,0x2)/Pci(0x0,0x0)"
AUDIO_LAYOUT = 15
AUDIO_LAYOUT_PATH = "PciRoot(0x0)/Pci(0x8,0x1)/Pci(0x0,0x6)"

# Order required by WCN6855-macOS INSTALL.txt: after Lilu, in this order
WCN_KEXTS = [
    ("BlueToolFixup.kext", "Contents/MacOS/BlueToolFixup", "",
     "BlueToolFixup 2.7.3 (WCN6855-macOS patched build)"),
    ("IntelBTPatcher.kext", "Contents/MacOS/IntelBTPatcher", "",
     "IntelBTPatcher 2.5.0 (WCN6855-macOS patched build)"),
    ("BluetoothWCN6855.kext", "Contents/MacOS/BluetoothWCN6855", "",
     "BluetoothWCN6855 1.1.0 (WCN6855 firmware loader)"),
    ("AirportWCN6855.kext", "Contents/MacOS/AirportWCN6855", "25.0.0",
     "AirportWCN6855 0.0.11 (native IO80211, 17cb:1103)"),
]

# First bring-up flags only: plain Wi-Fi + Bluetooth. AirDrop/Continuity flags
# (-qcaadv, -itlawdl*, -qwzawdlnative ...) are deliberately NOT enabled yet.
WCN_BOOTARGS = [
    "itlwm_cc=CN",
    "itlwm_he=1",
    "-itlwmwpa3",
    "-btlfxboardid",
    "-btlfxlemask",
]

BT_PERSONALITY = "BluetoothWCN6855_0489_e0e1"
BT_VID = 1161       # 0x0489
BT_PID = 57569      # 0xE0E1


def ensure_bt_personality():
    d = plistlib.load(open(BTLIST, "rb"))
    pers = d["IOKitPersonalities"]
    if BT_PERSONALITY in pers:
        return False
    # copy a sibling QCA WCN6855 personality so every field matches the build
    tmpl = None
    for name, v in pers.items():
        if name.startswith("BluetoothWCN6855_0489_"):
            tmpl = plistlib.loads(plistlib.dumps(v, fmt=plistlib.FMT_BINARY))
            break
    if tmpl is None:
        raise SystemExit("no template personality found in " + BTLIST)
    tmpl["idVendor"] = BT_VID
    tmpl["idProduct"] = BT_PID
    pers[BT_PERSONALITY] = tmpl
    with open(BTLIST, "wb") as f:
        plistlib.dump(d, f, fmt=plistlib.FMT_XML)
    return True


def merge_kexts(c, log):
    add = c["Kernel"]["Add"]
    present = {e["BundlePath"] for e in add}
    # place the WCN block right after Lilu.kext
    lilu_idx = next((i for i, e in enumerate(add)
                     if e["BundlePath"] == "Lilu.kext"), -1)
    if lilu_idx < 0:
        raise SystemExit("Lilu.kext missing from Kernel/Add")
    insert_at = lilu_idx + 1
    for bp, exe, mink, comment in WCN_KEXTS:
        if not os.path.isdir(os.path.join(KEXTS, bp)):
            raise SystemExit(f"kext bundle missing: {bp}")
        if bp in present:
            continue
        add.insert(insert_at, {
            "Arch": "x86_64",
            "BundlePath": bp,
            "Comment": comment,
            "Enabled": True,
            "ExecutablePath": exe,
            "MaxKernel": "",
            "MinKernel": mink,
            "PlistPath": "Contents/Info.plist",
        })
        insert_at += 1
        log.append(("Kernel/Add", f"inserted {bp} after Lilu.kext"))
    for e in add:
        if e["BundlePath"] == "AppleALC.kext":
            e["Comment"] = ("AppleALC 1.9.9 SN6140 custom "
                            "(CodecID 14F1:1F87, layout 15)")
            e["Enabled"] = True
    log.append(("Kernel/Add", "AppleALC entry points at SN6140 custom build "
                              "(14F1:1F87, layout 15)"))


def merge_deviceprops(c, log):
    dp = c["DeviceProperties"]["Add"]
    dp[AUDIO_LAYOUT_PATH]["layout-id"] = AUDIO_LAYOUT
    log.append(("DeviceProperties",
                f"audio layout-id = {AUDIO_LAYOUT} at {AUDIO_LAYOUT_PATH}"))
    dp[WIFI_PATH] = {
        "model": "Qualcomm FastConnect 6900 (WCN6855)",
        "device_type": "Network controller",
        "pci-aspm-default": b"\x00\x00\x00\x00",
        "built-in": b"\x01",
    }
    log.append(("DeviceProperties",
                f"WCN6855 Wi-Fi properties at {WIFI_PATH} "
                "(aspm=L0s; without it link drops in idle)"))


def merge_bootargs(c, log):
    nv = c["NVRAM"]["Add"][GUID]
    tokens = nv["boot-args"].split()
    changed = []
    for t in WCN_BOOTARGS:
        key = t.split("=", 1)[0].rstrip("-")
        if t in tokens:
            continue
        # replace any pre-existing same-key token, then append
        tokens = [x for x in tokens
                  if not (x.lstrip("-").split("=", 1)[0] == key)]
        tokens.append(t)
        changed.append(t)
    nv["boot-args"] = " ".join(tokens)
    if changed:
        log.append(("NVRAM boot-args", "added " + " ".join(changed)))
    else:
        log.append(("NVRAM boot-args", "WCN6855 flags already present"))


def main():
    c = plistlib.load(open(CFG, "rb"))
    log = []

    changed_bt = ensure_bt_personality()
    log.append(("Bluetooth", "added 0489:e0e1 personality to "
                             "BluetoothWCN6855.kext" if changed_bt
                else "0489:e0e1 personality already present"))

    merge_kexts(c, log)
    merge_deviceprops(c, log)
    merge_bootargs(c, log)

    with open(CFG, "wb") as f:
        plistlib.dump(c, f)

    # keep the generation-time copy in sync
    src_copy = os.path.join(ROOT, "EFI", "config.honor-bri.plist")
    if os.path.isfile(src_copy) and os.path.abspath(src_copy) != os.path.abspath(CFG):
        with open(src_copy, "wb") as f:
            plistlib.dump(c, f)

    for k, v in log:
        print(f"  [{k}] {v}")
    print(f"enabled kexts: {sum(1 for k in c['Kernel']['Add']
                               if k.get('Enabled'))}")
    print("boot-args:", c["NVRAM"]["Add"][GUID]["boot-args"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
