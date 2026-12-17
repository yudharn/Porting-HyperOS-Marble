#!/usr/bin/env bash
# Regression test for scripts/apk_logo_patch.py: the zip-level About phone logo
# swap (no apktool rebuild). Builds a synthetic APK with one compiled binary
# vector XML (written by an independent minimal AXML writer in this test), runs
# the patcher, then reads the result back and checks the YDOS path data landed
# in the <path> elements, the viewport was updated, other entries are untouched
# and the stale META-INF signature files were dropped.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

check "logo patcher exists" test -f "$repo/scripts/apk_logo_patch.py"
check "YDOS logo source present" test -f "$repo/scripts/ydos_logo.xml"

python3 - "$repo" "$work" <<'PY'
import os, struct, sys, zipfile

repo, work = sys.argv[1], sys.argv[2]

# ---------------- minimal independent AXML writer (vector + 2 paths) ----------------
def pool(strings):
    data = bytearray()
    offs = []
    for s in strings:
        offs.append(len(data))
        raw = s.encode("utf-8")
        chars = len(s.encode("utf-16-le")) // 2
        if chars > 0x7F:
            data.append(0x80 | (chars >> 8))
        data.append(chars & 0xFF)
        if len(raw) > 0x7F:
            data.append(0x80 | (len(raw) >> 8))
        data.append(len(raw) & 0xFF)
        data += raw + b"\x00"
    while len(data) % 4:
        data.append(0)
    hsize = 28
    size = hsize + 4 * len(strings) + len(data)
    out = struct.pack("<HHI", 0x0001, hsize, size)
    out += struct.pack("<IIIII", len(strings), 0, 0x100, hsize + 4 * len(strings), 0)
    for o in offs:
        out += struct.pack("<I", o)
    return out + bytes(data)

def start_elem(name, attrs):
    # attrs: list of (name, raw_idx or 0xFFFFFFFF, dtype, data)
    body = struct.pack("<II", 0xFFFFFFFF, name)          # ns, name
    body += struct.pack("<HHHHHH", 20, 20, len(attrs), 0, 0, 0)
    for an, raw, dtype, data in attrs:
        body += struct.pack("<III", 0xFFFFFFFF, an, raw)
        body += struct.pack("<HBBI", 8, 0, dtype, data)
    size = 8 + 8 + len(body)
    return struct.pack("<HHI", 0x0102, 16, size) + struct.pack("<II", 1, 0xFFFFFFFF) + body

def end_elem(name):
    return struct.pack("<HHI", 0x0103, 16, 24) + struct.pack("<IIII", 1, 0xFFFFFFFF, 0xFFFFFFFF, name)

names = ["viewportWidth", "viewportHeight", "fillColor", "pathData",
         "vector", "path", "old_path_1", "old_path_2"]
vpw, vph, fc, pd, vec, path, op1, op2 = range(8)
axml = struct.pack("<HHI", 0x0003, 8, 0) + pool(names)
axml += start_elem(vec, [(vpw, 0xFFFFFFFF, 0x04, struct.unpack("<I", struct.pack("<f", 3471.0))[0]),
                         (vph, 0xFFFFFFFF, 0x04, struct.unpack("<I", struct.pack("<f", 492.0))[0])])
axml += start_elem(path, [(fc, 0xFFFFFFFF, 0x1D, 0xFF000000),
                          (pd, op1, 0x03, op1)])
axml += end_elem(path)
axml += start_elem(path, [(fc, 0xFFFFFFFF, 0x1D, 0xFF2655FF),
                          (pd, op2, 0x03, op2)])
axml += end_elem(path)
axml += end_elem(vec)
axml = axml[:4] + struct.pack("<I", len(axml)) + axml[8:]

src = os.path.join(work, "Settings.apk")
with zipfile.ZipFile(src, "w") as z:
    z.writestr(zipfile.ZipInfo("AndroidManifest.xml"), b"\x03\x00\x08\x00binary-manifest")
    z.writestr(zipfile.ZipInfo("res/drawable/xiaomi_os_logo.xml"), axml)
    z.writestr(zipfile.ZipInfo("res/drawable/other_icon.xml"), b"\x03\x00\x08\x00other")
    z.writestr(zipfile.ZipInfo("classes.dex"), b"dex\n035\x00fake-dex")
    z.writestr(zipfile.ZipInfo("META-INF/CERT.SF"), b"stale-signature")
print("fixture APK written")
PY
check "synthetic APK created" test -s "$work/Settings.apk"

python3 "$repo/scripts/apk_logo_patch.py" --apk "$work/Settings.apk" --out "$work/patched.apk" > "$work/patch.log" 2>&1
check "patcher succeeded on the synthetic APK" \
    grep -q '^RESULT patched 1 drawable(s)' "$work/patch.log"
check "patched APK exists" test -s "$work/patched.apk"

python3 - "$repo" "$work" <<'PY'
import os, struct, sys, zipfile
import importlib.util

repo, work = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location("ydos_branding", os.path.join(repo, "scripts", "ydos_branding.py"))
yb = importlib.util.module_from_spec(spec)
spec.loader.exec_module(yb)

orig = zipfile.ZipFile(os.path.join(work, "Settings.apk"))
new = zipfile.ZipFile(os.path.join(work, "patched.apk"))

# non-drawable entries unchanged, stale signature dropped
assert "META-INF/CERT.SF" not in new.namelist(), "stale signature not dropped"
for n in ("AndroidManifest.xml", "res/drawable/other_icon.xml", "classes.dex"):
    assert orig.read(n) == new.read(n), "%s changed" % n

data = new.read("res/drawable/xiaomi_os_logo.xml")
pos, strings = 8, []
while pos + 8 <= len(data):
    t, h, s = struct.unpack_from("<HHI", data, pos)
    if t == 1:
        strings = yb.strpool(data, pos)
    elif t == 0x0102:
        name = strings[struct.unpack_from("<I", data, pos + 20)[0]]
        astart, asize, acount = struct.unpack_from("<HHH", data, pos + 24)
        for i in range(acount):
            p = pos + 16 + astart + i * asize
            _ns, an, raw, _v, _r, dtype, dv = struct.unpack_from("<IIIHBBI", data, p)
            if name == "path" and strings[an] == "pathData":
                assert dtype == 3 and strings[dv].startswith("M"), "pathData not a path string"
                assert "old_path" not in strings[dv], "old path kept"
            if name == "vector" and strings[an] == "viewportWidth":
                assert abs(struct.unpack("<f", struct.pack("<I", dv))[0] - 500.0) < 0.01, "viewportWidth not patched"
            if name == "vector" and strings[an] == "viewportHeight":
                assert abs(struct.unpack("<f", struct.pack("<I", dv))[0] - 110.0) < 0.01, "viewportHeight not patched"
    pos += s
colors = yb.vector_colors(data)
assert colors == ["#FF000000", "#FF2655FF"], "path colors not preserved: %r" % (colors,)
print("patched AXML verified: YDOS paths, viewport 500x110, colors preserved")
PY
check "patched AXML reads back as a valid YDOS vector" true

# the CI workflow uses the patcher and no longer rebuilds Settings with apktool
check "workflow uses apk_logo_patch.py" \
    grep -q 'apk_logo_patch.py' "$repo/.github/workflows/patch-settings-apk.yml"
check "workflow does not rebuild Settings with apktool" \
    bash -c "! grep -qE 'apktool.jar b /tmp/settings_decoded' '$repo/.github/workflows/patch-settings-apk.yml'"
check "workflow signs the artifacts" \
    grep -q 'apksigner' "$repo/.github/workflows/patch-settings-apk.yml"

exit "$fail"
