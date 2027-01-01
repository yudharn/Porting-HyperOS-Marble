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

eval "$(sed -n '/^get_prop()/,/^}/p;/^set_prop()/,/^}/p;/^patch_props()/,/^}/p;/^debug_adb_fix()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^set_port_prop()/,/^}/p' "$repo/scripts/port_extras.sh")"
log() { :; }
ok() { :; }
base_hw_prop() { :; }
is_true() { [[ ${1,,} == true || $1 == 1 || ${1,,} == yes ]]; }
# shellcheck disable=SC2034  # used by the eval'd patch_props and debug_adb_fix
DEBUG_ADB=false
B_FS="$work/base"; P_FS="$work/port"
mkdir -p "$B_FS/product/etc" "$B_FS/vendor" "$B_FS/odm/etc" "$P_FS/product/etc" \
         "$P_FS/system/system/etc/init/hw" "$P_FS/system_ext/etc" "$P_FS/mi_ext/etc"
printf '# stock usb rc\n' > "$P_FS/system/system/etc/init/hw/init.usb.rc"
printf 'ro.product.vendor.model=23049PCD8G\nro.adb.secure=1\npersist.sys.usb.config=none\n' > "$B_FS/vendor/build.prop"
printf 'ro.adb.secure=1\npersist.sys.usb.config=none\n' > "$B_FS/odm/etc/build.prop"
printf 'ro.adb.secure=1\npersist.sys.usb.config=none\n' > "$P_FS/system/system/build.prop"
printf 'persist.sys.usb.config=none\npersist.service.adb.enable=0\n' > "$P_FS/mi_ext/etc/build.prop"
printf 'ro.product.test=1\npersist.sys.adoptable=force_on\n' > "$P_FS/product/etc/build.prop"
patch_props "" marble
check "release build keeps vendor adb secure unchanged" \
    grep -qx 'ro.adb.secure=1' "$B_FS/vendor/build.prop"
check "release build does not add debug_adb init action" \
    bash -c "! grep -q 'HyperYDOS debug_adb' '$P_FS/system/system/etc/init/hw/init.usb.rc'"
check "adoptable storage forced off" \
    grep -qx 'persist.sys.adoptable=force_off' "$P_FS/product/etc/build.prop"
check "adoptable prop not duplicated" \
    test "$(grep -c '^persist.sys.adoptable=' "$P_FS/product/etc/build.prop")" -eq 1
check "unrelated prop kept" grep -qx 'ro.product.test=1' "$P_FS/product/etc/build.prop"

effective_prop() {
    python3 "$repo/scripts/prop_effective.py" --get "$1" \
        system="$P_FS/system/system/build.prop" system_ext="$P_FS/system_ext/etc/build.prop" \
        vendor="$B_FS/vendor/build.prop" odm="$B_FS/odm/etc/build.prop" \
        product="$P_FS/product/etc/build.prop" mi_ext="$P_FS/mi_ext/etc/build.prop"
}
# debug_adb must keep the four boot props in sync across every partition: a later
# build.prop (vendor/odm/product/mi_ext) otherwise overrides the system copy at boot.
# shellcheck disable=SC2034  # read by the eval'd debug_adb_fix
DEBUG_ADB=true
debug_adb_fix
check "debug_adb: effective ro.adb.secure=0" \
    test "$(effective_prop ro.adb.secure)" = 0
check "debug_adb: effective persist.sys.usb.config=mtp,adb" \
    test "$(effective_prop persist.sys.usb.config)" = mtp,adb
check "debug_adb: effective persist.service.adb.enable=1" \
    test "$(effective_prop persist.service.adb.enable)" = 1
check "debug_adb: effective persist.service.debuggable=1" \
    test "$(effective_prop persist.service.debuggable)" = 1
check "debug_adb: vendor ro.adb.secure overwritten" \
    grep -qx 'ro.adb.secure=0' "$B_FS/vendor/build.prop"
check "debug_adb: odm persist.sys.usb.config overwritten" \
    grep -qx 'persist.sys.usb.config=mtp,adb' "$B_FS/odm/etc/build.prop"
check "debug_adb: mi_ext persist.service.adb.enable overwritten" \
    grep -qx 'persist.service.adb.enable=1' "$P_FS/mi_ext/etc/build.prop"
check "debug_adb: no stale ro.adb.secure=1" \
    bash -c "! grep -rqx --include='*build.prop' 'ro\.adb\.secure=1' '$work/base' '$work/port'"
rc="$P_FS/system/system/etc/init/hw/init.usb.rc"
check "debug_adb: stock init.usb.rc content kept" grep -qx '# stock usb rc' "$rc"
check "debug_adb: init.usb.rc resets persist props after /data load" \
    grep -qx 'on load_persist_props_action && property:ro.adb.secure=0' "$rc"
check "debug_adb: init.usb.rc sets usb config" \
    grep -qx '    setprop persist.sys.usb.config mtp,adb' "$rc"
check "debug_adb: init.usb.rc sets service adb" \
    grep -qx '    setprop persist.service.adb.enable 1' "$rc"
check "debug_adb: init.usb.rc sets service debuggable" \
    grep -qx '    setprop persist.service.debuggable 1' "$rc"
debug_adb_fix
check "debug_adb: init action appended only once" \
    test "$(grep -c '^# HyperYDOS debug_adb' "$rc")" -eq 1
check "port.sh calls debug_adb_fix after props_effective" \
    bash -c "awk '/^    props_effective/{p=1;next} p&&/^    debug_adb_fix/{ok=1} END{exit !ok}' '$repo/scripts/port.sh'"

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
