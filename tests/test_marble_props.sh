#!/usr/bin/env bash
# Regression test for the marble prop/feature additions: adoptable storage is
# forced off and the safe
# display/game/eyecare device features are present (identity/branding and
# network-hiding features are deliberately not copied).
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

eval "$(sed -n '/^get_prop()/,/^}/p;/^set_prop()/,/^}/p;/^patch_props()/,/^}/p' "$repo/scripts/port.sh")"
log() { :; }
base_hw_prop() { :; }
is_true() { [[ ${1,,} == true || $1 == 1 || ${1,,} == yes ]]; }
# shellcheck disable=SC2034  # used by the eval'd patch_props
DEBUG_ADB=false
B_FS="$work/base"; P_FS="$work/port"
mkdir -p "$B_FS/product/etc" "$B_FS/vendor" "$P_FS/product/etc" \
         "$P_FS/system/system" "$P_FS/system_ext/etc" "$P_FS/mi_ext/etc"
printf 'ro.product.vendor.model=23049PCD8G\n' > "$B_FS/vendor/build.prop"
printf 'ro.product.test=1\npersist.sys.adoptable=force_on\n' > "$P_FS/product/etc/build.prop"
patch_props "" marble
check "adoptable storage forced off" \
    grep -qx 'persist.sys.adoptable=force_off' "$P_FS/product/etc/build.prop"
check "adoptable prop not duplicated" \
    test "$(grep -c '^persist.sys.adoptable=' "$P_FS/product/etc/build.prop")" -eq 1
check "unrelated prop kept" grep -qx 'ro.product.test=1' "$P_FS/product/etc/build.prop"

feat="$repo/devices/marble/product/etc/device_features/marble.xml"
for name in support_gallery_hdr support_hdr_enhance support_video_dfps \
            support_game_dim support_smart_eyecare support_qingshan_eyecare \
            is_rhythmic_mode_v2_supported screen_compat_supported \
            support_blue_spectrum_hardware_read is_ltpo_screen \
            config_celluar_shared_support; do
    check "device feature $name" grep -q "name=\"$name\"" "$feat"
done
for name in is_redmi config_is_hide_fiveg_and_network support_virtual_call; do
    check "device feature NOT copied: $name" bash -c "! grep -q 'name=\"$name\"' '$feat'"
done
check "validate workflow runs test_marble_props.sh" \
    grep -q 'bash tests/test_marble_props.sh' "$repo/.github/workflows/validate.yml"

exit "$fail"
