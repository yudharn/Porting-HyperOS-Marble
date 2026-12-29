#!/usr/bin/env bash
# Regression test for the VNDK APEX fallback: when the base ROM does not ship
# the com.android.vndk.vNN APEX the vendor links against, vndk_compat uses a
# prebuilt from VNDK_FALLBACK_DIR instead of giving up.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

eval "$(sed -n '/^get_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^vndk_find_fallback()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^vndk_compat()/,/^}/p' "$repo/scripts/port.sh")"
log()  { :; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
vndk_declare() { printf 'DECLARE %s\n' "$1"; }
# shellcheck disable=SC2034  # used by the eval'd vndk_compat
PYBIN=/nonexistent
WORK="$work/w"; mkdir -p "$WORK"
B_IMG="$work/bimg"; mkdir -p "$B_IMG"
B_FS="$work/base"; P_FS="$work/port"
mkdir -p "$B_FS/vendor" "$P_FS/system_ext/apex" "$P_FS/system/system/apex" "$work/fallback"
printf 'ro.vndk.version=32\n' > "$B_FS/vendor/build.prop"
# shellcheck disable=SC2034  # used by the eval'd vndk_compat
VNDK_FALLBACK_DIR="$work/fallback"
truncate -s 1M "$work/fallback/com.android.vndk.v32.test.apex"
truncate -s 1M "$work/fallback/com.android.vndk.v33.test.apex"

vndk_compat > "$work/out" 2>&1
check "fallback APEX copied into system_ext/apex" \
    test -f "$P_FS/system_ext/apex/com.android.vndk.v32.test.apex"
check "wrong VNDK version not copied" \
    test ! -e "$P_FS/system_ext/apex/com.android.vndk.v33.test.apex"
check "vndk version declared" grep -q 'DECLARE 32' "$work/out"
check "fallback source logged" grep -q 'prebuilt' "$work/out"
check "vndk_find_fallback helper selects the version" \
    test "$(vndk_find_fallback 32)" = "$work/fallback/com.android.vndk.v32.test.apex"

# no matching fallback -> the existing warning, nothing copied
rm -rf "$P_FS/system_ext/apex"; mkdir -p "$P_FS/system_ext/apex"
rm -f "$work/fallback/com.android.vndk.v32.test.apex"
vndk_compat > "$work/out2" 2>&1
check "missing everywhere warns" grep -q 'not in the base ROM or' "$work/out2"
check "missing everywhere copies nothing" \
    test -z "$(ls -A "$P_FS/system_ext/apex")"

check "port.sh sets the VNDK fallback dir default" \
    grep -q 'VNDK_FALLBACK_DIR=${VNDK_FALLBACK_DIR:-$SCRIPT_DIR/../prebuilts/vndk}' "$repo/scripts/port.sh"
check "validate workflow runs this test" \
    grep -q 'tests/test_vndk_fallback.sh' "$repo/.github/workflows/validate.yml"

exit "$fail"
