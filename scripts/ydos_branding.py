#!/usr/bin/env python3
"""ydos_branding.py - generate the static RRO overlay source for the About phone
"HyperYDOS" logo.

The About phone title is not a string resource: MiuiVersionCard draws a vector
logo (drawable/xiaomi_os_logo*.xml). This scans the ported Settings.apk for every
qualifier of those drawables and writes an overlay source with the same resource
names pointing at scripts/ydos_logo.xml. The target vector's path colors are
preserved so the light/night and blur/lite variants stay readable. The original
Settings.apk is not modified, so its platform signature stays intact.

The logo has four outlines: "Hyper", "YD", "OS" (Inter Bold) and the small
centered "By Yudharn" subtitle (Inter Regular). "Hyper" and "OS" take the
target's primary color, while "YD" and the subtitle reuse the second (accent)
color. The whole logo and the version suffix (when
--version is given) are scaled by SCALE (1.5): the vector size attributes and
every path coordinate are multiplied by SCALE, and the version text size,
x and baseline follow the same factor.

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
# The whole About phone logo (Hyper / YDOS / By Yudharn) and the version
# suffix are scaled by this factor: the vector size attributes and every
# pathData number are multiplied by SCALE, and the version text size,
# x and baseline are scaled the same way.
SCALE = 1.5

_NUM = re.compile(r"-?\d+(?:\.\d+)?")

def scale_number(tok, k):
    v = float(tok) * k
    out = "%.2f" % v
    if "." in out:
        out = out.rstrip("0").rstrip(".")
    return out

def scale_svg_numbers(s, k):
    return _NUM.sub(lambda m: scale_number(m.group(0), k), s)

def scale_logo_xml(text, k):
    """Scale a vector drawable XML: root size attributes and pathData numbers."""
    def attr(m):
        return m.group(1) + scale_number(m.group(2), k) + m.group(3)
    text = re.sub(r'(android:width=")([0-9.]+)(dp")', attr, text)
    text = re.sub(r'(android:height=")([0-9.]+)(dp")', attr, text)
    text = re.sub(r'(android:viewportWidth=")([0-9.]+)(")', attr, text)
    text = re.sub(r'(android:viewportHeight=")([0-9.]+)(")', attr, text)
    return re.sub(r'(android:pathData=")([^"]*)(")',
                   lambda m: m.group(1) + scale_svg_numbers(m.group(2), k) + m.group(3),
                   text)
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


# ---------------------------------------------------------------- version text
# The rom_version suffix is drawn next to "HyperYDOS" as extra vector outlines:
# the logo is a vector drawable, so the text has to become paths. A minimal
# TrueType reader is enough (cmap + hmtx + glyf, quadratic outlines).
FONT_CANDIDATES = [
    os.path.join(HERE, "fonts", "Inter-Regular.ttf"),
    os.path.join(HERE, "fonts", "DejaVuSans.ttf"),
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    "/usr/share/fonts/TTF/DejaVuSans.ttf",
]
SAFE_VERSION = re.compile(r"[^A-Za-z0-9._-]")


def find_font(candidates=FONT_CANDIDATES):
    for path in candidates:
        if os.path.isfile(path):
            return path
    return None


class Font:
    """Minimal TrueType reader: cmap (format 4/12), hmtx advances, glyf outlines."""

    def __init__(self, path):
        with open(path, "rb") as f:
            self.data = f.read()
        d = self.data
        if len(d) < 12 or d[:4] not in (b"\x00\x01\x00\x00", b"true", b"OTTO"):
            raise ValueError("not a TrueType font")
        num = struct.unpack_from(">H", d, 4)[0]
        self.tables = {}
        for i in range(num):
            tag, _check, off, length = struct.unpack_from(">4sIII", d, 12 + i * 16)
            self.tables[tag.decode("latin1")] = (off, length)
        for need in ("head", "maxp", "hhea", "hmtx", "loca", "glyf", "cmap"):
            if need not in self.tables:
                raise ValueError("font without %s table" % need)
        head = self.tables["head"][0]
        self.units_per_em = struct.unpack_from(">H", d, head + 18)[0]
        self.index_to_loc = struct.unpack_from(">h", d, head + 50)[0]
        self.num_glyphs = struct.unpack_from(">H", d, self.tables["maxp"][0] + 4)[0]
        hhea = self.tables["hhea"][0]
        self.num_hmetrics = struct.unpack_from(">H", d, hhea + 34)[0]
        self.cmap4, self.cmap12 = self._cmap_subtables()

    def _cmap_subtables(self):
        d, off = self.data, self.tables["cmap"][0]
        n = struct.unpack_from(">H", d, off + 2)[0]
        fmt4 = fmt12 = None
        for i in range(n):
            _pid, _eid, sub = struct.unpack_from(">HHI", d, off + 4 + i * 8)
            pos = off + sub
            fmt = struct.unpack_from(">H", d, pos)[0]
            if fmt == 4 and fmt4 is None:
                fmt4 = pos
            elif fmt == 12 and fmt12 is None:
                fmt12 = pos
        return fmt4, fmt12

    def glyph_id(self, ch):
        c = ord(ch)
        d = self.data
        if self.cmap4 is not None and c <= 0xFFFF:
            pos = self.cmap4
            seg = struct.unpack_from(">H", d, pos + 6)[0] // 2
            end = pos + 14
            start = end + seg * 2 + 2
            delta = start + seg * 2
            ro = delta + seg * 2
            for i in range(seg):
                end_c = struct.unpack_from(">H", d, end + i * 2)[0]
                if c > end_c:
                    continue
                start_c = struct.unpack_from(">H", d, start + i * 2)[0]
                if c < start_c:
                    return None
                id_delta = struct.unpack_from(">h", d, delta + i * 2)[0]
                id_ro = struct.unpack_from(">H", d, ro + i * 2)[0]
                if id_ro == 0:
                    return (c + id_delta) & 0xFFFF
                addr = ro + i * 2 + id_ro + 2 * (c - start_c)
                gid = struct.unpack_from(">H", d, addr)[0]
                return (gid + id_delta) & 0xFFFF if gid else None
            return None
        if self.cmap12 is not None:
            pos = self.cmap12
            groups = struct.unpack_from(">I", d, pos + 12)[0]
            for i in range(groups):
                s, e, g = struct.unpack_from(">III", d, pos + 16 + i * 12)
                if s <= c <= e:
                    return g + (c - s)
        return None

    def advance(self, gid):
        if self.num_hmetrics == 0:
            return 0
        idx = min(gid, self.num_hmetrics - 1)
        return struct.unpack_from(">H", self.data, self.tables["hmtx"][0] + idx * 4)[0]

    def _glyph_range(self, gid):
        d, loca = self.data, self.tables["loca"][0]
        if self.index_to_loc == 0:
            return (struct.unpack_from(">H", d, loca + gid * 2)[0] * 2,
                    struct.unpack_from(">H", d, loca + gid * 2 + 2)[0] * 2)
        return (struct.unpack_from(">I", d, loca + gid * 4)[0],
                struct.unpack_from(">I", d, loca + gid * 4 + 4)[0])

    def _contours(self, gid, depth=0):
        """List of contours, each a list of (x, y, on_curve)."""
        if depth > 4:
            return []
        d = self.data
        start, end = self._glyph_range(gid)
        if start == end:
            return []
        base = self.tables["glyf"][0] + start
        nc = struct.unpack_from(">h", d, base)[0]
        if nc < 0:
            return self._composite(base, depth)
        ends = struct.unpack_from(">%dH" % nc, d, base + 10) if nc else ()
        npts = ends[-1] + 1 if nc else 0
        pos = base + 10 + nc * 2
        ilen = struct.unpack_from(">H", d, pos)[0]
        pos += 2 + ilen
        flags = []
        while len(flags) < npts:
            f = d[pos]
            pos += 1
            flags.append(f)
            if f & 8:
                flags += [f] * d[pos]
                pos += 1
        flags = flags[:npts]
        xs, x = [], 0
        for f in flags:
            if f & 2:
                dx = d[pos]
                pos += 1
                if not f & 16:
                    dx = -dx
            elif f & 16:
                dx = 0
            else:
                dx = struct.unpack_from(">h", d, pos)[0]
                pos += 2
            x += dx
            xs.append(x)
        ys, y = [], 0
        for f in flags:
            if f & 4:
                dy = d[pos]
                pos += 1
                if not f & 32:
                    dy = -dy
            elif f & 32:
                dy = 0
            else:
                dy = struct.unpack_from(">h", d, pos)[0]
                pos += 2
            y += dy
            ys.append(y)
        out, first = [], 0
        for e in ends:
            out.append([(xs[i], ys[i], bool(flags[i] & 1)) for i in range(first, e + 1)])
            first = e + 1
        return out

    def _composite(self, base, depth):
        d, pos, contours = self.data, base + 10, []
        while True:
            flags, gid = struct.unpack_from(">HH", d, pos)
            pos += 4
            if flags & 1:
                a1, a2 = struct.unpack_from(">hh", d, pos)
                pos += 4
            else:
                a1, a2 = struct.unpack_from(">bb", d, pos)
                pos += 2
            if flags & 8:
                pos += 2
            elif flags & 0x40:
                pos += 4
            elif flags & 0x80:
                pos += 8
            dx, dy = (a1, a2) if flags & 2 else (0, 0)
            for c in self._contours(gid, depth + 1):
                contours.append([(x + dx, y + dy, on) for x, y, on in c])
            if not flags & 0x20:
                return contours

    def glyph_path(self, gid, scale, x0, baseline):
        def pt(p):
            return (x0 + p[0] * scale, baseline - p[1] * scale)

        out = []
        for contour in self._contours(gid):
            n = len(contour)
            if not n:
                continue
            if contour[0][2]:
                start, idx = contour[0], 0
            elif contour[-1][2]:
                start, idx = contour[-1], n - 1
            else:
                start = ((contour[0][0] + contour[-1][0]) / 2.0,
                         (contour[0][1] + contour[-1][1]) / 2.0, True)
                idx = 0
            out.append("M %.2f %.2f" % pt(start))
            prev = None
            for j in range(1, n + 1):
                p = contour[(idx + j) % n]
                if p[2]:
                    if prev is not None:
                        out.append("Q %.2f %.2f %.2f %.2f" % (pt(prev) + pt(p)))
                        prev = None
                    else:
                        out.append("L %.2f %.2f" % pt(p))
                else:
                    if prev is not None:
                        mid = ((prev[0] + p[0]) / 2.0, (prev[1] + p[1]) / 2.0, True)
                        out.append("Q %.2f %.2f %.2f %.2f" % (pt(prev) + pt(mid)))
                    prev = p
            out.append("Z")
        return " ".join(out)


def text_path(font, text, size, x, baseline):
    """SVG path data for text and the total advance width."""
    scale = size / font.units_per_em
    parts, cx = [], x
    for ch in text:
        gid = font.glyph_id(ch)
        if gid is None:
            continue
        path = font.glyph_path(gid, scale, cx, baseline)
        if path:
            parts.append(path)
        cx += font.advance(gid) * scale
    return " ".join(parts), cx - x


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--settings", required=True, help="ported Settings.apk")
    ap.add_argument("--out", required=True, help="overlay source directory")
    ap.add_argument("--version", default="",
                    help="optional ROM version suffix drawn next to the logo")
    a = ap.parse_args()
    version = SAFE_VERSION.sub("", a.version or "")[:20]

    try:
        with open(LOGO, encoding="utf-8") as f:
            logo = f.read()
    except OSError as e:
        print("ERROR: cannot read %s: %s" % (LOGO, e))
        return 1
    # the logo (and the version text below) is scaled by SCALE
    logo = scale_logo_xml(logo, SCALE)
    try:
        root = ET.fromstring(logo)
    except ET.ParseError as e:
        print("ERROR: %s is not valid XML: %s" % (LOGO, e))
        return 1
    paths = [el for el in root.iter() if el.tag.rsplit("}", 1)[-1] == "path"]
    if (root.tag.rsplit("}", 1)[-1] != "vector" or len(paths) != 4
            or not all(el.get("{%s}pathData" % ANDROID_NS) for el in paths)):
        print("ERROR: %s must be a vector drawable with four path outlines" % LOGO)
        return 1
    if len(FILL.findall(logo)) != 4:
        print("ERROR: %s must have four fillColor attributes" % LOGO)
        return 1

    ver_path, ver_w = "", 0.0
    if version:
        font_path = find_font()
        if not font_path:
            print("WARN no font found for the version text, skipped")
        else:
            try:
                font = Font(font_path)
                # scale the version text the same way as the logo (SCALE)
                ver_x, ver_base = 392 * SCALE, 42 * SCALE
                ver_max_w = 104 * SCALE
                ver_path, ver_w = text_path(font, version, 20.0 * SCALE, ver_x, ver_base)
                if ver_w > ver_max_w:
                    ver_path, ver_w = text_path(font, version,
                                                 20.0 * SCALE * (ver_max_w / ver_w),
                                                 ver_x, ver_base)
                print("VERSION %s drawn next to the logo (%.0f units wide)" % (version, ver_w))
            except (OSError, ValueError, struct.error) as e:
                print("WARN cannot render the version text: %s" % e)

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
        # four outlines, two target colors: Hyper/OS use the primary color,
        # YD and the "By Yudharn" subtitle use the accent color
        it = iter([colors[0], colors[1], colors[0], colors[1]])
        colored = FILL.sub(lambda m: m.group(1) + next(it) + m.group(2), logo)
        if ver_path:
            colored = colored.replace(
                "</vector>",
                '    <path\n        android:fillColor="%s"\n'
                '        android:pathData="%s" />\n</vector>' % (colors[1], ver_path))
        d = os.path.join(a.out, "res", resdir)
        os.makedirs(d, exist_ok=True)
        # an XML vector replaces the resource regardless of the target's source format
        with open(os.path.join(d, resname + ".xml"), "w", encoding="utf-8") as f:
            f.write(colored)
        print("REPLACE %s/%s -> HyperYDOS (%s/%s)"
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
