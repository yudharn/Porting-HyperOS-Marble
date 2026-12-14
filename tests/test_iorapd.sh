#!/usr/bin/env bash
# Regression test for iorapd_fix (port.sh).
#
# Issue #2 (A17 donor): product/etc/build.prop defaults to
# persist.sys.stability.PrereadEnable=true. iorapd then needs /dev/iorap_dev,
# which the marble 5.10 kernel does not provide, so init restarts it every few
# seconds. IORAPD=auto must force false for A17 donors, keep older donors
# untouched, and IORAPD=off/keep must override that decision.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

eval "$(sed -n '/^get_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^set_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^iorapd_fix()/,/^}/p' "$repo/scripts/port.sh")"
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die()  { printf 'DIE %s\n' "$*" >&2; exit 1; }
key=persist.sys.stability.PrereadEnable

make_tree() { # root sdk value-or-unset
    local root=$1 sdk=$2 val=$3
    mkdir -p "$root/system/system" "$root/product/etc"
    printf 'ro.build.version.sdk=%s\nro.build.version.release=17\n' "$sdk" > "$root/system/system/build.prop"
    if [[ $val == unset ]]; then
        printf 'ro.product.product.device=miproduct\n' > "$root/product/etc/build.prop"
    else
        printf '%s=%s\nro.product.product.device=miproduct\n' "$key" "$val" > "$root/product/etc/build.prop"
    fi
}

# A: A17 + true -> false
make_tree "$work/a" 37 true
P_FS="$work/a" IORAPD=auto iorapd_fix >"$work/a.out" 2>&1
check "A17 auto changes true to false" test "$(get_prop "$work/a/product/etc/build.prop" "$key")" = false
check "A17 auto leaves other props" grep -q '^ro.product.product.device=miproduct$' "$work/a/product/etc/build.prop"
check "A17 auto logs the change" grep -q 'true -> false' "$work/a.out"

# B: A16 + true -> donor value kept
make_tree "$work/b" 36 true
P_FS="$work/b" IORAPD=auto iorapd_fix >"$work/b.out" 2>&1
check "A16 auto keeps donor true" test "$(get_prop "$work/b/product/etc/build.prop" "$key")" = true
check "A16 auto logs that it is kept" grep -q 'not A17' "$work/b.out"

# C: A17 + keep -> donor value kept
make_tree "$work/c" 37 true
P_FS="$work/c" IORAPD=keep iorapd_fix >"$work/c.out" 2>&1
check "A17 keep keeps donor true" test "$(get_prop "$work/c/product/etc/build.prop" "$key")" = true

# D: A16 + off -> forced false
make_tree "$work/d" 35 true
P_FS="$work/d" IORAPD=off iorapd_fix >"$work/d.out" 2>&1
check "A16 off forces false" test "$(get_prop "$work/d/product/etc/build.prop" "$key")" = false

# E: A17 already false -> no duplicate, stays false
make_tree "$work/e" 37 false
P_FS="$work/e" IORAPD=auto iorapd_fix >"$work/e.out" 2>&1
check "already false stays false" test "$(get_prop "$work/e/product/etc/build.prop" "$key")" = false
check "already false is not duplicated" test "$(grep -c "^$key=" "$work/e/product/etc/build.prop")" = 1

# F: A17 missing prop -> added false
make_tree "$work/f" 37 unset
P_FS="$work/f" IORAPD=auto iorapd_fix >"$work/f.out" 2>&1
check "A17 missing key adds false" test "$(get_prop "$work/f/product/etc/build.prop" "$key")" = false

# G: key in a later partition (mi_ext) is also forced false
make_tree "$work/g" 37 false
mkdir -p "$work/g/mi_ext/etc"
printf '%s=true\n' "$key" > "$work/g/mi_ext/etc/build.prop"
P_FS="$work/g" IORAPD=auto iorapd_fix >"$work/g.out" 2>&1
check "mi_ext true is also forced false" test "$(get_prop "$work/g/mi_ext/etc/build.prop" "$key")" = false

# H: invalid mode fails loudly
make_tree "$work/h" 37 true
if ( P_FS="$work/h" IORAPD=bogus iorapd_fix ) >"$work/h.out" 2>&1; then
    rc=0
else
    rc=$?
fi
check "invalid IORAPD fails" test "$rc" != 0
check "invalid IORAPD leaves the prop unchanged" test "$(get_prop "$work/h/product/etc/build.prop" "$key")" = true

exit "$fail"
