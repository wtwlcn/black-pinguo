#!/usr/bin/env python3
"""Minimal AML namespace extractor (no external iasl needed).

Walks ACPI AML bytecode with PkgLength awareness and extracts:
  * Scope / Device / ThermalZone / PowerResource hierarchy
  * Name() declarations with decoded integer / string / buffer values
  * Method() declarations (arg count, serialized flag, body byte range)
  * OperationRegion + Field layouts (needed for EC battery / AC / ALS work)

It is intentionally not a full decompiler: method bodies are skipped, not
translated. Everything it prints is grounded in the machine's own tables.
"""
import json
import os
import struct
import sys

NAMECHARS = set(b"ABCDEFGHIJKLMNOPQRSTUVWXYZ_0123456789")
EXT = 0x5B
EXT2 = 0x5C  # not used as ext2; root char
ROOT = 0x5C
PARENT = 0x5E
DUAL = 0x2E
MULTI = 0x2F

# opcodes that carry PkgLength and open a nested TermList we recurse into
SCOPE_LIKE = {0x10: "Scope", 0x82: "Device", 0x85: "ThermalZone",
              0x84: "PowerResource", 0x83: "Processor"}
# opcodes with PkgLength we skip wholesale
PKG_SKIP = {0x11: "Buffer", 0x12: "Package", 0x13: "VarPackage",
            0x14: "Method", 0x81: "Field", 0x86: "IndexField",
            0x87: "BankField", 0x88: "DataRegion"}

# arity (number of term args to consume) for common executable opcodes
ARITY = {
    0x70: 2, 0x71: 3, 0x72: 3, 0x73: 3, 0x74: 3, 0x75: 1, 0x76: 1,
    0x77: 3, 0x78: 4, 0x79: 3, 0x7A: 3, 0x7B: 3, 0x7C: 3, 0x7D: 3,
    0x7E: 3, 0x7F: 3, 0x80: 2, 0x81: 2, 0x82: 2, 0x83: 1, 0x84: 3,
    0x85: 3, 0x86: 2, 0x87: 1, 0x88: 3, 0x89: 6, 0x8A: 3, 0x8B: 3,
    0x8C: 3, 0x8D: 3, 0x8E: 1, 0x8F: 3, 0x90: 2, 0x91: 2, 0x92: 1,
    0x93: 2, 0x94: 2, 0x95: 2, 0x96: 2, 0x97: 2, 0x98: 2, 0x99: 2,
    0xA0: 0,  # If: PkgLength + predicate handled specially
}


class Aml:
    def __init__(self, data, label=""):
        self.d = data
        self.label = label
        self.nodes = []      # namespace entries
        self.fields = []     # field layouts
        self.regions = []    # operation regions
        self.methods = []    # method records
        self.anomalies = 0

    # ---------- primitives ----------
    def pkglen(self, p):
        """Return (total_length, bytes_consumed) for PkgLength at p."""
        if p >= len(self.d):
            return 0, 1
        lead = self.d[p]
        follow = lead >> 6
        if follow == 0:
            return lead & 0x0F, 1
        val = lead & 0x0F
        for i in range(follow):
            if p + 1 + i >= len(self.d):
                break
            val |= self.d[p + 1 + i] << (4 + 8 * i)
        return val, 1 + follow

    def nameseg(self, p):
        seg = self.d[p:p + 4]
        if len(seg) == 4 and all(c in NAMECHARS for c in seg):
            return seg.decode("ascii").rstrip("_"), p + 4
        return None, p

    def namestring(self, p):
        start = p
        prefix = ""
        if p < len(self.d) and self.d[p] == ROOT:
            prefix = "\\"
            p += 1
        elif p < len(self.d) and self.d[p] == PARENT:
            prefix = "^"
            p += 1
            while p < len(self.d) and self.d[p] == PARENT:
                prefix += "^"
                p += 1
        if p < len(self.d) and self.d[p] == 0x00:
            return prefix, p + 1
        if p < len(self.d) and self.d[p] == DUAL:
            p += 1
            s1, p = self.nameseg(p)
            s2, p = self.nameseg(p)
            if s1 is None or s2 is None:
                return None, start
            return prefix + s1 + "." + s2, p
        if p < len(self.d) and self.d[p] == MULTI:
            p += 1
            count = self.d[p]
            p += 1
            segs = []
            for _ in range(count):
                s, p = self.nameseg(p)
                if s is None:
                    return None, start
                segs.append(s)
            return prefix + ".".join(segs), p
        s, p = self.nameseg(p)
        if s is None:
            return None, start
        return prefix + s, p

    def resolve(self, scope, name):
        if name is None:
            return None
        if name.startswith("\\"):
            return name
        if name.startswith("^"):
            base = scope
            n = len(name) - len(name.lstrip("^"))
            for _ in range(n):
                base = base.rsplit(".", 1)[0] if "." in base else "\\"
            return (base.rstrip(".") + "." + name.lstrip("^")) if base != "\\" \
                else "\\" + name.lstrip("^")
        return (scope.rstrip(".") + "." + name) if scope != "\\" else "\\" + name

    # ---------- data objects ----------
    def dataobject(self, p):
        """Decode a DataObject; return (value_repr, next_p)."""
        if p >= len(self.d):
            return None, p
        op = self.d[p]
        if op == 0x00:
            return 0, p + 1
        if op == 0x01:
            return 1, p + 1
        if op == 0xFF:
            return "Ones", p + 1
        if op == 0x0A:
            return self.d[p + 1], p + 2
        if op == 0x0B:
            if p + 3 > len(self.d): return None, len(self.d)
            return struct.unpack_from("<H", self.d, p + 1)[0], p + 3
        if op == 0x0C:
            if p + 5 > len(self.d): return None, len(self.d)
            return struct.unpack_from("<I", self.d, p + 1)[0], p + 5
        if op == 0x0E:
            if p + 9 > len(self.d): return None, len(self.d)
            return struct.unpack_from("<Q", self.d, p + 1)[0], p + 9
        if op == 0x0D:  # string
            e = self.d.find(b"\x00", p + 1)
            e = e if e != -1 else len(self.d)
            return self.d[p + 1:e].decode("ascii", "replace"), e + 1
        if op == 0x11:  # buffer
            ln, nb = self.pkglen(p + 1)
            end = p + 1 + ln
            size, _ = self.dataobject(p + 1 + nb)
            body_start = p + 1 + nb + (1 if self.d[p + 1 + nb] in
                                       (0x0A, 0x0B, 0x0C, 0x0E) else 1)
            raw = self.d[p + 1 + nb:end]
            return {"buffer_size": size, "hex": raw.hex()}, end
        if op in (0x12, 0x13):  # package
            ln, nb = self.pkglen(p + 1)
            end = p + 1 + ln
            q = p + 1 + nb
            n = self.d[q]
            q += 1
            items = []
            for _ in range(n):
                if q >= end:
                    break
                if self.d[q] in (0x0A, 0x0B, 0x0C, 0x0E, 0x0D, 0x00, 0x01,
                                 0xFF, 0x11, 0x12, 0x13):
                    v, q = self.dataobject(q)
                    items.append(v)
                else:
                    nm, q2 = self.namestring(q)
                    if nm is None:
                        q += 1
                    else:
                        items.append(nm)
                        q = q2
            return {"package": items}, end
        # NameString reference
        nm, q = self.namestring(p)
        if nm is not None:
            return {"ref": nm}, q
        return None, p + 1

    # ---------- field lists ----------
    def fieldlist(self, p, end, region, flags, scope):
        bits = 0
        out = []
        while p < end:
            op = self.d[p]
            if op == 0x00:  # reserved
                ln, nb = self.pkglen(p + 1)
                out.append({"reserved_bits": ln})
                bits += ln
                p += 1 + nb
            elif op == 0x01:  # access field
                out.append({"access_type": self.d[p + 1],
                            "access_attrib": self.d[p + 2]})
                p += 3
            elif op == 0x02:  # connect field
                p += 2
            elif op == 0x03:  # extended access
                p += 4
            else:
                seg, q = self.nameseg(p)
                if seg is None:
                    p += 1
                    continue
                ln, nb = self.pkglen(q)
                out.append({"name": seg, "bit_offset": bits, "bit_width": ln})
                bits += ln
                p = q + nb
        rec = {"region": region, "scope": scope, "flags": flags,
               "total_bits": bits, "fields": out}
        self.fields.append(rec)
        return rec

    # ---------- main walk ----------
    def walk(self, p, end, scope, depth=0):
        end = min(end, len(self.d))
        if depth > 24:
            return
        while p < end:
            op = self.d[p]
            if op == EXT:
                if p + 1 >= end:
                    break
                op2 = self.d[p + 1]
                full = 0x80 | (op2 & 0x0F) if op2 >= 0x80 else None
                if op2 in (0x82, 0x85, 0x84, 0x83):  # Device/Thermal/Power/Proc
                    ln, nb = self.pkglen(p + 2)
                    nm, q = self.namestring(p + 2 + nb)
                    path = self.resolve(scope, nm)
                    kind = {0x82: "Device", 0x85: "ThermalZone",
                            0x84: "PowerResource", 0x83: "Processor"}[op2]
                    self.nodes.append({"kind": kind, "path": path,
                                       "aml_offset": p})
                    if op2 == 0x83:
                        q += 3  # ProcID, PblkAddr, PblkLen
                    self.walk(q, p + 2 + ln, path or scope, depth+1)
                    p += 2 + ln
                    continue
                if op2 == 0x80:  # OperationRegion
                    nm, q = self.namestring(p + 2)
                    space = self.d[q]
                    q += 1
                    off, q = self.dataobject(q)
                    length, q = self.dataobject(q)
                    path = self.resolve(scope, nm)
                    self.regions.append({"path": path, "space": space,
                                         "offset": off, "length": length,
                                         "aml_offset": p})
                    self.nodes.append({"kind": "OperationRegion",
                                       "path": path, "space": space,
                                       "offset": off, "length": length,
                                       "aml_offset": p})
                    p = q
                    continue
                if op2 in (0x81, 0x86, 0x87, 0x88):  # Field variants
                    ln, nb = self.pkglen(p + 2)
                    nm, q = self.namestring(p + 2 + nb)
                    regpath = self.resolve(scope, nm)
                    if op2 == 0x81:
                        flags = self.d[q]
                        self.fieldlist(q + 1, p + 2 + ln, regpath, flags, scope)
                        self.nodes.append({"kind": "Field", "path": regpath,
                                           "aml_offset": p})
                    p += 2 + ln
                    continue
                if op2 == 0x01:  # Mutex
                    nm, q = self.namestring(p + 2)
                    self.nodes.append({"kind": "Mutex",
                                       "path": self.resolve(scope, nm)})
                    p = q + 1
                    continue
                if op2 == 0x02:  # Event
                    nm, q = self.namestring(p + 2)
                    self.nodes.append({"kind": "Event",
                                       "path": self.resolve(scope, nm)})
                    p = q
                    continue
                if op2 == 0x23:  # Acquire
                    _, q = self.namestring(p + 2)
                    p = q + 2
                    continue
                if op2 in (0x24, 0x27):  # Signal / Release
                    _, q = self.namestring(p + 2)
                    p = q
                    continue
                if op2 == 0x33:  # Fatal
                    p += 8
                    continue
                if op2 in (0x21, 0x22):  # Stall / Sleep
                    _, q = self.dataobject(p + 2)
                    p = q
                    continue
                # unknown ext op: skip conservatively
                self.anomalies += 1
                p += 2
                continue

            if op == 0x10:  # Scope
                ln, nb = self.pkglen(p + 1)
                nm, q = self.namestring(p + 1 + nb)
                path = self.resolve(scope, nm)
                self.nodes.append({"kind": "Scope", "path": path,
                                   "aml_offset": p})
                self.walk(q, p + 1 + ln, path or scope, depth+1)
                p += 1 + ln
                continue

            if op == 0x08:  # Name
                nm, q = self.namestring(p + 1)
                val, q2 = self.dataobject(q)
                path = self.resolve(scope, nm)
                self.nodes.append({"kind": "Name", "path": path,
                                   "value": val, "aml_offset": p})
                p = q2 if q2 > q else q + 1
                continue

            if op == 0x14:  # Method
                ln, nb = self.pkglen(p + 1)
                nm, q = self.namestring(p + 1 + nb)
                flags = self.d[q]
                path = self.resolve(scope, nm)
                self.methods.append({"path": path, "arg_count": flags & 7,
                                     "serialized": bool(flags & 8),
                                     "sync_level": flags >> 4,
                                     "aml_offset": p,
                                     "body_offset": q + 1,
                                     "body_end": p + 1 + ln})
                self.nodes.append({"kind": "Method", "path": path,
                                   "args": flags & 7, "aml_offset": p})
                p += 1 + ln
                continue

            if op == 0x06:  # Alias
                _, q = self.namestring(p + 1)
                _, q = self.namestring(q)
                p = q
                continue

            if op in (0x11, 0x12, 0x13):
                _, q = self.dataobject(p)
                p = q
                continue

            if op in (0x00, 0x01, 0xFF, 0xA5):
                p += 1
                continue
            if op == 0xA0:  # If (module-level, rare)
                ln, nb = self.pkglen(p + 1)
                p += 1 + ln
                continue
            if op == 0xA1:  # Else
                ln, nb = self.pkglen(p + 1)
                p += 1 + ln
                continue
            if op in (0x0A, 0x0B, 0x0C, 0x0E, 0x0D):
                _, q = self.dataobject(p)
                p = q
                continue
            if op in ARITY:
                q = p + 1
                for _ in range(ARITY[op]):
                    _, q = self.dataobject(q)
                p = q
                continue
            # namestring / misc
            nm, q = self.namestring(p)
            if nm is not None and q > p:
                p = q
                continue
            self.anomalies += 1
            p += 1

    def run(self):
        if len(self.d) < 36:
            return
        sig = self.d[:4].decode("ascii", "replace")
        length = struct.unpack_from("<I", self.d, 4)[0]
        body_end = min(length, len(self.d))
        self.walk(36, body_end, "\\")
        return {"signature": sig, "length": length,
                "anomalies": self.anomalies}


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    acpi = os.path.join(root, "acpi")
    out = os.path.join(root, "acpi_parsed")
    os.makedirs(out, exist_ok=True)
    summary = []
    for fn in sorted(os.listdir(acpi)):
        if not fn.endswith(".aml"):
            continue
        data = open(os.path.join(acpi, fn), "rb").read()
        a = Aml(data, fn)
        info = a.run()
        rec = {"file": fn, "info": info,
               "nodes": a.nodes, "methods": a.methods,
               "regions": a.regions, "fields": a.fields}
        with open(os.path.join(out, fn.replace(".aml", ".json")), "w",
                  encoding="utf-8") as f:
            json.dump(rec, f, indent=1, ensure_ascii=False)
        summary.append({"file": fn, "nodes": len(a.nodes),
                        "methods": len(a.methods), "regions": len(a.regions),
                        "fields": len(a.fields), "anomalies": a.anomalies})
        print(f"{fn:46s} nodes={len(a.nodes):5d} methods={len(a.methods):4d} "
              f"regions={len(a.regions):3d} fields={len(a.fields):3d} "
              f"anomalies={a.anomalies}")
    with open(os.path.join(out, "_summary.json"), "w", encoding="utf-8") as f:
        json.dump(summary, f, indent=2, ensure_ascii=False)


if __name__ == "__main__":
    sys.exit(main())
