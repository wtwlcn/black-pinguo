#!/usr/bin/env python3
"""Dump real hardware facts from a running Windows machine for Hackintosh porting.

Outputs (all read-only):
  acpi/            raw DSDT + SSDT AML tables
  display/         raw EDID blobs + monitor identifiers
  audio/           HD Audio codec / pin-config registry facts
  usb/             controller + port topology (location paths)
  facts.json       consolidated machine facts
"""
import json
import os
import sys
import winreg

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def ensure(sub):
    p = os.path.join(ROOT, sub)
    os.makedirs(p, exist_ok=True)
    return p


def subkeys(key):
    out = []
    i = 0
    while True:
        try:
            out.append(winreg.EnumKey(key, i))
        except OSError:
            return out
        i += 1


def values(key):
    out = {}
    i = 0
    while True:
        try:
            name, data, typ = winreg.EnumValue(key, i)
        except OSError:
            return out
        out[name] = (data, typ)
        i += 1


def dump_acpi():
    d = ensure("acpi")
    tables = []
    try:
        base = winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, r"HARDWARE\ACPI")
    except OSError as e:
        print("ACPI unavailable:", e)
        return tables
    for sig in subkeys(base):
        try:
            sk = winreg.OpenKey(base, sig)
        except OSError:
            continue
        for oem in subkeys(sk):
            try:
                ok = winreg.OpenKey(sk, oem)
            except OSError:
                continue
            for tid in subkeys(ok):
                try:
                    tk = winreg.OpenKey(ok, tid)
                except OSError:
                    continue
                for rev in subkeys(tk):
                    try:
                        rk = winreg.OpenKey(tk, rev)
                    except OSError:
                        continue
                    for vname, (data, typ) in values(rk).items():
                        if not isinstance(data, bytes) or len(data) < 36:
                            continue
                        real_sig = data[:4].decode("ascii", "replace")
                        length = int.from_bytes(data[4:8], "little")
                        fname = f"{sig}_{oem}_{tid}_{rev}.aml"
                        with open(os.path.join(d, fname), "wb") as f:
                            f.write(data)
                        tables.append({
                            "reg_signature": sig,
                            "aml_signature": real_sig,
                            "oem": oem,
                            "table_id": tid,
                            "revision": rev,
                            "declared_length": length,
                            "actual_length": len(data),
                            "file": fname,
                        })
    tables.sort(key=lambda t: (t["aml_signature"], t["reg_signature"]))
    with open(os.path.join(d, "index.json"), "w", encoding="utf-8") as f:
        json.dump(tables, f, indent=2, ensure_ascii=False)
    print(f"ACPI: dumped {len(tables)} tables")
    return tables


def dump_edid():
    d = ensure("display")
    found = []
    try:
        base = winreg.OpenKey(
            winreg.HKEY_LOCAL_MACHINE,
            r"SYSTEM\CurrentControlSet\Enum\DISPLAY")
    except OSError as e:
        print("DISPLAY unavailable:", e)
        return found
    for mon in subkeys(base):
        mk = winreg.OpenKey(base, mon)
        for inst in subkeys(mk):
            path = f"{mon}\\{inst}\\Device Parameters"
            try:
                pk = winreg.OpenKey(mk, inst + r"\Device Parameters")
            except OSError:
                continue
            vs = values(pk)
            if "EDID" not in vs:
                continue
            edid = vs["EDID"][0]
            if not isinstance(edid, bytes):
                continue
            fname = f"{mon}_{inst}.bin".replace("\\", "_")
            with open(os.path.join(d, fname), "wb") as f:
                f.write(edid)
            info = {"monitor": mon, "instance": inst, "reg_path": path,
                    "file": fname, "length": len(edid)}
            info.update(parse_edid(edid))
            found.append(info)
    with open(os.path.join(d, "index.json"), "w", encoding="utf-8") as f:
        json.dump(found, f, indent=2, ensure_ascii=False)
    print(f"DISPLAY: dumped {len(found)} EDID blobs")
    return found


def parse_edid(b):
    """Minimal EDID 1.3/1.4 base-block parser."""
    out = {}
    if len(b) < 128:
        return out
    out["manufacturer"] = "".join(
        chr(((b[8] >> 2) & 31) + 64) +
        chr((((b[8] & 3) << 3) | (b[9] >> 5)) + 64) +
        chr((b[9] & 31) + 64))
    out["product_code"] = int.from_bytes(b[10:12], "little")
    out["serial"] = int.from_bytes(b[12:16], "little")
    out["week"] = b[16]
    out["year"] = 1990 + b[17]
    out["edid_version"] = f"{b[18]}.{b[19]}"
    out["digital"] = bool(b[20] & 0x80)
    out["h_cm"] = b[21]
    out["v_cm"] = b[22]
    out["extension_count"] = b[126]
    dtds = []
    for off in (54, 72, 90, 108):
        blk = b[off:off + 18]
        if len(blk) < 18:
            continue
        pixel_clock = int.from_bytes(blk[0:2], "little") * 10000
        if pixel_clock == 0:
            continue
        hactive = blk[2] | ((blk[4] & 0xF0) << 4)
        hblank = blk[3] | ((blk[4] & 0x0F) << 8)
        vactive = blk[5] | ((blk[7] & 0xF0) << 4)
        vblank = blk[6] | ((blk[7] & 0x0F) << 8)
        htotal, vtotal = hactive + hblank, vactive + vblank
        refresh = round(pixel_clock / (htotal * vtotal), 3) if htotal * vtotal else 0
        dtds.append({
            "offset": off,
            "pixel_clock_hz": pixel_clock,
            "hactive": hactive, "hblank": hblank, "htotal": htotal,
            "vactive": vactive, "vblank": vblank, "vtotal": vtotal,
            "refresh_hz": refresh,
            "hsync_offset": blk[8] | ((blk[11] >> 6) << 8),
            "hsync_width": blk[9] | (((blk[11] >> 4) & 3) << 8),
            "vsync_offset": (blk[10] >> 4) | (((blk[11] >> 2) & 3) << 4),
            "vsync_width": (blk[10] & 0x0F) | ((blk[11] & 3) << 4),
            "raw_hex": blk.hex(),
        })
    out["detailed_timings"] = dtds
    if dtds:
        out["native"] = {k: dtds[0][k] for k in
                         ("hactive", "vactive", "refresh_hz", "pixel_clock_hz")}
    # Monitor name / range limits from descriptor blocks
    for off in (54, 72, 90, 108):
        blk = b[off:off + 18]
        if len(blk) < 18 or int.from_bytes(blk[0:2], "little") != 0:
            continue
        tag = blk[3]
        text = blk[5:18].decode("ascii", "replace").rstrip("\n\r ")
        if tag == 0xFC:
            out["monitor_name"] = text.strip()
        elif tag == 0xFD:
            out["range_limits_raw"] = blk[5:18].hex()
            out["vmin_hz"], out["vmax_hz"] = blk[5], blk[6]
            out["hmin_khz"], out["hmax_khz"] = blk[7], blk[8]
            out["max_pixel_clock_mhz"] = blk[9] * 10
    return out


def dump_audio():
    d = ensure("audio")
    facts = {"hdaudio_enum": [], "codec_registry": []}
    # Enumerated HD Audio codecs (vendor/device/subsys)
    try:
        base = winreg.OpenKey(
            winreg.HKEY_LOCAL_MACHINE,
            r"SYSTEM\CurrentControlSet\Enum\HDAUDIO")
        for dev in subkeys(base):
            dk = winreg.OpenKey(base, dev)
            for inst in subkeys(dk):
                entry = {"device": dev, "instance": inst}
                try:
                    ik = winreg.OpenKey(dk, inst)
                    for name, (data, _) in values(ik).items():
                        if name in ("HardwareID", "CompatibleIDs", "Mfg",
                                    "DeviceDesc", "Service", "ClassGUID",
                                    "Driver", "LocationInformation"):
                            entry[name] = data
                except OSError:
                    pass
                try:
                    pk = winreg.OpenKey(dk, inst + r"\Device Parameters")
                    for name, (data, _) in values(pk).items():
                        entry.setdefault("device_parameters", {})[name] = (
                            data.hex() if isinstance(data, bytes) else data)
                except OSError:
                    pass
                facts["hdaudio_enum"].append(entry)
    except OSError as e:
        print("HDAUDIO enum unavailable:", e)

    # Driver class keys may carry pin config / verb tables
    cls = r"SYSTEM\CurrentControlSet\Control\Class\{4d36e96c-e325-11ce-bfc1-08002be10318}"
    try:
        base = winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, cls)
        for sub in subkeys(base):
            try:
                sk = winreg.OpenKey(base, sub)
            except OSError:
                continue
            vs = values(sk)
            interesting = {}
            for name, (data, _) in vs.items():
                low = name.lower()
                if any(t in low for t in ("pin", "verb", "codec", "jack",
                                          "hda", "init", "config")):
                    interesting[name] = (
                        data.hex() if isinstance(data, bytes) else data)
            if interesting:
                drv = vs.get("DriverDesc", ("", 0))[0]
                facts["codec_registry"].append(
                    {"key": sub, "DriverDesc": drv, "values": interesting})
    except OSError as e:
        print("audio class unavailable:", e)

    with open(os.path.join(d, "facts.json"), "w", encoding="utf-8") as f:
        json.dump(facts, f, indent=2, ensure_ascii=False)
    print(f"AUDIO: {len(facts['hdaudio_enum'])} codecs, "
          f"{len(facts['codec_registry'])} driver keys with pin/verb data")
    return facts


def main():
    facts = {
        "acpi_tables": dump_acpi(),
        "edid": dump_edid(),
        "audio": dump_audio(),
    }
    with open(os.path.join(ROOT, "facts.json"), "w", encoding="utf-8") as f:
        json.dump(facts, f, indent=2, ensure_ascii=False)
    print("DONE ->", ROOT)


if __name__ == "__main__":
    sys.exit(main())
