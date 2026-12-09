#!/usr/bin/env bash
# Regression test for the arch64 auto-detection (workflow input arch64_runtime=auto):
#  - a64_donor_is_64only: abilist without armeabi-v7a and/or empty system/lib
#  - a64_runtime_enabled: auto|base32 -> overlay on, off -> off, unknown -> off
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { # test-description command...
    local d=$1; shift
    if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi
}

mk_donor() { # dir abilist with_lib(0|1)
    local d=$1 abi=$2 lib=$3
    mkdir -p "$d/system/system"
    printf 'ro.system.product.cpu.abilist=%s\n' "$abi" > "$d/system/system/build.prop"
    if [[ $lib == 1 ]]; then mkdir -p "$d/system/system/lib"; : > "$d/system/system/lib/libc.so"; fi
}

(
    set -u
    warn() { echo "warn: $*" >&2; }
    ok() { :; }
    log() { :; }
    # minimal get_prop stub matching port.sh semantics for this test
    get_prop() { sed -n "s/^$2=//p" "$1" 2>/dev/null | head -1; }
    BIN=/nonexistent
    source "$repo/scripts/port_arch64.sh"

    mk_donor "$work/d64" "arm64-v8a" 0
    P_FS=$work/d64
    if a64_donor_is_64only; then echo 0 > "$work/rc_d64"; else echo 1 > "$work/rc_d64"; fi
    mk_donor "$work/d64lib" "arm64-v8a" 1
    P_FS=$work/d64lib
    if a64_donor_is_64only; then echo 0 > "$work/rc_d64lib"; else echo 1 > "$work/rc_d64lib"; fi
    mk_donor "$work/d6432" "arm64-v8a,armeabi-v7a,armeabi" 1
    P_FS=$work/d6432
    if a64_donor_is_64only; then echo 0 > "$work/rc_d6432"; else echo 1 > "$work/rc_d6432"; fi

    for v in auto base32 AUTO off OFF bogus; do
        ARCH64_RUNTIME=$v
        if a64_runtime_enabled; then echo 0 > "$work/rc_rt_$v"; else echo 1 > "$work/rc_rt_$v"; fi
    done
) || true

check "64-only donor (abilist arm64 only, no lib) detected" test "$(cat "$work/rc_d64")" == 0
check "64-only donor (abilist arm64 only, lib present) detected" test "$(cat "$work/rc_d64lib")" == 0
check "64-32 donor (armeabi-v7a + lib) not flagged" test "$(cat "$work/rc_d6432")" == 1
check "ARCH64_RUNTIME=auto enables overlay" test "$(cat "$work/rc_rt_auto")" == 0
check "ARCH64_RUNTIME=base32 enables overlay" test "$(cat "$work/rc_rt_base32")" == 0
check "ARCH64_RUNTIME=AUTO enables overlay" test "$(cat "$work/rc_rt_AUTO")" == 0
check "ARCH64_RUNTIME=off disables overlay" test "$(cat "$work/rc_rt_off")" == 1
check "ARCH64_RUNTIME=OFF disables overlay" test "$(cat "$work/rc_rt_OFF")" == 1
check "ARCH64_RUNTIME=bogus disables overlay" test "$(cat "$work/rc_rt_bogus")" == 1

exit "$fail"
