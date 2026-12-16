#!/usr/bin/env bash
# Regression test for sync_security_patch(): the vendor security patch date is
# set to the donor's ro.build.version.security_patch, so About phone does not
# show a base vendor date next to the donor framework date.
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

mkcase() { # root
    local r=$1
    rm -rf "$r"
    mkdir -p "$r/p/product/etc" "$r/p/system/system" "$r/p/vendor" "$r/b/vendor" "$r/b/odm/etc"
    printf 'ro.build.version.security_patch=2026-11-01\nro.product.test=1\n' > "$r/p/product/etc/build.prop"
    printf 'ro.vendor.build.security_patch=2026-02-01\nro.vendor.test=1\n' > "$r/p/vendor/build.prop"
    printf 'ro.vendor.build.security_patch=2026-02-01\n' > "$r/b/vendor/build.prop"
    printf 'ro.vendor.build.security_patch=2026-02-01\n' > "$r/b/odm/etc/build.prop"
    # shellcheck disable=SC2034  # consumed by the sourced functions
    P_FS="$r/p"
    # shellcheck disable=SC2034
    B_FS="$r/b"
}

# A: donor date wins in every vendor/odm build.prop
mkcase "$work/a"
sync_security_patch > "$work/a.out" 2>&1
check "vendor build.prop synced to the donor date" \
    test "$(get_prop "$work/a/p/vendor/build.prop" ro.vendor.build.security_patch)" = "2026-11-01"
check "base vendor build.prop synced too" \
    test "$(get_prop "$work/a/b/vendor/build.prop" ro.vendor.build.security_patch)" = "2026-11-01"
check "odm build.prop synced" \
    test "$(get_prop "$work/a/b/odm/etc/build.prop" ro.vendor.build.security_patch)" = "2026-11-01"
check "unrelated vendor prop kept" grep -q '^ro.vendor.test=1$' "$work/a/p/vendor/build.prop"
check "product file not given a vendor key" \
    bash -c "! grep -q 'ro.vendor.build.security_patch' '$work/a/p/product/etc/build.prop'"
check "donor date untouched" \
    test "$(get_prop "$work/a/p/product/etc/build.prop" ro.build.version.security_patch)" = "2026-11-01"
check "success logged" grep -q 'security patch: vendor date -> 2026-11-01' "$work/a.out"

# B: donor date missing -> warn, vendor left alone
mkcase "$work/b"
sed -i '/security_patch/d' "$work/b/p/product/etc/build.prop"
sync_security_patch > "$work/b.out" 2>&1
check "missing donor date warns" grep -q 'ro.build.version.security_patch not found' "$work/b.out"
check "missing donor date leaves vendor" \
    test "$(get_prop "$work/b/p/vendor/build.prop" ro.vendor.build.security_patch)" = "2026-02-01"

# C: port.sh calls it right after patch_props
check "port.sh calls sync_security_patch" \
    grep -qE '^[[:space:]]+sync_security_patch[[:space:]]*#' "$repo/scripts/port.sh"

exit "$fail"
