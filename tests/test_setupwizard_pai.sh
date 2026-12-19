#!/usr/bin/env bash
# Regression test for disable_setupwizard_pai (port_extras.sh).
#
# Google SetupWizard's PaiWrapper step launches Play Store's
# VpaSelectionOptionalStepActivity ("More apps", apps downloaded over Wi-Fi) during the
# first setup unless show_pai_screen_in_main_flow is false. With no phenotype override
# (clean /data) the flag falls back to the SystemProperties key
# setupwizard.feature.show_pai_screen_in_main_flow. disable_setupwizard_pai must write
# it as 0 into product/etc/build.prop and fix any stale copy in an earlier build.prop.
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

key=setupwizard.feature.show_pai_screen_in_main_flow

make_tree() { # root
    local root=$1
    mkdir -p "$root/system/system" "$root/system_ext/etc" "$root/product/etc" "$root/mi_ext/etc"
    printf 'ro.product.test=1\n' > "$root/product/etc/build.prop"
}

# A: default -> property added to product build.prop, other props kept
make_tree "$work/a"
P_FS="$work/a" SETUPWIZARD_PAI_FIX=true disable_setupwizard_pai >"$work/a.out" 2>&1
check "default sets the property to 0" test "$(get_prop "$work/a/product/etc/build.prop" "$key")" = 0
check "default leaves other product props" grep -q '^ro.product.test=1$' "$work/a/product/etc/build.prop"
check "default logs the result" grep -q 'setupwizard PAI: hidden' "$work/a.out"

# B: stale value in an earlier partition is normalised and product gets the value too
make_tree "$work/b"
printf '%s=1\nro.mi_ext.test=1\n' "$key" > "$work/b/mi_ext/etc/build.prop"
P_FS="$work/b" SETUPWIZARD_PAI_FIX=true disable_setupwizard_pai >"$work/b.out" 2>&1
check "mi_ext value corrected to 0" test "$(get_prop "$work/b/mi_ext/etc/build.prop" "$key")" = 0
check "mi_ext other props kept" grep -q '^ro.mi_ext.test=1$' "$work/b/mi_ext/etc/build.prop"
check "product copy written too" test "$(get_prop "$work/b/product/etc/build.prop" "$key")" = 0

# C: already correct -> no duplicate line
make_tree "$work/c"
printf '%s=0\n' "$key" > "$work/c/product/etc/build.prop"
P_FS="$work/c" SETUPWIZARD_PAI_FIX=true disable_setupwizard_pai >"$work/c.out" 2>&1
check "no duplicate key" test "$(grep -c "^${key}=" "$work/c/product/etc/build.prop")" -eq 1

# D: disabled -> nothing written
make_tree "$work/d"
P_FS="$work/d" SETUPWIZARD_PAI_FIX=false disable_setupwizard_pai >"$work/d.out" 2>&1
check "disabled: nothing written" bash -c "! grep -q 'show_pai_screen_in_main_flow' '$work/d/product/etc/build.prop'"
check "disabled: logged" grep -q 'setupwizard PAI: disabled' "$work/d.out"

# E: missing product build.prop -> warning, no failure
mkdir -p "$work/e"
P_FS="$work/e" SETUPWIZARD_PAI_FIX=true disable_setupwizard_pai >"$work/e.out" 2>&1
check "missing product build.prop warns" grep -q 'does not exist' "$work/e.out"

exit "$fail"
