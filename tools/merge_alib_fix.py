#!/usr/bin/env python3
"""Merge the USB-C ALIB power-event fix (nullarc B-01) into the EFI.

Problem (nullarc KNOWN_ISSUES B-01, Firebat U6C, same Phoenix firmware):
  plugging a USB-C device makes the EC call \\_SB.ALIB(0x0C, pkg); under
  Darwin/ACPICA that call fails with AE_AML_NO_RETURN_VALUE and the system
  stalls ~20-30 s.

Evidence on HONOR BRI-XX:
  * DSDT has 9 calls to \\_SB.ALIB(0x0C, ...)
  * acpi/SSDT_HONOR_EDK2_____00000002.aml is 33814 B and its ALIB method body
    (offset 1487..2978) is byte-identical to the Firebat reference SSDT.
  * The upstream ALIB->XLIB patch matches 1 time in that SSDT (TableSignature
    SSDT). The earlier "0 matches" note came from a DSDT-only scan.

Changes applied to config.plist (idempotent):
  * ACPI -> Patch : add rename Method(ALIB,2) -> Method(XLIB,2) on SSDTs
  * ACPI -> Add   : add SSDT-ALIB.aml (enabled, right after SSDT-USB-Reset)

Does not touch SMBIOS identifiers.
"""
import os
import plistlib
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CFG = os.path.join(ROOT, "EFI", "OC", "config.plist")
ACPI = os.path.join(ROOT, "EFI", "OC", "ACPI")

ALIB_AML = "SSDT-ALIB.aml"
FIND = b"\x14B]ALIB\x02"
REPLACE = b"\x14B]XLIB\x02"
PATCH_COMMENT = ("HONOR BRI-XX: Rename Method(ALIB,2) to XLIB in OEM SSDT "
                 "for SSDT-ALIB.aml (USB-C PD event, nullarc B-01)")


def add_patch(c, log):
    patches = c["ACPI"]["Patch"]
    for p in patches:
        if p.get("Find") == FIND:
            if not p.get("Enabled"):
                p["Enabled"] = True
                log.append(("ACPI/Patch", "re-enabled ALIB->XLIB rename"))
            else:
                log.append(("ACPI/Patch", "ALIB->XLIB rename already present"))
            return
    patches.append({
        "Base": "",
        "BaseSkip": 0,
        "Comment": PATCH_COMMENT,
        "Count": 1,
        "Enabled": True,
        "Find": FIND,
        "Limit": 0,
        "Mask": b"",
        "OemTableId": b"",
        "Replace": REPLACE,
        "ReplaceMask": b"",
        "Skip": 0,
        "TableLength": 0,
        "TableSignature": b"SSDT",
    })
    log.append(("ACPI/Patch", "added ALIB->XLIB rename (SSDT, Count=1)"))


def add_ssdt(c, log):
    entries = c["ACPI"]["Add"]
    if any(e.get("Path") == ALIB_AML for e in entries):
        log.append(("ACPI/Add", f"{ALIB_AML} already present"))
        return
    if not os.path.isfile(os.path.join(ACPI, ALIB_AML)):
        raise SystemExit(f"missing AML: {ALIB_AML}")
    idx = next((i for i, e in enumerate(entries)
                if e.get("Path") == "SSDT-USB-Reset.aml"), -1)
    entries.insert(idx + 1 if idx >= 0 else len(entries), {
        "Comment": "HONOR BRI-XX: ALIB(0x0C) returns Zero under Darwin "
                   "(USB-C PD event, nullarc B-01)",
        "Enabled": True,
        "Path": ALIB_AML,
    })
    log.append(("ACPI/Add", f"added {ALIB_AML} (enabled, after SSDT-USB-Reset)"))


def main():
    c = plistlib.load(open(CFG, "rb"))
    log = []
    add_patch(c, log)
    add_ssdt(c, log)
    with open(CFG, "wb") as f:
        plistlib.dump(c, f)

    src_copy = os.path.join(ROOT, "EFI", "config.honor-bri.plist")
    if os.path.isfile(src_copy) and os.path.abspath(src_copy) != os.path.abspath(CFG):
        with open(src_copy, "wb") as f:
            plistlib.dump(c, f)

    for a, b in log:
        print(f"  [{a}] {b}")
    print("ACPI/Patch entries:", len(c["ACPI"]["Patch"]))
    print("ACPI/Add entries  :", len(c["ACPI"]["Add"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
