#!/usr/bin/env python3
"""Build the HONOR BRI-XX specific port package from verified machine facts.

Inputs  : acpi/, acpi_parsed/, display/, usb/, reference/config.sanitized.plist
Outputs : EFI/config.honor-bri.plist, display/DisplayProductID-c97.plist,
          display/panel_summary.json, usb/port-map.json,
          usb/USBPorts-HONOR-BRI.kext/Contents/Info.plist
Everything emitted is derived from data dumped off this exact machine.
"""
import base64
import json
import os
import plistlib
import struct

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def p(*a):
    return os.path.join(ROOT, *a)


def ensure(*a):
    d = p(*a)
    os.makedirs(d, exist_ok=True)
    return d


# ---------------------------------------------------------------- config.plist
def build_config():
    src = p("reference", "config.sanitized.plist")
    cfg = plistlib.load(open(src, "rb"))
    log = []

    # --- ACPI: drop every WUJIE14-specific table, add only what this box needs
    # SSDT-USB-Reset targets GP17.XHC0/XHC1 + GP19.XHC3/XHC4 RHUB, which are
    # byte-for-byte the same ACPI paths on this machine, and our DSDT defines
    # no RHUB._STA -> no object collision. Verified: KEEP and reuse as-is.
    keep_ssdt = {"SSDT-USB-Reset.aml"}
    new_add = []
    for entry in cfg["ACPI"]["Add"]:
        path = entry.get("Path", "")
        if path in keep_ssdt:
            new_add.append(entry)
            log.append(("ACPI/Add KEEP", path,
                        "RHUB paths identical on HONOR BRI-XX; no _STA collision"))
            continue
        log.append(("ACPI/Add REMOVE", path, entry.get("Comment", "")))
    for name, comment in [
        ("SSDT-USBX.aml", "HONOR BRI-XX: USB power properties (no USBX in DSDT)"),
        ("SSDT-KBD-CID.aml", "HONOR BRI-XX: KBC0 _HID=FUJ7401 has no _CID; add PNP0303"),
    ]:
        new_add.append({"Comment": comment, "Enabled": True, "Path": name})
        log.append(("ACPI/Add ADD", name, comment))
    cfg["ACPI"]["Add"] = new_add

    # --- ACPI patches: all 8 target WUJIE14's SBRG/PS2K/ADP1 DSDT
    for entry in cfg["ACPI"].get("Patch", []):
        log.append(("ACPI/Patch REMOVE", entry.get("Comment", ""), "WUJIE14-only"))
    cfg["ACPI"]["Patch"] = []

    # --- Kernel: disable Intel-only wireless/BT and WUJIE14-only power tuning
    disable = {
        "ForbiddenItlwm.kext": "Intel AX200 only; this box has Qualcomm WCN685x",
        "BTLEAdvFixup.kext": "Intel AX200 BLE adv fixup; not applicable",
        "IntelBluetoothFirmware.kext": "Intel BT firmware loader; not applicable",
        "BlueToolFixup.kext": "no supported Bluetooth adapter present",
        "itlwm.kext": "Intel Wi-Fi only",
        "AirportItlwm.kext": "Intel Wi-Fi only",
        "IntelBTPatcher.kext": "Intel BT only",
        "USBPorts-Wujie14.kext": "WUJIE14 port map, wrong topology",
        "PhxS0ix.kext": "needs WUJIE14 _SB.LPS0/_GPE.LXEN; absent here",
        "XHCILagFix.kext": "WUJIE14 XHC1 ring0 routing; validate later",
    }
    for k in cfg["Kernel"]["Add"]:
        bp = k.get("BundlePath", "")
        if bp in disable:
            k["Enabled"] = False
            log.append(("Kernel DISABLE", bp, disable[bp]))

    # --- DeviceProperties: audio path verified identical on this machine
    dp = cfg["DeviceProperties"]["Add"]
    log.append(("DeviceProperties KEEP",
                "PciRoot(0x0)/Pci(0x8,0x1)/Pci(0x0,0x6)",
                "AMD HD Audio 1022:15E3 = GP17 func6, same path as WUJIE14"))
    log.append(("DeviceProperties KEEP",
                "PciRoot(0x0)/Pci(0x2,0x2)/Pci(0x0,0x0)",
                "built-in marker for NVMe/other; verify against own PCI tree"))

    # --- NVRAM boot-args: keep GPU bring-up, drop WUJIE14 panel/BT specifics
    g = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
    args = cfg["NVRAM"]["Add"][g]["boot-args"]
    for drop in ("-btleadv",):
        if drop in args:
            args = args.replace(drop, "").replace("  ", " ").strip()
            log.append(("boot-args REMOVE", drop, "Intel BLE adv fixup flag"))
    cfg["NVRAM"]["Add"][g]["boot-args"] = args

    # --- RestrictEvents: name must reflect this CPU
    r = "4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102"
    cfg["NVRAM"]["Add"][r]["revcpuname"] = \
        "AMD Ryzen 7 8845HS w/ Radeon 780M Graphics"
    log.append(("NVRAM SET", "revcpuname", "8845HS (display only; revcpu=0 kept)"))

    # --- Misc: WUJIE14 disk-path boot entries are meaningless here
    cfg["Misc"]["Entries"] = []
    log.append(("Misc/Entries CLEAR", "Windows/Ubuntu NVMe paths",
                "WUJIE14 disk layout; regenerate with own paths or use ScanPolicy"))

    out = ensure("EFI")
    dst = os.path.join(out, "config.honor-bri.plist")
    with open(dst, "wb") as f:
        plistlib.dump(cfg, f)
    with open(os.path.join(out, "config-changelog.json"), "w",
              encoding="utf-8") as f:
        json.dump([{"action": a, "target": b, "reason": c} for a, b, c in log],
                  f, indent=2, ensure_ascii=False)
    print(f"config.honor-bri.plist written ({len(log)} changes)")
    return log


# -------------------------------------------------------------------- display
def build_display():
    idx = json.load(open(p("display", "index.json"), encoding="utf-8"))
    e = idx[0]
    edid = open(p("display", e["file"]), "rb").read()
    nat = e["native"]
    w, h = nat["hactive"], nat["vactive"]

    # EDID manufacturer -> macOS DisplayVendorID (big-endian 3-letter packing)
    m = e["manufacturer"]
    vendor = ((ord(m[0]) - 64) << 10) | ((ord(m[1]) - 64) << 5) | (ord(m[2]) - 64)
    product = e["product_code"]

    def scale_entry(pw, ph, hidpi):
        return struct.pack(">IIII", pw, ph, 1, 0x00200000 if hidpi else 0)

    # logical HiDPI modes for a 2560x1600 panel
    logical = [(1280, 800), (1440, 900), (1680, 1050), (1920, 1200)]
    entries = [scale_entry(w, h, False)]
    for lw, lh in logical:
        entries.append(scale_entry(lw * 2, lh * 2, True))

    plist = {
        "DisplayProductID": product,
        "DisplayVendorID": vendor,
        "DisplayProductName": f"{m} {w}x{h}",
        "IODisplayEDID": edid,
        "scale-resolutions": entries,
    }
    fn = f"DisplayProductID-{product:x}"
    with open(p("display", fn + ".plist"), "wb") as f:
        plistlib.dump(plist, f)

    summary = {
        "panel": e["monitor"],
        "manufacturer": m,
        "DisplayVendorID": hex(vendor),
        "DisplayProductID": hex(product),
        "override_dir": f"DisplayVendorID-{vendor:x}",
        "override_file": fn,
        "native": nat,
        "detailed_timings": e["detailed_timings"],
        "vrr_range_hz": [e.get("vmin_hz"), e.get("vmax_hz")],
        "physical_cm": [e["h_cm"], e["v_cm"]],
        "edid_version": e["edid_version"],
        "hidpi_logical_modes": [f"{a}x{b}" for a, b in logical],
        "note": "EDID dumped from this machine; WUJIE14 panel_edid.bin / "
                "DisplayProductID-717 must NOT be reused.",
    }
    with open(p("display", "panel_summary.json"), "w", encoding="utf-8") as f:
        json.dump(summary, f, indent=2, ensure_ascii=False)
    print(f"display override written: {fn}.plist "
          f"(vendor {hex(vendor)}, product {hex(product)})")
    return summary


# ------------------------------------------------------------------------ usb
# Verified from Windows DEVPKEY_Device_LocationPaths on this machine.
INTERNAL = {
    ("XHC0", 3): ("Internal camera", "3277:0045", 255),
    ("XHC0", 4): ("Internal fingerprint reader", "27C6:5F10", 255),
    ("XHC0", 5): ("Internal Bluetooth (WCN685x)", "0489:E0E1", 255),
}
# External ports: only the *category* of device observed is kept, never the
# brand/model (and never the device serials) - those belong to whoever ran it.
EXTERNAL_OBSERVED = {
    ("XHC0", 1): "USB-A external (HID / mass-storage observed)",
    ("XHC0", 2): "USB-A external (HID observed)",
    ("XHC0", 6): "USB-A external (UAS mass-storage observed)",
    ("XHC3", 1): "USB-C external (hub / dock observed)",
    ("XHC3", 2): "USB-C external (USB GbE / composite device observed)",
    ("XHC4", 1): "USB-C external (phone HDB/RNDIS observed)",
}
CONTROLLERS = {
    "XHC0": {"pci": "1022:15B9", "acpi": r"\_SB.PCI0.GP17.XHC0",
             "path": "PciRoot(0x0)/Pci(0x8,0x1)/Pci(0x0,0x3)", "ports": 7},
    "XHC1": {"pci": "1022:15BA", "acpi": r"\_SB.PCI0.GP17.XHC1",
             "path": "PciRoot(0x0)/Pci(0x8,0x1)/Pci(0x0,0x4)", "ports": 2},
    "XHC2": {"pci": "n/a", "acpi": r"\_SB.PCI0.GP19.XHC2",
             "path": "PciRoot(0x0)/Pci(0x8,0x3)/Pci(0x0,0x0)", "ports": 2},
    "XHC3": {"pci": "1022:15C0", "acpi": r"\_SB.PCI0.GP19.XHC3",
             "path": "PciRoot(0x0)/Pci(0x8,0x3)/Pci(0x0,0x3)", "ports": 2},
    "XHC4": {"pci": "1022:15C1", "acpi": r"\_SB.PCI0.GP19.XHC4",
             "path": "PciRoot(0x0)/Pci(0x8,0x3)/Pci(0x0,0x4)", "ports": 2},
}


def build_usb():
    ports = {}
    for ctrl, meta in CONTROLLERS.items():
        for n in range(1, meta["ports"] + 1):
            key = f"{ctrl}-PRT{n}"
            if (ctrl, n) in INTERNAL:
                name, ids, conn = INTERNAL[(ctrl, n)]
                ports[key] = {"controller": ctrl, "port": n,
                              "UsbConnector": conn, "type": "internal",
                              "device": name, "usb_id": ids,
                              "evidence": "Windows location path"}
            elif (ctrl, n) in EXTERNAL_OBSERVED:
                ports[key] = {"controller": ctrl, "port": n,
                              "UsbConnector": 3, "type": "external",
                              "evidence": EXTERNAL_OBSERVED[(ctrl, n)]}
            else:
                ports[key] = {"controller": ctrl, "port": n,
                              "UsbConnector": 255, "type": "unknown",
                              "evidence": "no device observed; verify on macOS"}
    doc = {
        "machine": "HONOR BRI-XX",
        "controllers": CONTROLLERS,
        "ports": ports,
        "connector_legend": {"0": "USB2 A", "3": "USB3 A", "8": "USB-C",
                             "9": "USB-C w/ switch", "255": "internal"},
        "warning": "PROVISIONAL. UsbConnector for external ports is a best "
                   "guess (3). Confirm every port with USBToolBox on macOS "
                   "before relying on this map. Internal ports 255 are "
                   "verified by Windows location paths.",
    }
    with open(p("usb", "port-map.json"), "w", encoding="utf-8") as f:
        json.dump(doc, f, indent=2, ensure_ascii=False)

    # codeless USBPorts.kext (opt-in; config keeps it disabled by default)
    personalities = {}
    for ctrl, meta in CONTROLLERS.items():
        pd = {}
        for n in range(1, meta["ports"] + 1):
            info = ports[f"{ctrl}-PRT{n}"]
            pd[f"PRT{n}"] = {"UsbConnector": info["UsbConnector"],
                             "port": struct.pack("<I", n)}
        personalities[ctrl] = {
            "CFBundleIdentifier": "com.apple.driver.AppleUSBHostMergeProperties",
            "IOClass": "AppleUSBHostMergeProperties",
            "IOProviderClass": "AppleUSBHostController",
            "IONameMatch": ctrl,
            "model": "MacBookPro16,1",
            "IOProviderMergeProperties": {
                "port-count": struct.pack("<I", meta["ports"]),
                "ports": pd,
            },
        }
    info = {
        "CFBundleIdentifier": "com.honor.bri.usbports",
        "CFBundleName": "USBPorts-HONOR-BRI",
        "CFBundlePackageType": "KEXT",
        "CFBundleShortVersionString": "1.0.0",
        "CFBundleVersion": "1.0.0",
        "IOKitPersonalities": personalities,
        "OSBundleRequired": "Root",
    }
    d = ensure("usb", "USBPorts-HONOR-BRI.kext", "Contents")
    with open(os.path.join(d, "Info.plist"), "wb") as f:
        plistlib.dump(info, f)
    print(f"usb port-map.json + provisional USBPorts kext written "
          f"({len(ports)} ports)")
    return doc


def main():
    build_config()
    build_display()
    build_usb()
    print("DONE")


if __name__ == "__main__":
    main()
