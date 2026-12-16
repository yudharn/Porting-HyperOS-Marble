#!/usr/bin/env bash
# Regression test for material_props (port_extras.sh).
#
# Issue #5: HyperOS 4 Settings (MiuiDisplaySettings) only shows "Advanced textures"
# when persist.sys.background_blur_supported=true and "Visual style" when
# persist.sys.bionic_material_supported=true, and miuix HyperMaterialUtils reads the
# other three props. The donor does not ship them, so the toggles are missing.
# MATERIAL_PROPS=auto must set them for Android 16+ donors, keep older donors
# untouched, and skip when the base vendor cannot blur (unless forced with true).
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

# the base vendor blur value is read through base_hw_prop (prop_effective.py) in the
# real script; the test only needs to control the answer
BLUR=1
base_hw_prop() { printf '%s\n' "$BLUR"; }

props=(persist.sys.background_blur_supported persist.sys.background_blur_status_default \
       persist.sys.background_blur_version persist.sys.advanced_visual_release \
       persist.sys.bionic_material_supported)
values=(true true 2 4 true)

make_tree() { # root sdk
    local root=$1 sdk=$2
    mkdir -p "$root/system/system" "$root/system_ext/etc" "$root/product/etc" "$root/mi_ext/etc" \
             "$root/base/vendor/etc" "$root/base/odm/etc"
    printf 'ro.build.version.sdk=%s\n' "$sdk" > "$root/system/system/build.prop"
    printf 'ro.product.test=1\n' > "$root/product/etc/build.prop"
    printf 'ro.system_ext.test=1\n' > "$root/system_ext/etc/build.prop"
    printf 'ro.mi_ext.test=1\n' > "$root/mi_ext/etc/build.prop"
}

# A: A16+ donor, blur-capable base -> all five props in product build.prop
make_tree "$work/a" 37
B_FS="$work/a/base" P_FS="$work/a" MATERIAL_PROPS=auto material_props >"$work/a.out" 2>&1
i=0
for k in "${props[@]}"; do
    check "auto sets $k" test "$(get_prop "$work/a/product/etc/build.prop" "$k")" = "${values[$i]}"
    i=$((i + 1))
done
check "auto leaves other product props" grep -q '^ro.product.test=1$' "$work/a/product/etc/build.prop"
check "auto logs the result" grep -q 'Advanced textures + Visual style enabled' "$work/a.out"

# B: Android 15 donor -> the HyperOS 4 toggles do not exist, nothing written
make_tree "$work/b" 35
P_FS="$work/b" MATERIAL_PROPS=auto material_props >"$work/b.out" 2>&1
check "A15 donor: no blur prop added" bash -c "! grep -q background_blur '$work/b/product/etc/build.prop'"
check "A15 donor: says why it skipped" grep -q 'donor API 35' "$work/b.out"

# C: A17 donor on a base without background blur -> skipped with a warning
make_tree "$work/c" 37
BLUR=0 P_FS="$work/c" MATERIAL_PROPS=auto material_props >"$work/c.out" 2>&1
check "no blur: prop not added" bash -c "! grep -q background_blur '$work/c/product/etc/build.prop'"
check "no blur: warns" grep -q 'supports_background_blur=0' "$work/c.out"

# D: MATERIAL_PROPS=true forces the props even without base blur and on an older donor
make_tree "$work/d" 35
BLUR=0 P_FS="$work/d" MATERIAL_PROPS=true material_props >"$work/d.out" 2>&1
check "forced: mode sets the props" test "$(get_prop "$work/d/product/etc/build.prop" persist.sys.bionic_material_supported)" = true

# E: a stale value in an earlier partition is normalised, so the write-once prop wins
make_tree "$work/e" 37
printf 'persist.sys.background_blur_supported=false\nro.system_ext.test=1\n' > "$work/e/system_ext/etc/build.prop"
BLUR=1 P_FS="$work/e" MATERIAL_PROPS=auto material_props >"$work/e.out" 2>&1
check "stale system_ext value corrected" \
    test "$(get_prop "$work/e/system_ext/etc/build.prop" persist.sys.background_blur_supported)" = true
check "system_ext other props kept" grep -q '^ro.system_ext.test=1$' "$work/e/system_ext/etc/build.prop"
check "product copy written too" \
    test "$(get_prop "$work/e/product/etc/build.prop" persist.sys.background_blur_supported)" = true

# F: disabled
make_tree "$work/f" 37
P_FS="$work/f" MATERIAL_PROPS=false material_props >"$work/f.out" 2>&1
check "disabled: nothing written" bash -c "! grep -q background_blur '$work/f/product/etc/build.prop'"
check "disabled: logged" grep -q 'disabled' "$work/f.out"

# G: already correct -> no duplicate line
make_tree "$work/g" 37
printf 'persist.sys.background_blur_supported=true\n' > "$work/g/product/etc/build.prop"
BLUR=1 P_FS="$work/g" MATERIAL_PROPS=auto material_props >"$work/g.out" 2>&1
check "no duplicate key" test "$(grep -c '^persist.sys.background_blur_supported=' "$work/g/product/etc/build.prop")" -eq 1

exit "$fail"
