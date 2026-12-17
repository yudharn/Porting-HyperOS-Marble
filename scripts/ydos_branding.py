#!/usr/bin/env python3
"""ydos_branding.py - generate the static RRO overlay source for the About phone
"Xiaomi YDOS" logo.

The About phone title is not a string resource: MiuiVersionCard draws a vector
logo (drawable/xiaomi_os_logo*.xml). This scans the ported Settings.apk for every
qualifier of those drawables and writes an overlay source with the same resource
names pointing at scripts/ydos_logo.xml. The target vector's path colors are
preserved so the light/night and blur/lite variants stay readable. The original
Settings.apk is not modified, so its platform signature stays intact.

The logo has three outlines: "Xiaomi", "YDOS" and the small centered
"By Yudharn" subtitle. The first two take the target's two colors, the subtitle
reuses the second (accent) color.

  ydos_branding.py --settings Settings.apk --out OVERLAY_SRC
"""
import argparse
import os
import re
import struct
import sys
import xml.etree.ElementTree as ET
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
LOGO = os.path.join(HERE, "ydos_logo.xml")
ANDROID_NS = "http://schemas.android.com/apk/res/android"
# drawable/xiaomi_os_logo.xml, drawable-night-v8/xiaomi_os_logo_new_lite.xml, ...
ENTRY = re.compile(r"^res/(drawable[^/]*)/(xiaomi_os_logo[^/]*)\.(?:xml|png|webp)$")
TARGET = "com.android.settings"
PACKAGE = "com.ydos.settings.overlay"
FILL = re.compile(r'(android:fillColor=")[^"]+(")')


# ---------------------------------------------------------------- target vector colors
def strpool(buf, pos):
    _t, hsize, _size, count, _styles, flags, ss, _st = struct.unpack_from(
        "<HHIIIIII", buf, pos)
    base = pos + ss
    offs = struct.unpack_from("<%dI" % count, buf, pos + hsize)
    out = []
    for o in offs:
        p = base + o
        if flags & 0x100:
            p += 2 if buf[p] & 0x80 else 1
            n = buf[p]
            p += 1
            if n & 0x80:
                n = ((n & 0x7F) << 8) | buf[p]
                p += 1
            out.append(buf[p:p + n].decode("utf-8", "replace"))
        else:
            n = struct.unpack_from("<H", buf, p)[0]
            p += 2
            if n & 0x8000:
                n = ((n & 0x7FFF) << 16) | struct.unpack_from("<H", buf, p)[0]
                p += 2
            out.append(buf[p:p + n * 2].decode("utf-16-le", "replace"))
    return out


def typed_color(dtype, val):
    # aapt2 writes both ARGB8 (0x1c) and RGB8 (0x1d) as 0xAARRGGBB in data
    if dtype in (0x1C, 0x1D):
        return "#%08X" % (val & 0xFFFFFFFF)
    if dtype == 0x1E:      # TYPE_INT_COLOR_ARGB4
        a, r, g, b = ((val >> 12) & 0xF, (val >> 8) & 0xF,
                      (val >> 4) & 0xF, val & 0xF)
        return "#%02X%02X%02X%02X" % (a * 17, r * 17, g * 17, b * 17)
    if dtype == 0x1F:      # TYPE_INT_COLOR_RGB4
        r, g, b = (val >> 8) & 0xF, (val >> 4) & 0xF, val & 0xF
        return "#FF%02X%02X%02X" % (r * 17, g * 17, b * 17)
    return None


def hex_color(s):
    if not s or not s.startswith("#"):
        return None
    h = s[1:]
    if len(h) == 6 and re.fullmatch(r"[0-9A-Fa-f]{6}", h):
        return "#FF" + h.upper()
    if len(h) == 8 and re.fullmatch(r"[0-9A-Fa-f]{8}", h):
        return "#" + h.upper()
    return None


def vector_colors(data):
    """fillColor of each <path> in an Android vector XML (binary AXML or text)."""
    if data.lstrip().startswith(b"<"):
        try:
            root = ET.fromstring(data)
        except ET.ParseError:
            return []
        out = []
        for el in root.iter():
            if el.tag.rsplit("}", 1)[-1] == "path":
                c = hex_color(el.get("{%s}fillColor" % ANDROID_NS))
                if c:
                    out.append(c)
        return out

    if len(data) < 8:
        return []
    ctype, _h, _size = struct.unpack_from("<HHI", data, 0)
    if ctype != 0x0003:
        return []
    strings, out, pos = [], [], 8
    while pos + 8 <= len(data):
        ctype, _hs, csize = struct.unpack_from("<HHI", data, pos)
        if csize < 8:
            break
        if ctype == 0x0001:
            strings = strpool(data, pos)
        elif ctype == 0x0102:
            try:
                _ns, name, astart, asize, acount = struct.unpack_from(
                    "<IIHHH", data, pos + 16)
                tag = strings[name]
            except (struct.error, IndexError):
                return []
            if tag == "path" and asize >= 20:
                color = None
                for i in range(acount):
                    p = pos + 16 + astart + i * asize
                    try:
                        _ans, an, raw, _vsz, _res, dtype, dv = struct.unpack_from(
                            "<IIIHBBI", data, p)
                        key = strings[an]
                    except (struct.error, IndexError):
                        continue
                    if key != "fillColor":
                        continue
                    if raw != 0xFFFFFFFF and raw < len(strings):
                        color = hex_color(strings[raw])
                    if color is None and dtype == 0x03 and dv < len(strings):
                        color = hex_color(strings[dv])
                    if color is None:
                        color = typed_color(dtype, dv)
                if color is not None:
                    out.append(color)
        pos += csize
    return out


def fallback_colors(resdir, resname):
    night = "-night" in resdir
    if resname == "xiaomi_os_logo_new":
        c = "#FFFFFFFF"
    elif resname.endswith("_new_lite"):
        c = "#CCFFFFFF" if night else "#CC000000"
    else:
        c = "#FFFFFFFF" if night else "#FF000000"
    return [c, c]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--settings", required=True, help="ported Settings.apk")
    ap.add_argument("--out", required=True, help="overlay source directory")
    a = ap.parse_args()

    try:
        with open(LOGO, encoding="utf-8") as f:
            logo = f.read()
    except OSError as e:
        print("ERROR: cannot read %s: %s" % (LOGO, e))
        return 1
    try:
        root = ET.fromstring(logo)
    except ET.ParseError as e:
        print("ERROR: %s is not valid XML: %s" % (LOGO, e))
        return 1
    paths = [el for el in root.iter() if el.tag.rsplit("}", 1)[-1] == "path"]
    if (root.tag.rsplit("}", 1)[-1] != "vector" or len(paths) != 3
            or not all(el.get("{%s}pathData" % ANDROID_NS) for el in paths)):
        print("ERROR: %s must be a vector drawable with three path outlines" % LOGO)
        return 1
    if len(FILL.findall(logo)) != 3:
        print("ERROR: %s must have three fillColor attributes" % LOGO)
        return 1

    try:
        with zipfile.ZipFile(a.settings) as z:
            found = {}
            for name in z.namelist():
                m = ENTRY.match(name)
                if not m:
                    continue
                key = (m.group(1), m.group(2))
                if key in found:
                    continue
                try:
                    found[key] = vector_colors(z.read(name))
                except (KeyError, RuntimeError, zipfile.BadZipFile):
                    found[key] = []
    except (OSError, zipfile.BadZipFile) as e:
        print("ERROR: cannot read %s: %s" % (a.settings, e))
        return 1

    if not found:
        print("ERROR: no res/drawable*/xiaomi_os_logo* resource in %s" % a.settings)
        return 1

    os.makedirs(a.out, exist_ok=True)
    for (resdir, resname), colors in sorted(found.items()):
        if not colors:
            colors = fallback_colors(resdir, resname)
        elif len(colors) == 1:
            colors = [colors[0], colors[0]]
        else:
            colors = colors[:2]
        # three outlines, two target colors: the "By Yudharn" subtitle reuses
        # the accent color of the "YDOS" word
        it = iter([colors[0], colors[1], colors[1]])
        colored = FILL.sub(lambda m: m.group(1) + next(it) + m.group(2), logo)
        d = os.path.join(a.out, "res", resdir)
        os.makedirs(d, exist_ok=True)
        # an XML vector replaces the resource regardless of the target's source format
        with open(os.path.join(d, resname + ".xml"), "w", encoding="utf-8") as f:
            f.write(colored)
        print("REPLACE %s/%s -> Xiaomi YDOS (%s/%s)"
              % (resdir, resname, colors[0], colors[1]))

    with open(os.path.join(a.out, "AndroidManifest.xml"), "w", encoding="utf-8") as f:
        f.write(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<manifest xmlns:android="http://schemas.android.com/apk/res/android"\n'
            '    package="%s">\n'
            '    <overlay android:targetPackage="%s" android:isStatic="true" android:priority="999" />\n'
            '    <application android:hasCode="false" />\n'
            '</manifest>\n' % (PACKAGE, TARGET)
        )
    with open(os.path.join(a.out, "apktool.yml"), "w", encoding="utf-8") as f:
        f.write(
            "version: 2.9.0\n"
            "apkFileName: YdosSettingsOverlay.apk\n"
            "isFrameworkApk: false\n"
            "usesFramework:\n  ids:\n  - 1\n"
            "sdkInfo:\n  minSdkVersion: 29\n  targetSdkVersion: 29\n"
            "packageInfo:\n  forcedPackageId: 127\n"
            "versionInfo:\n  versionCode: 1\n  versionName: 1.0\n"
            "doNotCompress:\n- resources.arsc\n"
        )
    print("OVERLAY %s -> %d logo drawable(s), target %s"
          % (PACKAGE, len(found), TARGET))
    return 0


if __name__ == "__main__":
    sys.exit(main())
