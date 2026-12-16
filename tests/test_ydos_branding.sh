#!/usr/bin/env bash
# Regression test for the always-on Xiaomi YDOS About phone brand.
#
# y dos_branding() replaces the Settings About phone logo drawables
# (xiaomi_os_logo*) with a static RRO overlay and sets ro.miui.cust_incremental
# to "YDOS | <HyperOS version>" without modifying Settings.apk. The version gets
# a zero-width non-joiner after the first number so getSimpleOSVersion()'s
# four-part version regex does not strip the YDOS prefix.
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

make_case() { # root [version]
    local root=$1 ver=${2-OS4.0.27.0.XFRCNXM}
    rm -rf "$root"
    mkdir -p "$root/p/system/system" "$root/p/system_ext/etc" "$root/p/system_ext/priv-app/Settings" \
             "$root/p/product/etc" "$root/p/mi_ext/etc" "$root/b/vendor" "$root/b/odm/etc"
    if [[ -n $ver ]]; then
        printf 'ro.product.test=1\nro.mi.os.version.incremental=%s\n' "$ver" > "$root/p/product/etc/build.prop"
    else
        printf 'ro.product.test=1\n' > "$root/p/product/etc/build.prop"
    fi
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

expected_guard=$'\u200c'

# A: default behavior (no YDOS env input): version prop + overlay applied, colors kept
make_case "$work/a"
# stale values in earlier partitions must be synced to the same write-once value
printf 'ro.system_ext.test=1\nro.miui.cust_incremental=stale\n' > "$work/a/p/system_ext/etc/build.prop"
printf 'ro.base.vendor=1\nro.miui.cust_incremental=stale-vendor\n' > "$work/a/b/vendor/build.prop"
ydos_branding > "$work/a.out" 2>&1
val=$(get_prop "$work/a/p/product/etc/build.prop" ro.miui.cust_incremental)
want="YDOS | 4${expected_guard}.0.27.0"
check "default on: version prop written" test "$val" = "$want"
check "default on: four-part regex cannot match the prefixed string" \
    bash -c "! printf '%s' '$val' | grep -qE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+'"
check "default on: product build.prop still has unrelated prop" \
    grep -q '^ro.product.test=1$' "$work/a/p/product/etc/build.prop"
check "default on: product build.prop still has original version prop" \
    grep -q '^ro.mi.os.version.incremental=OS4.0.27.0.XFRCNXM$' "$work/a/p/product/etc/build.prop"
check "default on: system_ext stale key synced" \
    test "$(get_prop "$work/a/p/system_ext/etc/build.prop" ro.miui.cust_incremental)" = "$want"
check "default on: system_ext unrelated prop kept" \
    grep -q '^ro.system_ext.test=1$' "$work/a/p/system_ext/etc/build.prop"
check "default on: vendor stale key synced" \
    test "$(get_prop "$work/a/b/vendor/build.prop" ro.miui.cust_incremental)" = "$want"
check "default on: vendor unrelated prop kept" \
    grep -q '^ro.base.vendor=1$' "$work/a/b/vendor/build.prop"
check "default on: overlay copied to product/overlay" \
    test -s "$work/a/p/product/overlay/YdosSettingsOverlay.apk"
check "default on: log says version line changed" grep -q "About phone version line -> 'YDOS | 4.0.27.0'" "$work/a.out"
check "default on: log says overlay installed" grep -q "About phone logo 'Xiaomi YDOS' (Settings.apk untouched)" "$work/a.out"
check "default on: not logged as partial" bash -c "! grep -q 'applied partially' '$work/a.out'"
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
check "overlay logo pathData is the YDOS outline" \
    python3 - "$repo/scripts/ydos_logo.xml" "$src/res/drawable/xiaomi_os_logo.xml" <<'PY'
import re, sys
want = re.search(r'pathData="([^"]+)"', open(sys.argv[1]).read()).group(1)
got = re.findall(r'pathData="([^"]+)"', open(sys.argv[2]).read())
assert got and got[0] == want, (len(want), got[:1])
PY

# B: HyperOS 3 stable version works, and a stale base version is never used as donor version
make_case "$work/b" "OS3.0.5.0.VMRCNXM"
printf 'ro.base.vendor=1\nro.mi.os.version.incremental=OS2.0.1.0.OLD\n' > "$work/b/b/vendor/build.prop"
ydos_branding > "$work/b.out" 2>&1
want3="YDOS | 3${expected_guard}.0.5.0"
check "HyperOS 3 version line uses donor version" \
    test "$(get_prop "$work/b/p/product/etc/build.prop" ro.miui.cust_incremental)" = "$want3"
check "HyperOS 3 log prints visible version without guard" \
    grep -q "About phone version line -> 'YDOS | 3.0.5.0'" "$work/b.out"
check "base-only version not used when donor has one" \
    bash -c "! grep -q '2.0.1.0' '$work/b/p/product/etc/build.prop'"

# C: weekly-style version still extracts four numeric parts
make_case "$work/c" "OS4.0.23.12.DEV"
ydos_branding > "$work/c.out" 2>&1
check "weekly version extracts numeric parts" \
    test "$(get_prop "$work/c/p/product/etc/build.prop" ro.miui.cust_incremental)" = "YDOS | 4${expected_guard}.0.23.12"

# D: missing version -> warn, leave version line untouched, no partial success messages
make_case "$work/d" ""
cp "$work/d/p/product/etc/build.prop" "$work/d.product.before"
ydos_branding > "$work/d.out" 2>&1
check "missing version: warns" grep -q 'no HyperOS 3/4 version found' "$work/d.out"
check "missing version: product build.prop untouched" \
    cmp -s "$work/d.product.before" "$work/d/p/product/etc/build.prop"
check "missing version: no success log for version line" \
    bash -c "! grep -q 'About phone version line ->' '$work/d.out'"
check "missing version: overlay still applied and partial logged" \
    bash -c "test -s '$work/d/p/product/overlay/YdosSettingsOverlay.apk' && grep -q 'applied partially (version=0 logo=1)' '$work/d.out'"

# E: product build.prop missing -> fall back to system/system/build.prop; no trailing newline safe
make_case "$work/e"
rm -f "$work/e/p/product/etc/build.prop"
printf 'ro.build.version.sdk=37\nro.mi.os.version.incremental=OS4.0.27.0.XFRCNXM' > "$work/e/p/system/system/build.prop"
ydos_branding > "$work/e.out" 2>&1
check "fallback target: system build.prop used" \
    test "$(get_prop "$work/e/p/system/system/build.prop" ro.miui.cust_incremental)" = "YDOS | 4${expected_guard}.0.27.0"
check "fallback target: no trailing newline keeps last prop" \
    grep -q '^ro.mi.os.version.incremental=OS4.0.27.0.XFRCNXM$' "$work/e/p/system/system/build.prop"
check "fallback target: success logged" grep -q "About phone version line -> 'YDOS | 4.0.27.0'" "$work/e.out"

# F: no Settings.apk -> warns, version still applied, no fake logo success
make_case "$work/f"
rm -rf "$work/f/p/system_ext/priv-app/Settings"
ydos_branding > "$work/f.out" 2>&1
check "missing Settings: warns" grep -q 'Settings.apk not found' "$work/f.out"
check "missing Settings: no overlay copied" test ! -e "$work/f/p/product/overlay/YdosSettingsOverlay.apk"
check "missing Settings: no logo success line" bash -c "! grep -q \"About phone logo 'Xiaomi YDOS'\" '$work/f.out'"
check "missing Settings: partial log" grep -q 'applied partially (version=1 logo=0)' "$work/f.out"

# G: Settings.apk without xiaomi_os_logo drawable -> warns, no overlay
make_case "$work/g"
mk_settings "$work/g/p/system_ext/priv-app/Settings/Settings.apk" none
ydos_branding > "$work/g.out" 2>&1
check "no logo resource: generator error logged" grep -q 'no res/drawable.*/xiaomi_os_logo.* resource' "$work/g.out"
check "no logo resource: warns about untouched logo" \
    grep -q 'xiaomi_os_logo drawable not found.*About phone logo NOT changed' "$work/g.out"
check "no logo resource: no overlay copied" test ! -e "$work/g/p/product/overlay/YdosSettingsOverlay.apk"
check "no logo resource: no logo success line" bash -c "! grep -q \"About phone logo 'Xiaomi YDOS'\" '$work/g.out'"

# H: overlay build failure -> loud warning, no overlay copied, partial log
make_case "$work/h"
apk_tool() { echo 'aapt2 simulated failure' > "$WORK/apktool.log"; return 1; }
ydos_branding > "$work/h.out" 2>&1
check "build failure: warns" grep -q 'overlay build failed.*About phone logo NOT changed' "$work/h.out"
check "build failure: no overlay copied" test ! -e "$work/h/p/product/overlay/YdosSettingsOverlay.apk"
check "build failure: partial log" grep -q 'applied partially (version=1 logo=0)' "$work/h.out"

# restore success stubs
apk_tool() {
    [[ $1 == b && -d $2 ]] || return 1
    printf 'fake overlay apk\n' > "$3"
    echo "built $2 -> $3" > "$WORK/apktool.log"
    return 0
}

# I: signature verify failure -> no overlay copied, loud warning
make_case "$work/i"
printf '#!/bin/sh\nexit 1\n' > "$work/i/bin/apksigner"
chmod +x "$work/i/bin/apksigner"
ydos_branding > "$work/i.out" 2>&1
check "verify failure: warns" grep -q 'overlay was not signed/verified.*About phone logo NOT changed' "$work/i.out"
check "verify failure: no overlay copied" test ! -e "$work/i/p/product/overlay/YdosSettingsOverlay.apk"
check "verify failure: partial log" grep -q 'applied partially (version=1 logo=0)' "$work/i.out"

# J: Settings in product/priv-app is found too, and no YDOS input/toggle exists in workflow
make_case "$work/j"
rm -rf "$work/j/p/system_ext/priv-app/Settings"
mkdir -p "$work/j/p/product/priv-app/Settings"
mk_settings "$work/j/p/product/priv-app/Settings/Settings.apk" full
ydos_branding > "$work/j.out" 2>&1
check "product Settings.apk: overlay installed" test -s "$work/j/p/product/overlay/YdosSettingsOverlay.apk"
check "port.sh calls ydos_branding unconditionally" grep -qE '^[[:space:]]+ydos_branding[[:space:]]*#' "$repo/scripts/port.sh"
python3 - "$repo/.github/workflows/port-hyperos.yml" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
block = text.split("  workflow_dispatch:", 1)[1].split("\npermissions:", 1)[0]
names = re.findall(r"^      ([A-Za-z0-9_-]+):\s*$", block, re.M)
assert len(names) <= 25, "workflow_dispatch inputs = %d (>25): %s" % (len(names), names)
assert not any("ydos" in n.lower() for n in names), names
assert "ydos" not in text.lower(), "YDOS must not have a workflow input/toggle"
print("ok: workflow_dispatch has %d inputs (<=25) and no YDOS toggle" % len(names))
PY
check "workflow input cap and no YDOS toggle" true

exit "$fail"
