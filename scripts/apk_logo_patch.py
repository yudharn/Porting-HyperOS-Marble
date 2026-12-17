#!/usr/bin/env python3
"""apk_logo_patch.py - replace the About phone logo drawables inside an already
built APK without decoding/rebuilding the APK (no apktool, no Java).

The About phone title is a vector drawable (res/drawable*/xiaomi_os_logo*.xml),
not a string. A full apktool rebuild of a MIUI Settings.apk fails on private
framework resources and can shift resource IDs, so this swaps only the compiled
binary XML payloads:

  * every matching drawable XML is parsed (binary AXML),
  * the vector viewport is set to the YDOS logo viewport,
  * each <path android:pathData> gets the YDOS path outlines (colors are kept,
    so the light/night variants keep their original contrast),
  * the AXML is re-encoded (string pool rebuilt, chunks preserved),
  * the APK is copied entry by entry, only those drawables replaced.

Everything else (resources.arsc, other resources, dex, libs) is copied
byte-for-byte. The APK signature is invalidated by the change, so META-INF
signature files are dropped and the result is unsigned - sign it afterwards
(zipalign + apksigner, or the CI workflow does it).

  apk_logo_patch.py --apk Settings.apk --out Settings_YDOS.apk [--logo ydos_logo.xml]
"""

import argparse
import fnmatch
import os
import struct
import sys
import zipfile
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
ANDROID_NS = "http://schemas.android.com/apk/res/android"

# chunk types
RES_STRING_POOL = 0x0001
RES_XML = 0x0003
RES_XML_START_ELEMENT = 0x0102
RES_XML_RESOURCE_MAP = 0x0180

# typed value types
TYPE_STRING = 0x03
TYPE_FLOAT = 0x04
TYPE_DIMENSION = 0x05


# ------------------------------------------------------------------ string pool
def parse_string_pool(buf, pos):
    """-> (chunk_size, strings, flags, style_count, styles_bytes)"""
    ctype, hsize, size = struct.unpack_from("<HHI", buf, pos)
    if ctype != RES_STRING_POOL:
        raise ValueError("not a string pool at %d" % pos)
    count, style_count, flags, strings_start, styles_start = struct.unpack_from(
        "<IIIII", buf, pos + 8)
    utf8 = bool(flags & 0x100)
    offs = struct.unpack_from("<%dI" % count, buf, pos + hsize)
    base = pos + strings_start
    strings = []
    for o in offs:
        p = base + o
        if utf8:
            # utf-16 length (1-2 bytes) is skipped, then utf-8 byte length
            p += 2 if buf[p] & 0x80 else 1
            n = buf[p]
            p += 1
            if n & 0x80:
                n = ((n & 0x7F) << 8) | buf[p]
                p += 1
            strings.append(buf[p:p + n].decode("utf-8", "replace"))
        else:
            n = struct.unpack_from("<H", buf, p)[0]
            p += 2
            if n & 0x8000:
                n = ((n & 0x7FFF) << 16) | struct.unpack_from("<H", buf, p)[0]
                p += 2
            strings.append(buf[p:p + n * 2].decode("utf-16-le", "replace"))
    styles = b""
    if style_count and styles_start:
        styles = bytes(buf[pos + styles_start:pos + size])
    return size, strings, flags, style_count, styles


def encode_string_pool(strings, flags, style_count, styles):
    utf8 = bool(flags & 0x100)
    data = bytearray()
    offsets = []
    for s in strings:
        offsets.append(len(data))
        if utf8:
            raw = s.encode("utf-8")
            chars = len(s.encode("utf-16-le")) // 2
            if chars > 0x7F:
                data.append(0x80 | (chars >> 8))
            data.append(chars & 0xFF)
            if len(raw) > 0x7F:
                data.append(0x80 | (len(raw) >> 8))
            data.append(len(raw) & 0xFF)
            data += raw
            data.append(0)
        else:
            raw = s.encode("utf-16-le")
            n = len(raw) // 2
            if n > 0x7FFF:
                data += struct.pack("<H", 0x8000 | (n >> 16))
            data += struct.pack("<H", n & 0xFFFF)
            data += raw
            data += b"\x00\x00"
    while len(data) % 4:
        data.append(0)
    hsize = 28
    strings_start = hsize + 4 * len(strings) + 4 * style_count
    styles_start = strings_start + len(data) if style_count else 0
    size = strings_start + len(data) + len(styles)
    out = bytearray()
    out += struct.pack("<HHI", RES_STRING_POOL, hsize, size)
    out += struct.pack("<IIIII", len(strings), style_count, flags,
                       strings_start, styles_start)
    for o in offsets:
        out += struct.pack("<I", o)
    out += data
    out += styles
    return bytes(out)


# ------------------------------------------------------------------ AXML
def patch_axml(data, logo_paths, logo_viewport, stats):
    """Patch one binary XML: viewport + path pathData. Returns new bytes."""
    ctype, hsize, _size = struct.unpack_from("<HHI", data, 0)
    if ctype != RES_XML:
        return data
    pool_size, strings, flags, style_count, styles = parse_string_pool(data, hsize)
    pool_end = hsize + pool_size
    tail = bytearray(data[pool_end:])

    new_strings = list(strings)

    def sidx(s):
        try:
            return new_strings.index(s)
        except ValueError:
            new_strings.append(s)
            return len(new_strings) - 1

    pos = 0
    while pos + 8 <= len(tail):
        t, h, s = struct.unpack_from("<HHI", tail, pos)
        if s < 8:
            break
        if t == RES_XML_START_ELEMENT:
            name = strings[struct.unpack_from("<I", tail, pos + 20)[0]]
            astart, asize, acount = struct.unpack_from("<HHH", tail, pos + 24)
            for i in range(acount):
                p = pos + 16 + astart + i * asize
                _ns, an, raw, _vsz, _r0, dtype, dv = struct.unpack_from(
                    "<IIIHBBI", tail, p)
                aname = strings[an] if an < len(strings) else ""
                if aname in ("viewportWidth", "viewportHeight"):
                    value = logo_viewport[0] if aname == "viewportWidth" else logo_viewport[1]
                    if dtype == TYPE_FLOAT:
                        struct.pack_into("<f", tail, p + 16, value)
                    elif dtype == TYPE_STRING:
                        si = sidx(str(value))
                        struct.pack_into("<I", tail, p + 8, si)
                        struct.pack_into("<I", tail, p + 16, si)
                    stats.append("%s=%s" % (aname, value))
                elif aname == "pathData" and name == "path":
                    idx = len([x for x in stats if x.startswith("pathData=")])
                    new = logo_paths[idx] if idx < len(logo_paths) else ""
                    si = sidx(new)
                    struct.pack_into("<I", tail, p + 8, si)      # rawValue
                    tail[p + 15] = TYPE_STRING
                    struct.pack_into("<I", tail, p + 16, si)     # typed data
                    stats.append("pathData=%s..." % new[:24])
        pos += s

    if len(new_strings) == len(strings):
        # nothing changed (no matching attributes) -> keep the original bytes
        return data
    return data[:hsize] + encode_string_pool(new_strings, flags, style_count, styles) + bytes(tail)


# ------------------------------------------------------------------ APK
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--apk", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--logo", default=os.path.join(HERE, "ydos_logo.xml"))
    ap.add_argument("--res-pattern", default="res/drawable*/xiaomi_os_logo")
    a = ap.parse_args()

    try:
        root = ET.parse(a.logo).getroot()
    except (OSError, ET.ParseError) as e:
        print("ERROR: cannot read logo %s: %s" % (a.logo, e))
        return 2
    paths = [el.get("{%s}pathData" % ANDROID_NS) for el in root.iter()
             if el.tag.rsplit("}", 1)[-1] == "path"]
    if root.tag.rsplit("}", 1)[-1] != "vector" or len(paths) < 2 or not all(paths):
        print("ERROR: %s must be a vector drawable with at least two paths" % a.logo)
        return 2
    # The Settings vector only has one path per word: merge the extra outlines
    # (the "By Yudharn" subtitle) into the last word so none is lost.
    if len(paths) > 2:
        paths = [paths[0], " ".join(paths[1:])]
    vw = float(root.get("{%s}viewportWidth" % ANDROID_NS))
    vh = float(root.get("{%s}viewportHeight" % ANDROID_NS))

    try:
        zin = zipfile.ZipFile(a.apk)
    except (OSError, zipfile.BadZipFile) as e:
        print("ERROR: cannot read %s: %s" % (a.apk, e))
        return 2

    patched = 0
    skipped = 0
    tmp = a.out + ".tmp"
    with zipfile.ZipFile(tmp, "w") as zout:
        for info in zin.infolist():
            name = info.filename
            data = zin.read(name)
            if name.endswith(".xml") and fnmatch.fnmatch(name, a.res_pattern + "*.xml"):
                try:
                    stats = []
                    new = patch_axml(data, paths, (vw, vh), stats)
                except Exception as e:  # malformed: keep the original entry
                    print("warn: %s left unchanged (%s)" % (name, e))
                    new = data
                    stats = []
                if stats:
                    patched += 1
                    print("PATCH %s (%s)" % (name, ", ".join(stats)))
                    data = new
                else:
                    skipped += 1
            elif name.startswith("META-INF/") and name.upper().endswith((".RSA", ".SF", ".MF", ".DSA", ".EC")):
                print("DROP %s (signature invalidated by the patch)" % name)
                continue
            zi = zipfile.ZipInfo(name, date_time=info.date_time)
            zi.compress_type = info.compress_type
            zi.external_attr = info.external_attr
            zi.create_system = info.create_system
            if info.compress_type == zipfile.ZIP_STORED:
                # same 4-byte alignment zipalign gives stored entries: pad the
                # local extra field so the data starts at a multiple of 4
                off = zout.fp.tell()
                base = off + 30 + len(name.encode("utf-8"))
                pad = (4 - (base % 4)) % 4
                if pad:
                    if pad < 4:
                        pad += 4
                    zi.extra = struct.pack("<HH", 0x0000, pad - 4) + b"\x00" * (pad - 4)
            zout.writestr(zi, data)
    zin.close()
    os.replace(tmp, a.out)
    if patched == 0:
        print("RESULT none %d drawable(s) skipped, no xiaomi_os_logo drawable patched" % skipped)
        return 1
    print("RESULT patched %d drawable(s), %d skipped -> %s (unsigned, sign before installing)"
          % (patched, skipped, a.out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
