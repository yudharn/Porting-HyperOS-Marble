#!/usr/bin/env python3
"""apk_shared_libs.py <root> --abilist LIST

Find donor APKs that Android 17's strict multiArch ABI check rejects on the
64-32 marble target: multiArch=true with declared <library> entries, but native
libs missing for an ABI the target supports natively. Such an APK is not
scanned, so packages requiring its shared library (e.g. com.android.phone ->
continuity_sdk_app) fail to get any libraries.

Print one "<library>\t<device path of the APK>" line per declared library.
"""
import argparse
import os
import struct
import sys
import zipfile

RES_STRING_POOL = 0x0001
RES_XML_START_ELEMENT = 0x0102
UTF8_FLAG = 0x100
NONE = 0xFFFFFFFF
TYPE_STRING = 0x03
TYPE_INT_BOOLEAN = 0x12


def _strings(buf, off):
    (_t, hsize, _size, count, _style, flags, str_start, _sty_start) = struct.unpack_from("<HHIIIIII", buf, off)
    offsets = struct.unpack_from("<%dI" % count, buf, off + hsize)
    base = off + str_start
    utf8 = bool(flags & UTF8_FLAG)
    out = []
    for o in offsets:
        p = base + o
        if utf8:
            n = buf[p]; p += 1
            if n & 0x80:
                p += 1
            ln = buf[p]; p += 1
            if ln & 0x80:
                ln = ((ln & 0x7F) << 8) | buf[p]; p += 1
            out.append(buf[p:p + ln].decode("utf-8", "replace"))
        else:
            ln = struct.unpack_from("<H", buf, p)[0]; p += 2
            if ln & 0x8000:
                ln = ((ln & 0x7FFF) << 16) | struct.unpack_from("<H", buf, p)[0]; p += 2
            out.append(buf[p:p + ln * 2].decode("utf-16-le", "replace"))
    return out


def _attrs(data, pos, strings):
    a_start, a_size, a_count = struct.unpack_from("<HHH", data, pos + 24)
    attrs = {}
    for i in range(a_count):
        base = pos + 16 + a_start + i * a_size
        _ns, an, raw = struct.unpack_from("<III", data, base)
        _sz, _r0, dtype, dval = struct.unpack_from("<HBBI", data, base + 12)
        key = strings[an] if an < len(strings) else ""
        if raw != NONE and raw < len(strings):
            val = strings[raw]
        elif dtype == TYPE_STRING and dval < len(strings):
            val = strings[dval]
        elif dtype == TYPE_INT_BOOLEAN:
            val = bool(dval)
        else:
            val = dval
        attrs[key] = val
    return attrs


def manifest_info(data):
    """-> (package, multiArch, [library names])"""
    if len(data) < 8:
        return None, False, []
    _t, hsize, _size = struct.unpack_from("<HHI", data, 0)
    pos = hsize
    strings = []
    package = None
    multiarch = False
    libs = []
    while pos + 8 <= len(data):
        ctype, _chsize, csize = struct.unpack_from("<HHI", data, pos)
        if csize < 8:
            break
        if ctype == RES_STRING_POOL:
            strings = _strings(data, pos)
        elif ctype == RES_XML_START_ELEMENT:
            name_idx = struct.unpack_from("<I", data, pos + 20)[0]
            ename = strings[name_idx] if name_idx < len(strings) else ""
            attrs = _attrs(data, pos, strings)
            if ename == "manifest":
                package = attrs.get("package")
            elif ename == "application":
                v = attrs.get("multiArch")
                multiarch = v is True or (isinstance(v, str) and v.lower() == "true")
            elif ename == "library":
                name = attrs.get("name")
                if isinstance(name, str) and name and name not in libs:
                    libs.append(name)
        pos += csize
    return package, multiarch, libs


def device_path(rel):
    rel = rel.replace(os.sep, "/")
    # the port tree nests the system partition: <root>/system/system/... -> /system/...
    if rel.startswith("system/system/"):
        rel = "system/" + rel[len("system/system/"):]
    return "/" + rel.lstrip("/")


def is_64bit(abi):
    return "64" in abi


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("root")
    ap.add_argument("--abilist", default="")
    a = ap.parse_args()
    abis = [x.strip() for x in a.abilist.split(",") if x.strip()]
    target32 = [x for x in abis if not is_64bit(x)]
    target64 = [x for x in abis if is_64bit(x)]
    if not abis:
        return 0
    seen = set()
    root = os.path.abspath(a.root)
    for dirpath, _dirs, files in os.walk(root):
        if os.path.basename(os.path.dirname(dirpath)) not in ("app", "priv-app", "data-app"):
            continue
        for f in sorted(files):
            if not f.endswith(".apk"):
                continue
            path = os.path.join(dirpath, f)
            try:
                with zipfile.ZipFile(path) as z:
                    data = z.read("AndroidManifest.xml")
                    apk_abis = set()
                    for n in z.namelist():
                        parts = n.split("/")
                        if len(parts) >= 3 and parts[0] == "lib" and parts[1]:
                            apk_abis.add(parts[1])
            except Exception:
                continue
            _pkg, multiarch, libs = manifest_info(data)
            if not multiarch or not libs or not apk_abis:
                continue
            missing = (target32 and not any(x in apk_abis for x in target32)) or \
                      (target64 and not any(x in apk_abis for x in target64))
            if not missing:
                continue
            dev = device_path(os.path.relpath(path, root))
            for name in libs:
                if name in seen:
                    continue
                seen.add(name)
                print("%s\t%s" % (name, dev))
    return 0


if __name__ == "__main__":
    sys.exit(main())
