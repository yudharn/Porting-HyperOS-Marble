#!/usr/bin/env python3
"""dtb_patch.py - set a property in a flattened device tree (DTB).

The Melt-Rebase installer's optional "Disguised the GPU model as Adreno830"
selection patches the vendor_boot DTB with:

    fdtput dtb /soc/qcom,kgsl-3d0@3d00000 qcom,gpu-model Adreno830v2 -ts

The port build keeps the base vendor_boot.img, so it applies the same edit to
the DTB extracted by magiskboot. This script works on the FDT blob directly
(no dtc/fdtput dependency) and keeps every other node/property byte intact.

  dtb_patch.py --file dtb --node /soc/qcom,kgsl-3d0@3d00000 \
      --prop qcom,gpu-model --value Adreno830v2
"""

import argparse
import struct
import sys

FDT_MAGIC = 0xD00DFEED
FDT_BEGIN_NODE = 1
FDT_END_NODE = 2
FDT_PROP = 3
FDT_NOP = 4
FDT_END = 9

HEADER_FMT = ">10I"
HEADER_SIZE = struct.calcsize(HEADER_FMT)


class DtbError(Exception):
    pass


def _align4(n):
    return (n + 3) & ~3


def _read_u32(data, pos, limit):
    if pos + 4 > limit:
        raise DtbError("truncated FDT token at offset %d" % pos)
    return struct.unpack(">I", data[pos:pos + 4])[0]


def load_fdt(raw):
    if len(raw) < HEADER_SIZE:
        raise DtbError("file too small for an FDT header")
    fields = list(struct.unpack(HEADER_FMT, raw[:HEADER_SIZE]))
    magic, totalsize, off_struct, off_strings, _off_memrsv, version, \
        _last_comp, _boot_cpuid, size_strings, size_struct = fields
    if magic != FDT_MAGIC:
        raise DtbError("bad FDT magic 0x%08x" % magic)
    if version < 17:
        raise DtbError("unsupported FDT version %d" % version)
    if totalsize > len(raw):
        raise DtbError("FDT totalsize %d exceeds file size %d" % (totalsize, len(raw)))
    if off_struct + size_struct > totalsize:
        raise DtbError("structure block outside FDT")
    if off_strings + size_strings > totalsize:
        raise DtbError("strings block outside FDT")
    return fields, raw[:totalsize]


def _string_at(strings, offset):
    if offset < 0 or offset >= len(strings):
        raise DtbError("string offset %d out of range" % offset)
    end = strings.find(b"\0", offset)
    if end < 0:
        raise DtbError("unterminated string at offset %d" % offset)
    return strings[offset:end].decode("utf-8", "replace")


def _node_path(stack):
    return "/" + "/".join(n for n in stack if n)


def find_prop(raw, node_path, prop_name):
    """Return [(value_offset, value_len, value_bytes), ...] for the property."""
    fields, data = load_fdt(raw)
    _magic, _total, off_struct, off_strings, _memrsv, _ver, _last, _cpu, \
        size_strings, size_struct = fields
    strings = data[off_strings:off_strings + size_strings]
    pos = off_struct
    end = off_struct + size_struct
    stack = []
    found = []

    while pos < end:
        token_pos = pos
        token = _read_u32(data, pos, end)
        pos += 4
        if token == FDT_BEGIN_NODE:
            name_end = data.find(b"\0", pos, end)
            if name_end < 0:
                raise DtbError("unterminated node name at offset %d" % pos)
            stack.append(data[pos:name_end].decode("utf-8", "replace"))
            pos = _align4(name_end + 1)
        elif token == FDT_END_NODE:
            if not stack:
                raise DtbError("unbalanced END_NODE at offset %d" % token_pos)
            stack.pop()
        elif token == FDT_PROP:
            plen = _read_u32(data, pos, end)
            nameoff = _read_u32(data, pos + 4, end)
            val_off = pos + 8
            val_padded = _align4(plen)
            if val_off + val_padded > end:
                raise DtbError("truncated property at offset %d" % token_pos)
            pname = _string_at(strings, nameoff)
            if _node_path(stack) == node_path and pname == prop_name:
                found.append((val_off, plen, data[val_off:val_off + plen]))
            pos = val_off + val_padded
        elif token == FDT_NOP:
            continue
        elif token == FDT_END:
            break
        else:
            raise DtbError("unknown FDT token %d at offset %d" % (token, token_pos))
    return found


def _rewrite_struct(data, off_struct, size_struct, strings, node_path,
                    prop_name, new_bytes):
    """Copy the structure block, replacing the target property value."""
    out = bytearray()
    pos = off_struct
    end = off_struct + size_struct
    stack = []
    new_padded = _align4(len(new_bytes))
    while pos < end:
        token_pos = pos
        token = _read_u32(data, pos, end)
        if token == FDT_BEGIN_NODE:
            name_end = data.find(b"\0", pos + 4, end)
            if name_end < 0:
                raise DtbError("unterminated node name at offset %d" % pos)
            name = data[pos + 4:name_end].decode("utf-8", "replace")
            next_pos = _align4(name_end + 1)
            out += data[pos:next_pos]
            pos = next_pos
            stack.append(name)
        elif token == FDT_END_NODE:
            if not stack:
                raise DtbError("unbalanced END_NODE at offset %d" % token_pos)
            stack.pop()
            out += data[pos:pos + 4]
            pos += 4
        elif token == FDT_PROP:
            plen = _read_u32(data, pos + 4, end)
            nameoff = _read_u32(data, pos + 8, end)
            val_off = pos + 12
            val_padded = _align4(plen)
            if val_off + val_padded > end:
                raise DtbError("truncated property at offset %d" % token_pos)
            pname = _string_at(strings, nameoff)
            if _node_path(stack) == node_path and pname == prop_name:
                out += struct.pack(">III", FDT_PROP, len(new_bytes), nameoff)
                out += new_bytes.ljust(new_padded, b"\0")
            else:
                out += data[pos:val_off + val_padded]
            pos = val_off + val_padded
        elif token in (FDT_NOP, FDT_END):
            out += data[pos:pos + 4]
            pos += 4
            if token == FDT_END:
                break
        else:
            raise DtbError("unknown FDT token %d at offset %d" % (token, token_pos))
    return out


def set_prop(raw, node_path, prop_name, new_value):
    """Set a NUL-terminated string property; return (new_raw, changed)."""
    new_bytes = new_value.encode("utf-8") + b"\0"
    found = find_prop(raw, node_path, prop_name)
    if not found:
        raise DtbError("property %s not found in node %s" % (prop_name, node_path))
    if all(val == new_bytes for _off, _ln, val in found):
        return raw, False

    fields, data = load_fdt(raw)
    _magic, _total, off_struct, off_strings, _memrsv, _ver, _last, _cpu, \
        size_strings, size_struct = fields
    old_padded = _align4(found[0][1])

    # Fast path: same padded slot size -> overwrite in place, keep every
    # offset (memreserve, strings, totalsize) unchanged.
    if len(found) == 1 and old_padded == _align4(len(new_bytes)):
        out = bytearray(data)
        val_off = found[0][0]
        out[val_off:val_off + old_padded] = new_bytes.ljust(old_padded, b"\0")
        return bytes(out), True

    # General path: rebuild the structure block with the new prop value and
    # move the untouched strings block right after it.
    strings = data[off_strings:off_strings + size_strings]
    out_struct = _rewrite_struct(data, off_struct, size_struct, strings,
                                 node_path, prop_name, new_bytes)
    prefix = bytearray(data[:off_struct])
    new_off_strings = off_struct + len(out_struct)
    new_total = new_off_strings + len(strings)
    struct.pack_into(">I", prefix, 4, new_total)            # totalsize
    struct.pack_into(">I", prefix, 12, new_off_strings)     # off_dt_strings
    struct.pack_into(">I", prefix, 36, len(out_struct))     # size_dt_struct
    return bytes(prefix + out_struct + strings), True


def main():
    ap = argparse.ArgumentParser(description="Set a string property in a DTB")
    ap.add_argument("--file", required=True, help="path to the flattened device tree")
    ap.add_argument("--node", required=True, help="node path, e.g. /soc/qcom,kgsl-3d0@3d00000")
    ap.add_argument("--prop", required=True, help="property name")
    ap.add_argument("--value", required=True, help="NUL-terminated string value")
    a = ap.parse_args()
    try:
        with open(a.file, "rb") as f:
            raw = f.read()
        found = find_prop(raw, a.node, a.prop)
        if not found:
            raise DtbError("property %s not found in node %s" % (a.prop, a.node))
        old = found[0][2].split(b"\0", 1)[0].decode("utf-8", "replace")
        new_raw, changed = set_prop(raw, a.node, a.prop, a.value)
        if changed:
            with open(a.file, "wb") as f:
                f.write(new_raw)
            print("dtb: %s %s = %s (was %s)" % (a.node, a.prop, a.value, old))
        else:
            print("dtb: already %s = %s" % (a.prop, a.value))
    except (OSError, DtbError) as e:
        print("ERROR: %s" % e, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
