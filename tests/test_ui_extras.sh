#!/usr/bin/env bash
# Regression test for the bundled UI extras:
# devices/marble/product/overlay/Radius.apk is the 25dp rounded popup static
# RRO (target android) and devices/marble/product/media/theme/default/
# framework-res is the theme file that removes the navigation bar space.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

apk="$repo/devices/marble/product/overlay/Radius.apk"
check "Radius overlay shipped" test -f "$apk"
check "Radius overlay package" \
    test "$(python3 "$repo/scripts/apk_index.py" --apk "$apk")" = Radius.overlay
check "Radius overlay has a manifest" \
    bash -c "unzip -l '$apk' | grep -q AndroidManifest.xml"
check "Radius overlay is a static RRO for android" python3 - "$apk" <<'PY'
import struct, sys, zipfile
data = zipfile.ZipFile(sys.argv[1]).read("AndroidManifest.xml")

def strpool(buf, pos):
    _t, hsize, _size, count, _styles, flags, ss, _st = struct.unpack_from("<HHIIIIII", buf, pos)
    base = pos + ss
    offs = struct.unpack_from("<%dI" % count, buf, pos + hsize)
    out = []
    for o in offs:
        p = base + o
        if flags & 0x100:
            p += 2 if buf[p] & 0x80 else 1
            n = buf[p]; p += 1
            if n & 0x80:
                n = ((n & 0x7F) << 8) | buf[p]; p += 1
            out.append(buf[p:p + n].decode("utf-8", "replace"))
        else:
            n = struct.unpack_from("<H", buf, p)[0]; p += 2
            out.append(buf[p:p + n * 2].decode("utf-16-le", "replace"))
    return out

strings, pos = [], 8
while pos + 8 <= len(data):
    ctype, _hs, size = struct.unpack_from("<HHI", data, pos)
    if ctype == 0x0001:
        strings = strpool(data, pos)
    elif ctype == 0x0102:
        ns, name, astart, asize, acount = struct.unpack_from("<IIHHH", data, pos + 16)
        if strings[name] == "overlay":
            attrs = {}
            for i in range(acount):
                p = pos + 16 + astart + i * asize
                _ans, an, raw, _vsz, _res, dtype, dv = struct.unpack_from("<IIIHBBI", data, p)
                key = strings[an]
                attrs[key] = strings[raw] if raw != 0xFFFFFFFF else ("true" if dtype == 0x12 and dv else str(dv))
            assert attrs.get("targetPackage") == "android", attrs
            assert attrs.get("isStatic") == "true", attrs
    pos += size
PY
check "static RRO manifest parsed" true

theme="$repo/devices/marble/product/media/theme/default/framework-res"
check "nav bar theme file shipped" test -f "$theme"
check "nav bar theme file is a zip" bash -c "unzip -l '$theme' >/dev/null"
check "theme removes the nav bar height" \
    bash -c "unzip -p '$theme' theme_values.xml | grep -q 'navigation_bar_height.>0.05dp'"
check "theme removes the landscape nav bar height" \
    bash -c "unzip -p '$theme' theme_values.xml | grep -q 'navigation_bar_height_landscape.>0.05dp'"
check "night theme shipped" bash -c "unzip -l '$theme' | grep -q nightmode/theme_values.xml"

exit "$fail"
