#!/usr/bin/env python3
"""Privacy audit template (generic).

The real per-machine identifiers are NOT shipped in this repository.
Create tools/local-identifiers.json (gitignored) to use it, e.g.:

    {"board_serial": "...", "computer_name": "...",
     "win_user": "...", "mac_addresses": ["..."]}

Then run:  python tools/privacy_audit.py
"""
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCAL = os.path.join(ROOT, "tools", "local-identifiers.json")

KNOWN = {}
if os.path.isfile(LOCAL):
    data = json.load(open(LOCAL, encoding="utf-8"))
    for k, v in data.items():
        if isinstance(v, str):
            KNOWN[k] = v
        elif isinstance(v, list):
            for i, item in enumerate(v):
                KNOWN[f"{k}_{i}"] = item
else:
    print("NOTE: tools/local-identifiers.json not found; "
          "only generic pattern checks will run.")

PATTERNS = {
    "mac_colon": re.compile(r"\b(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\b"),
    "win_profile_path": re.compile(r"[Cc]:[\\/]+Users[\\/]+[A-Za-z0-9_.-]+"),
    "usb_serial": re.compile(
        r"USB\\+VID_[0-9A-Fa-f]{4}&PID_[0-9A-Fa-f]{4}"
        r"(?:&MI_[0-9A-Fa-f]{2})?\\+([0-9A-Za-z]{8,})"),
    "device_sn_in_name": re.compile(r"_SN:[0-9A-Fa-f]+"),
}
BINARY_EXT = {".aml", ".bin"}


def main():
    findings = {}
    for dp, dn, fns in os.walk(ROOT):
        dn[:] = [d for d in dn if d not in (".git", "__pycache__", "publish")]
        for fn in sorted(fns):
            fp = os.path.join(dp, fn)
            rel = os.path.relpath(fp, ROOT).replace("\\", "/")
            raw = open(fp, "rb").read()
            try:
                text = raw.decode("utf-8")
            except UnicodeDecodeError:
                text = raw.decode("latin-1")
            hits = []
            for label, needle in KNOWN.items():
                if needle and (needle.lower() in text.lower()
                               or needle.encode() in raw):
                    hits.append(label)
            if os.path.splitext(fn)[1].lower() not in BINARY_EXT:
                for label, pat in PATTERNS.items():
                    if pat.search(text):
                        hits.append(label)
            if hits:
                findings[rel] = sorted(set(hits))
    for rel, hits in sorted(findings.items()):
        print(f"  {rel}: {', '.join(hits)}")
    print(f"files with findings: {len(findings)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
