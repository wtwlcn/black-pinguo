#!/usr/bin/env python3
"""Turn a Linux HDA codec dump into an AppleALC ConfigData + PinConfigs entry.

Why this exists
---------------
The audio codec on HONOR BRI-XX is Senary SN6140 (HDAUDIO VEN_14F1 DEV_1F87,
SUBSYS_1EE72057, REV_1001). Upstream AppleALC has NO entry for 0x14F11F87
(verified against Resources/PinConfigs.kext/Contents/Info.plist: the closest
Conexant parts are 0x14F11F86 / CX8050 with layouts 15 and 21). So official
AppleALC + layout-id=21 will NOT drive this codec.

The pin-configuration default table is programmed by the Windows driver at
runtime and is not persisted in the registry, so it cannot be read from
Windows. Boot a Linux live USB and grab it:

    cat /proc/asound/card0/codec#0 > sn6140.txt      # pick the 14f1 codec

Then run:

    python tools/codec_dump_to_applealc.py sn6140.txt --layout 21

Outputs a ready-to-paste PinConfigs entry plus the ConfigData verb blob.
Nothing is guessed: every byte comes from the dump you supply.
"""
import argparse
import json
import os
import re
import struct
import sys


def parse_dump(text):
    codec = {}
    m = re.search(r"^Codec:\s*(.+)$", text, re.M)
    if m:
        codec["name"] = m.group(1).strip()
    for key, pat in (("vendor_id", r"Vendor Id:\s*(0x[0-9a-fA-F]+)"),
                     ("subsystem_id", r"Subsystem Id:\s*(0x[0-9a-fA-F]+)"),
                     ("revision_id", r"Revision Id:\s*(0x[0-9a-fA-F]+)"),
                     ("address", r"Address:\s*(\d+)")):
        m = re.search(pat, text)
        if m:
            codec[key] = m.group(1)

    nodes = []
    # split on "Node 0xNN [..] wcaps ..."
    parts = re.split(r"^Node\s+(0x[0-9a-fA-F]+)\s+\[([^\]]+)\]", text,
                     flags=re.M)
    for i in range(1, len(parts) - 2, 3):
        nid_s, kind, body = parts[i], parts[i + 1], parts[i + 2]
        nid = int(nid_s, 16)
        node = {"nid": nid, "nid_hex": f"0x{nid:02x}", "kind": kind.strip()}
        pd = re.search(r"Pin Default\s+(0x[0-9a-fA-F]+):\s*(.*)", body)
        if pd:
            node["pin_default"] = int(pd.group(1), 16)
            node["pin_desc"] = pd.group(2).strip()
        conn = re.search(r"Connection:\s*(\d+)", body)
        if conn:
            node["connections"] = int(conn.group(1))
        clist = re.search(r"Connection:\s*\d+\s*\n\s*([0-9x\s]+)", body)
        if clist:
            node["connection_list"] = re.findall(r"0x[0-9a-fA-F]+",
                                                 clist.group(1))
        wc = re.search(r"wcaps\s+(0x[0-9a-fA-F]+):\s*(.*)", body)
        if wc:
            node["wcaps"] = wc.group(1)
            node["wcaps_desc"] = wc.group(2).strip()
        nodes.append(node)
    codec["nodes"] = nodes
    return codec


def config_data(nodes):
    """AppleALC ConfigData = big-endian 32-bit direct verbs.

    verb = (nid << 20) | (verb12 << 8) | payload, codec address 0.
    Pin config default bytes go LSB-first into 0x71C/0x71D/0x71E/0x71F.
    """
    blob = bytearray()
    rows = []
    for n in nodes:
        if "pin_default" not in n:
            continue
        d = n["pin_default"]
        payloads = [(d >> 0) & 0xFF, (d >> 8) & 0xFF,
                    (d >> 16) & 0xFF, (d >> 24) & 0xFF]
        words = []
        for verb, pay in zip((0x71C, 0x71D, 0x71E, 0x71F), payloads):
            v = (n["nid"] << 20) | (verb << 8) | pay
            blob += struct.pack(">I", v)
            words.append(f"{v:08X}")
        rows.append({"nid": n["nid_hex"], "pin_default": f"0x{d:08x}",
                     "desc": n.get("pin_desc", ""), "verbs": words})
    return bytes(blob), rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dump")
    ap.add_argument("--layout", type=int, default=21)
    ap.add_argument("--out", default=None)
    a = ap.parse_args()

    text = open(a.dump, encoding="utf-8", errors="replace").read()
    codec = parse_dump(text)
    blob, rows = config_data(codec["nodes"])

    outdir = a.out or os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "audio", "generated")
    os.makedirs(outdir, exist_ok=True)

    with open(os.path.join(outdir, "ConfigData.bin"), "wb") as f:
        f.write(blob)
    with open(os.path.join(outdir, "pin-verbs.txt"), "w", encoding="utf-8") as f:
        for r in rows:
            f.write(f"{r['nid']}  {r['pin_default']}  {r['desc']}\n")
            f.write("    " + " ".join(r["verbs"]) + "\n")
    entry = {
        "CodecID": int(codec.get("vendor_id", "0x14f11f87"), 16),
        "LayoutID": a.layout,
        "Comment": f"HONOR BRI-XX {codec.get('name', 'SN6140')} "
                   f"subsys {codec.get('subsystem_id', '?')}",
        "ConfigDataHex": blob.hex(),
        "ConfigDataWords": [f"{int.from_bytes(blob[i:i+4],'big'):08X}"
                            for i in range(0, len(blob), 4)],
    }
    with open(os.path.join(outdir, "PinConfigs-entry.json"), "w",
              encoding="utf-8") as f:
        json.dump({"entry": entry, "codec": codec, "pins": rows},
                  f, indent=2, ensure_ascii=False)

    print(f"codec      : {codec.get('name')}")
    print(f"vendor/dev : {codec.get('vendor_id')}  "
          f"subsys {codec.get('subsystem_id')}")
    print(f"nodes      : {len(codec['nodes'])}  "
          f"pins with defaults: {len(rows)}")
    print(f"ConfigData : {len(blob)} bytes -> {outdir}")
    print("\nNext: paste ConfigData into a copy of AppleALC's PinConfigs.kext "
          "Info.plist under a new CodecID/LayoutID entry, and adapt "
          "layout/Platforms XML from CX8050 (0x14F11F86) layout 21.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
