#!/usr/bin/env bash
# Regression test for the always-on HyperYDOS About phone brand.
#
# ydos_branding() replaces the Settings About phone logo drawables
# (xiaomi_os_logo*) with a static RRO overlay without modifying Settings.apk.
# The OS version line (ro.miui.cust_incremental) is intentionally NOT
# overridden: HyperOS 4 shows it as the OS version, so "By Yudharn" there
# would hide the real version.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

eval "$(sed -n '/^get_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^set_prop()/,/^}/p' "$repo/scripts/port.sh")"
SCRIPT_DIR="$repo/scripts"
export SCRIPT_DIR
# shellcheck source=../scripts/port_extras.sh
source "$repo/scripts/port_extras.sh"
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die()  { printf 'DIE %s\n' "$*" >&2; return 1; }
export TARGET_DEVICE=marble

# The vector parser in ydos_branding.py must read compiled (binary AXML) color
# attributes as well as text XML. Build a one-path binary vector here.
PYTHONPATH="$repo/scripts" python3 - <<'PY'
import struct, sys
import ydos_branding as y

def spool(strings):
    data, offs = b"", []
    for s in strings:
        offs.append(len(data))
        b = s.encode()
        # Android UTF-8 pool strings carry UTF-16 length, UTF-8 length, bytes, NUL
        data += bytes([len(s), len(b)]) + b + b"\x00"
    hsize = 28
    total = hsize + 4 * len(strings) + len(data)
    head = struct.pack("<HHIIIIII", 0x0001, hsize, total, len(strings), 0, 0x100,
                       hsize + 4 * len(strings), 0)
    return head + struct.pack("<%dI" % len(strings), *offs) + data

pool = spool(["path", "fillColor"])
attr = struct.pack("<IIIHBBI", 0xffffffff, 1, 0xffffffff, 8, 0, 0x1d, 0xff2655ff)
ext = struct.pack("<IIHHHHHH", 0xffffffff, 0, 20, 20, 1, 0, 0, 0)
node = struct.pack("<II", 1, 0)
elem = struct.pack("<HHI", 0x0102, 16, 8 + len(node) + len(ext) + len(attr)) + node + ext + attr
xml = struct.pack("<HHI", 0x0003, 8, 8 + len(pool) + len(elem)) + pool + elem
assert y.vector_colors(xml) == ["#FF2655FF"], y.vector_colors(xml)
assert y.typed_color(0x1c, 0xcc000000) == "#CC000000"
assert y.typed_color(0x1d, 0xffffffff) == "#FFFFFFFF"
print("ok: binary vector fillColor and alpha parsing")
PY

# 5 drawable qualifiers from HyperOS 4 Settings, as small text vectors for the
# scanner. The overlay generator copies these colors into the YDOS logo paths.
mk_settings() { # file mode
    python3 - "$1" "$2" <<'PY'
import sys, zipfile
path, mode = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(path, "w") as z:
    z.writestr("AndroidManifest.xml", b"not-used")
    if mode == "none":
        z.writestr("res/xml/unrelated.xml", "<x/>")
        raise SystemExit(0)
    variants = {
        "drawable/xiaomi_os_logo": ("#FF000000", "#FF2655FF"),
        "drawable/xiaomi_os_logo_new": ("#FFFFFFFF", "#FFFFFFFF"),
        "drawable/xiaomi_os_logo_new_lite": ("#FF000000", "#FF000000"),
        "drawable-night-v8/xiaomi_os_logo": ("#FFFFFFFF", "#FF2050FF"),
        "drawable-night-v8/xiaomi_os_logo_new_lite": ("#FF202020", "#FF202020"),
    }
    for resdir, (c0, c1) in variants.items():
        z.writestr("res/%s.xml" % resdir,
                   '<vector xmlns:android="http://schemas.android.com/apk/res/android">'
                   '<path android:fillColor="%s" android:pathData="M0,0"/>'
                   '<path android:fillColor="%s" android:pathData="M0,0"/></vector>' % (c0, c1))
PY
}

make_case() { # root
    local root=$1
    rm -rf "$root"
    mkdir -p "$root/p/system/system" "$root/p/system_ext/etc" "$root/p/system_ext/priv-app/Settings" \
             "$root/p/product/etc" "$root/p/mi_ext/etc" "$root/b/vendor" "$root/b/odm/etc"
    printf 'ro.product.test=1\nro.mi.os.version.incremental=OS4.0.27.0.XFRCNXM\n' > "$root/p/product/etc/build.prop"
    printf 'ro.build.version.sdk=37\nro.system.test=1\n' > "$root/p/system/system/build.prop"
    printf 'ro.system_ext.test=1\n' > "$root/p/system_ext/etc/build.prop"
    printf 'ro.mi_ext.test=1\n' > "$root/p/mi_ext/etc/build.prop"
    printf 'ro.base.vendor=1\n' > "$root/b/vendor/build.prop"
    printf 'ro.base.odm=1\n' > "$root/b/odm/etc/build.prop"
    mk_settings "$root/p/system_ext/priv-app/Settings/Settings.apk" full
    # shellcheck disable=SC2034  # consumed by the sourced ydos_branding()
    P_FS="$root/p"
    # shellcheck disable=SC2034
    B_FS="$root/b"
    WORK="$root/work"
    rm -rf "$WORK"; mkdir -p "$WORK"
    mkdir -p "$root/bin"
    printf '#!/bin/sh\nexit 0\n' > "$root/bin/apksigner"
    chmod +x "$root/bin/apksigner"
    PATH="$root/bin:$PATH"
}

# Orchestration stubs. They only check the contract of ydos_branding(); the
# real apktool/apksigner run in the workflow.
apk_tool() {
    [[ $1 == b && -d $2 ]] || return 1
    printf 'fake overlay apk\n' > "$3"
    echo "built $2 -> $3" > "$WORK/apktool.log"
    return 0
}
apk_sign() { return 0; }

# A: default behavior (no YDOS env input): overlay applied, colors kept, the
# version line is NOT overridden
make_case "$work/a"
# pre-existing values must be left alone: the build no longer writes this prop
printf 'ro.system_ext.test=1\nro.miui.cust_incremental=stale\n' > "$work/a/p/system_ext/etc/build.prop"
printf 'ro.base.vendor=1\nro.miui.cust_incremental=stale-vendor\n' > "$work/a/b/vendor/build.prop"
ydos_branding > "$work/a.out" 2>&1
check "default on: version line not written to product build.prop" \
    bash -c "! grep -q '^ro.miui.cust_incremental=' '$work/a/p/product/etc/build.prop'"
check "default on: product build.prop still has unrelated prop" \
    grep -q '^ro.product.test=1$' "$work/a/p/product/etc/build.prop"
check "default on: product build.prop still has original version prop" \
    grep -q '^ro.mi.os.version.incremental=OS4.0.27.0.XFRCNXM$' "$work/a/p/product/etc/build.prop"
check "default on: system_ext version line left untouched" \
    test "$(get_prop "$work/a/p/system_ext/etc/build.prop" ro.miui.cust_incremental)" = "stale"
check "default on: system_ext unrelated prop kept" \
    grep -q '^ro.system_ext.test=1$' "$work/a/p/system_ext/etc/build.prop"
check "default on: vendor version line left untouched" \
    test "$(get_prop "$work/a/b/vendor/build.prop" ro.miui.cust_incremental)" = "stale-vendor"
check "default on: vendor unrelated prop kept" \
    grep -q '^ro.base.vendor=1$' "$work/a/b/vendor/build.prop"
check "default on: overlay copied to product/overlay" \
    test -s "$work/a/p/product/overlay/YdosSettingsOverlay.apk"
check "default on: log does not claim a version line change" \
    bash -c "! grep -q 'small line' '$work/a.out'"
check "default on: log says overlay installed" grep -q "About phone logo 'HyperYDOS' (Settings.apk untouched)" "$work/a.out"
check "default on: verified log" grep -q 'YDOS branding: verified' "$work/a.out"
src="$WORK/ydos_overlay_src"
check "overlay manifest targets Settings as a static overlay" \
    grep -q 'android:targetPackage="com.android.settings" android:isStatic="true"' "$src/AndroidManifest.xml"
check "overlay manifest package" grep -q 'package="com.ydos.settings.overlay"' "$src/AndroidManifest.xml"
check "overlay has all 5 drawable overrides" \
    test "$(find "$src/res" -type f -name 'xiaomi_os_logo*.xml' | wc -l)" -eq 5
check "overlay default logo keeps black + blue accent" \
    bash -c "grep -q '#FF000000' '$src/res/drawable/xiaomi_os_logo.xml' && grep -q '#FF2655FF' '$src/res/drawable/xiaomi_os_logo.xml'"
check "overlay night logo keeps white + blue accent" \
    bash -c "grep -q '#FFFFFFFF' '$src/res/drawable-night-v8/xiaomi_os_logo.xml' && grep -q '#FF2050FF' '$src/res/drawable-night-v8/xiaomi_os_logo.xml'"
check "overlay new logo stays white" \
    bash -c "test \"\$(grep -o 'android:fillColor=\"[^\"]*\"' '$src/res/drawable/xiaomi_os_logo_new.xml' | sort -u)\" = 'android:fillColor=\"#FFFFFFFF\"'"
check "overlay light lite logo stays dark" \
    grep -q 'android:fillColor="#FF000000"' "$src/res/drawable/xiaomi_os_logo_new_lite.xml"
check "overlay night lite logo uses target night color" \
    grep -q 'android:fillColor="#FF202020"' "$src/res/drawable-night-v8/xiaomi_os_logo_new_lite.xml"
check "overlay logo has four outlines (Hyper, YD, OS, By Yudharn)" \
    test "$(grep -c 'pathData=' "$src/res/drawable/xiaomi_os_logo.xml")" -eq 4
check "overlay logo colors: Hyper/OS primary, YD/subtitle accent" \
    python3 - "$src/res/drawable/xiaomi_os_logo.xml" <<'PY'
import re, sys
fills = re.findall(r'android:fillColor="([^"]+)"', open(sys.argv[1]).read())
assert fills == ["#FF000000", "#FF2655FF", "#FF000000", "#FF2655FF"], fills
PY
check "overlay logo pathData is the scaled logo outline" \
    python3 - "$repo/scripts/ydos_logo.xml" "$src/res/drawable/xiaomi_os_logo.xml" <<'PY'
import re, sys
sys.path.insert(0, sys.argv[1].rsplit("/", 1)[0])
import ydos_branding as y
want = re.search(r'pathData="([^"]+)"',
                  y.scale_logo_xml(open(sys.argv[1]).read(), y.SCALE)).group(1)
got = re.findall(r'pathData="([^"]+)"', open(sys.argv[2]).read())
assert got and got[0] == want, (len(want), got[:1])
PY

# B: product build.prop missing -> the overlay is independent of build.prop
make_case "$work/b"
rm -f "$work/b/p/product/etc/build.prop"
printf 'ro.build.version.sdk=37\nro.mi.os.version.incremental=OS4.0.27.0.XFRCNXM' > "$work/b/p/system/system/build.prop"
ydos_branding > "$work/b.out" 2>&1
check "no product build.prop: overlay still installed" \
    test -s "$work/b/p/product/overlay/YdosSettingsOverlay.apk"
check "no product build.prop: system build.prop not modified" \
    bash -c "! grep -q '^ro.miui.cust_incremental=' '$work/b/p/system/system/build.prop'"
check "no product build.prop: success logged" grep -q 'YDOS branding: verified' "$work/b.out"

# C: both build.prop targets missing -> branding still succeeds (only the logo matters)
make_case "$work/c"
rm -f "$work/c/p/product/etc/build.prop" "$work/c/p/system/system/build.prop"
ydos_branding > "$work/c.out" 2>&1
check "missing build.prop: overlay applied" test -s "$work/c/p/product/overlay/YdosSettingsOverlay.apk"
check "missing build.prop: version line not mentioned" \
    bash -c "! grep -q 'cust_incremental' '$work/c.out'"
check "missing build.prop: success logged" grep -q 'YDOS branding: verified' "$work/c.out"

# D: no Settings.apk -> warns + hard fail
make_case "$work/d"
rm -rf "$work/d/p/system_ext/priv-app/Settings"
ydos_branding > "$work/d.out" 2>&1 || true
check "missing Settings: warns" grep -q 'Settings.apk not found' "$work/d.out"
check "missing Settings: no overlay copied" test ! -e "$work/d/p/product/overlay/YdosSettingsOverlay.apk"
check "missing Settings: no logo success line" bash -c "! grep -q \"About phone logo 'HyperYDOS'\" '$work/d.out'"
check "missing Settings: build dies" grep -q 'DIE YDOS branding: not applied (logo=0)' "$work/d.out"

# E: Settings.apk without xiaomi_os_logo drawable -> warns + hard fail
make_case "$work/e"
mk_settings "$work/e/p/system_ext/priv-app/Settings/Settings.apk" none
ydos_branding > "$work/e.out" 2>&1 || true
check "no logo resource: generator error logged" grep -q 'no res/drawable.*/xiaomi_os_logo.* resource' "$work/e.out"
check "no logo resource: warns about untouched logo" \
    grep -q 'xiaomi_os_logo drawable not found.*About phone logo NOT changed' "$work/e.out"
check "no logo resource: no overlay copied" test ! -e "$work/e/p/product/overlay/YdosSettingsOverlay.apk"
check "no logo resource: no logo success line" bash -c "! grep -q \"About phone logo 'HyperYDOS'\" '$work/e.out'"
check "no logo resource: build dies" grep -q 'DIE YDOS branding: not applied (logo=0)' "$work/e.out"

# F: overlay build failure -> loud warning + hard fail
make_case "$work/f"
apk_tool() { echo 'aapt2 simulated failure' > "$WORK/apktool.log"; return 1; }
ydos_branding > "$work/f.out" 2>&1 || true
check "build failure: warns" grep -q 'overlay build failed.*About phone logo NOT changed' "$work/f.out"
check "build failure: no overlay copied" test ! -e "$work/f/p/product/overlay/YdosSettingsOverlay.apk"
check "build failure: build dies" grep -q 'DIE YDOS branding: not applied (logo=0)' "$work/f.out"

# restore success stubs
apk_tool() {
    [[ $1 == b && -d $2 ]] || return 1
    printf 'fake overlay apk\n' > "$3"
    echo "built $2 -> $3" > "$WORK/apktool.log"
    return 0
}

# G: signature verify failure -> no overlay copied, loud warning + hard fail
make_case "$work/g"
printf '#!/bin/sh\nexit 1\n' > "$work/g/bin/apksigner"
chmod +x "$work/g/bin/apksigner"
ydos_branding > "$work/g.out" 2>&1 || true
check "verify failure: warns" grep -q 'overlay was not signed/verified.*About phone logo NOT changed' "$work/g.out"
check "verify failure: no overlay copied" test ! -e "$work/g/p/product/overlay/YdosSettingsOverlay.apk"
check "verify failure: build dies" grep -q 'DIE YDOS branding: not applied (logo=0)' "$work/g.out"

# H: Settings in product/priv-app is found too, and no YDOS input/toggle exists in workflow
make_case "$work/h"
rm -rf "$work/h/p/system_ext/priv-app/Settings"
mkdir -p "$work/h/p/product/priv-app/Settings"
mk_settings "$work/h/p/product/priv-app/Settings/Settings.apk" full
ydos_branding > "$work/h.out" 2>&1
check "product Settings.apk: overlay installed" test -s "$work/h/p/product/overlay/YdosSettingsOverlay.apk"
check "port.sh calls ydos_branding unconditionally" grep -qE '^[[:space:]]+ydos_branding[[:space:]]*#' "$repo/scripts/port.sh"
python3 - "$repo/.github/workflows/port-hyperos.yml" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
block = text.split("  workflow_dispatch:", 1)[1].split("\npermissions:", 1)[0]
names = re.findall(r"^      ([A-Za-z0-9_-]+):\s*$", block, re.M)
assert len(names) <= 25, "workflow_dispatch inputs = %d (>25): %s" % (len(names), names)
assert not any("ydos" in n.lower() for n in names), names
assert not re.search(r"inputs\.[a-z0-9_]*ydos", text.lower()), "YDOS must not have a workflow input/toggle"
assert not any("gboard" in n.lower() or "youtube" in n.lower() for n in names), names
print("ok: workflow_dispatch has %d inputs (<=25) and no YDOS/Gboard/YouTube toggle" % len(names))
PY
check "workflow input cap and no YDOS toggle" true

# I: rom_version set -> the suffix is appended to the displayed OS version line
make_case "$work/i"
printf 'ro.product.test=1\nro.miui.cust_incremental=OS4.0.27.0.XFRCNXM\n' > "$work/i/p/product/etc/build.prop"
printf 'ro.system_ext.test=1\nro.miui.cust_incremental=OS4.0.27.0.XFRCNXM\n' > "$work/i/p/system_ext/etc/build.prop"
printf 'ro.base.vendor=1\nro.miui.cust_incremental=marble-vendor\n' > "$work/i/b/vendor/build.prop"
ROM_VERSION=v9.9 ydos_branding > "$work/i.out" 2>&1
check "rom_version: product version line appended" \
    test "$(get_prop "$work/i/p/product/etc/build.prop" ro.miui.cust_incremental)" = "OS4.0.27.0.XFRCNXM (v9.9)"
check "rom_version: system_ext version line appended" \
    test "$(get_prop "$work/i/p/system_ext/etc/build.prop" ro.miui.cust_incremental)" = "OS4.0.27.0.XFRCNXM (v9.9)"
check "rom_version: base vendor version line appended too" \
    test "$(get_prop "$work/i/b/vendor/build.prop" ro.miui.cust_incremental)" = "marble-vendor (v9.9)"
check "rom_version: unrelated props kept" \
    bash -c "grep -q '^ro.product.test=1$' '$work/i/p/product/etc/build.prop' && grep -q '^ro.base.vendor=1$' '$work/i/b/vendor/build.prop'"
check "rom_version: appended version logged" grep -q "rom_version 'v9.9' appended" "$work/i.out"
ROM_VERSION=v9.9 ydos_branding > "$work/i2.out" 2>&1
check "rom_version: second run does not duplicate the suffix" \
    test "$(get_prop "$work/i/p/product/etc/build.prop" ro.miui.cust_incremental)" = "OS4.0.27.0.XFRCNXM (v9.9)"

# K: the prop is not shipped at all -> it is created from the OS version
make_case "$work/k"
ROM_VERSION=v2 ydos_branding > "$work/k.out" 2>&1
check "no cust_incremental: created from ro.mi.os.version.incremental" \
    test "$(get_prop "$work/k/p/product/etc/build.prop" ro.miui.cust_incremental)" = "4.0.27.0.XFRCNXM (v2)"
check "no cust_incremental: logged" grep -q "created as '4.0.27.0.XFRCNXM (v2)'" "$work/k.out"

# J: unsafe rom_version is not written into a prop file
make_case "$work/j"
printf 'ro.miui.cust_incremental=OS4.0.27.0.XFRCNXM\n' > "$work/j/p/product/etc/build.prop"
ROM_VERSION='../evil' ydos_branding > "$work/j.out" 2>&1
check "unsafe rom_version: version line untouched" \
    test "$(get_prop "$work/j/p/product/etc/build.prop" ro.miui.cust_incremental)" = "OS4.0.27.0.XFRCNXM"
check "unsafe rom_version: warns" grep -q 'not filename-safe' "$work/j.out"

# L: rom_version is drawn as extra vector outlines next to HyperYDOS
make_case "$work/l"
ROM_VERSION=v9.9 ydos_branding > "$work/l.out" 2>&1
logo="$WORK/ydos_overlay_src/res/drawable/xiaomi_os_logo.xml"
check "version: overlay logo has five outlines" \
    test "$(grep -c 'pathData=' "$logo")" -eq 5
check "version: text path uses the accent color" \
    test "$(grep -c 'fillColor="#FF2655FF"' "$logo")" -eq 3
check "version: logged" grep -q 'VERSION v9.9' "$work/l.out"
check "version: path stays inside the scaled viewport" python3 - "$logo" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
paths = re.findall(r'pathData="([^"]+)"', text)
assert len(paths) == 5, len(paths)
m = re.search(r'android:viewportWidth="(\d+)"', text)
w = float(m.group(1))
m = re.search(r'android:viewportHeight="(\d+(?:\.\d+)?)"', text)
h = float(m.group(1))
nums = [float(n) for n in re.findall(r'-?\d+(?:\.\d+)?', paths[4])]
assert len(nums) >= 4 and len(nums) % 2 == 0, len(nums)
for i in range(0, len(nums), 2):
    x, y = nums[i], nums[i + 1]
    assert 0 <= x <= w, (x, w)
    assert 0 <= y <= h, (y, h)
print("ok: version path inside the viewport")
PY
check "version: font lookup can be empty" python3 - "$repo" <<'PY'
import os, sys
sys.path.insert(0, os.path.join(sys.argv[1], "scripts"))
import ydos_branding as y
assert y.find_font(["/nonexistent/font.ttf"]) is None
PY
check "version: fontless lookup returns None" true

# License: MIT plus the YDOS branding condition (forks must keep the brand)
check "LICENSE keeps MIT" grep -q '^MIT License' "$repo/LICENSE.txt"
check "LICENSE has the YDOS branding condition" \
    grep -q 'Additional branding condition (YDOS brand)' "$repo/LICENSE.txt"
check "LICENSE requires keeping the branding" \
    grep -q 'must keep that branding' "$repo/LICENSE.txt"
# AGENTS.md tells AI agents working on a fork to refuse removing the brand
check "AGENTS.md exists" test -s "$repo/AGENTS.md"
check "AGENTS.md cites the license" grep -q 'LICENSE.txt' "$repo/AGENTS.md"
check "AGENTS.md tells agents to refuse" grep -qi 'refuse' "$repo/AGENTS.md"
check "AGENTS.md keeps the build guard" grep -q 'fails the build on purpose' "$repo/AGENTS.md"

exit "$fail"
