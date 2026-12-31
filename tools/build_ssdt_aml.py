#!/usr/bin/env python3
"""Produce the three machine-specific SSDT .aml files without needing iasl.

Strategy (no ASL compiler available on this host):
  * SSDT-USBX   : lift the verified `Scope(\\_SB){Device(USBX)}` subtree out of
                  OpenCore's own precompiled SSDT-EC-USBX.aml and rewrap it.
                  The sample's second scope targets \\_SB.PCI0.LPCB, which does
                  not exist on this machine (it uses LPC0), so it is dropped.
  * SSDT-ALS0   : OpenCore's precompiled sample is machine-independent -> as-is.
  * SSDT-KBD-CID: emitted directly as AML (Scope + one Name), then round-trip
                  verified with our own AML parser.
"""
import os
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from aml_parse import Aml  # noqa: E402

SAMPLES = os.path.join(ROOT, "downloads", "oc", "Docs", "AcpiSamples", "Binaries")
OUT = os.path.join(ROOT, "EFI", "ACPI")


def acpi_header(sig, body, oem_id, table_id, oem_rev=0x00001000,
                creator=b"HONR", creator_rev=1):
    length = 36 + len(body)
    hdr = bytearray()
    hdr += sig.encode("ascii")
    hdr += struct.pack("<I", length)
    hdr += bytes([2])            # revision
    hdr += bytes([0])            # checksum placeholder
    hdr += oem_id.encode("ascii").ljust(6, b" ")[:6]
    hdr += table_id.encode("ascii").ljust(8, b" ")[:8]
    hdr += struct.pack("<I", oem_rev)
    hdr += creator.ljust(4, b" ")[:4]
    hdr += struct.pack("<I", creator_rev)
    table = bytes(hdr) + body
    cks = (-sum(table)) & 0xFF
    table = table[:9] + bytes([cks]) + table[10:]
    assert sum(table) & 0xFF == 0, "checksum failed"
    return table


def pkglen(n):
    """Encode PkgLength for total length n (including the PkgLength field)."""
    for extra in range(4):
        size = 1 + extra
        if n < (1 << (4 + 8 * extra)):
            if extra == 0:
                return bytes([n & 0x0F])
            lead = (extra << 6) | (n & 0x0F)
            rest = (n >> 4).to_bytes(extra, "little")
            return bytes([lead]) + rest
    raise ValueError("length too large")


def namestring(path):
    """\\_SB.PCI0.LPC0.KBC0 -> RootChar + MultiNamePrefix + segments."""
    assert path.startswith("\\")
    segs = path[1:].split(".")
    out = bytearray([0x5C])
    if len(segs) == 1:
        out += segs[0].ljust(4, "_").encode("ascii")
    else:
        out += bytes([0x2F, len(segs)])
        for s in segs:
            out += s.ljust(4, "_").encode("ascii")
    return bytes(out)


def eisa_id(s):
    """PNP0303 -> the 32-bit integer AML stores for EisaId().

    Compressed EISA bytes are b0..b3; AML NameOp stores them as a little-endian
    DWord, so the resulting integer is int.from_bytes(b0..b3, 'little').
    Cross-checked against this machine's DSDT: PNP0C09 -> 0x090CD041 (151834689).
    """
    assert len(s) == 7
    c1, c2, c3 = (ord(s[0]) - 64, ord(s[1]) - 64, ord(s[2]) - 64)
    b0 = (c1 << 2) | (c2 >> 3)
    b1 = ((c2 & 7) << 5) | c3
    b2, b3 = int(s[3:5], 16), int(s[5:7], 16)
    return int.from_bytes(bytes([b0, b1, b2, b3]), "little")


def eisa_decode(v):
    b = v.to_bytes(4, "little")
    return (chr(((b[0] >> 2) & 31) + 64)
            + chr((((b[0] & 3) << 3) | (b[1] >> 5)) + 64)
            + chr((b[1] & 31) + 64) + f"{b[2]:02X}{b[3]:02X}")


# self-test against known values read from this machine's DSDT
assert eisa_id("PNP0C09") == 151834689, eisa_id("PNP0C09")
assert eisa_decode(eisa_id("PNP0303")) == "PNP0303"
assert eisa_decode(eisa_id("PNP0C0A")) == "PNP0C0A"


def build_usbx():
    src = os.path.join(SAMPLES, "SSDT-EC-USBX.aml")
    data = open(src, "rb").read()
    a = Aml(data)
    a.run()
    scopes = [n for n in a.nodes
              if n["kind"] == "Scope" and n["path"] == "\\_SB"]
    assert len(scopes) == 1, "unexpected sample layout"
    start = scopes[0]["aml_offset"]
    # find where the next top-level scope begins -> end of the USBX scope
    others = [n["aml_offset"] for n in a.nodes
              if n["kind"] == "Scope" and n["path"] != "\\_SB"]
    end = min(others) if others else len(data)
    body = data[start:end]
    # sanity: the lifted subtree must contain USBX and no LPCB reference
    assert b"USBX" in body and b"LPCB" not in body
    table = acpi_header("SSDT", body, "HONOR", "USBX")
    open(os.path.join(OUT, "SSDT-USBX.aml"), "wb").write(table)
    return len(table), start, end


def build_als0():
    src = os.path.join(SAMPLES, "SSDT-ALS0.aml")
    data = open(src, "rb").read()
    assert b"LPCB" not in data and b"SBRG" not in data
    open(os.path.join(OUT, "SSDT-ALS0.aml"), "wb").write(data)
    return len(data)


def build_kbd_cid():
    # Name (_CID, EisaId ("PNP0303"))
    val = eisa_id("PNP0303")
    name_op = bytes([0x08]) + b"_CID" + bytes([0x0C]) + struct.pack("<I", val)
    ns = namestring("\\_SB.PCI0.LPC0.KBC0")
    total = 1 + 2 + len(ns) + len(name_op)   # ScopeOp + 2-byte PkgLength
    pl = pkglen(total)
    assert len(pl) == 2, "PkgLength width assumption broken"
    body = bytes([0x10]) + pl + ns + name_op
    assert len(body) == total, (len(body), total)
    table = acpi_header("SSDT", body, "HONOR", "KBDCID")
    open(os.path.join(OUT, "SSDT-KBD-CID.aml"), "wb").write(table)
    return len(table), hex(val)


def verify():
    ok = True
    for fn, expect in [
        ("SSDT-USBX.aml", ["\\_SB.USBX", "\\_SB.USBX._DSM"]),
        ("SSDT-ALS0.aml", ["\\_SB.ALS0", "\\_SB.ALS0._HID"]),
        ("SSDT-KBD-CID.aml", ["\\_SB.PCI0.LPC0.KBC0._CID"]),
    ]:
        data = open(os.path.join(OUT, fn), "rb").read()
        a = Aml(data)
        info = a.run()
        paths = [n["path"] for n in a.nodes]
        missing = [e for e in expect if e not in paths]
        bad = b"LPCB" in data or b"SBRG" in data
        cks = sum(data) & 0xFF
        decl = struct.unpack_from("<I", data, 4)[0]
        problems = []
        if missing:
            problems.append(f"missing={missing}")
        if bad:
            problems.append("foreign_scope")
        if cks:
            problems.append(f"checksum={cks}")
        if decl != len(data):
            problems.append(f"length={decl}!={len(data)}")
        # semantic check: the keyboard _CID must really decode to PNP0303
        if fn == "SSDT-KBD-CID.aml":
            cid = [n["value"] for n in a.nodes
                   if n["path"] == "\\_SB.PCI0.LPC0.KBC0._CID"]
            dec = eisa_decode(cid[0]) if cid else None
            if dec != "PNP0303":
                problems.append(f"_CID decodes to {dec}")
            else:
                print(f"      _CID semantic check: {dec} OK")
        status = "OK" if not problems else "FAIL " + "; ".join(problems)
        if problems:
            ok = False
        print(f"  {fn:22s} {len(data):4d}B  {status}")
        for n in a.nodes:
            print(f"      {n['kind']:16s} {n['path']} {str(n.get('value',''))[:50]}")
    return ok


def main():
    os.makedirs(OUT, exist_ok=True)
    n, s, e = build_usbx()
    print(f"SSDT-USBX.aml   : {n}B (lifted sample bytes {s}..{e})")
    n = build_als0()
    print(f"SSDT-ALS0.aml   : {n}B (OpenCore sample, unmodified)")
    n, v = build_kbd_cid()
    print(f"SSDT-KBD-CID.aml: {n}B (hand-emitted AML, _CID={v})")
    print("\n=== round-trip verification ===")
    return 0 if verify() else 1


if __name__ == "__main__":
    sys.exit(main())
