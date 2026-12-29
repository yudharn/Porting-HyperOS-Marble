#!/usr/bin/env bash
# Regression test for the bootanimation.zip handling: files_from_base copies
# the repo copy (prebuilts/bootanimation/bootanimation.zip), honors BOOT_ANIM,
# and falls back to the base ROM copy.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

eval "$(sed -n '/^get_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^set_prop()/,/^}/p' "$repo/scripts/port.sh")"
SCRIPT_DIR="$repo/scripts"
P_FS="$work/p"; B_FS="$work/b"; WORK="$work/w"
log() { :; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { :; }
die()  { printf 'DIE %s\n' "$*" >&2; return 1; }
source "$repo/scripts/port_extras.sh"

# repo copy exists, is a valid zip, and is not git-ignored
check "prebuilts/bootanimation/bootanimation.zip exists" test -s "$repo/prebuilts/bootanimation/bootanimation.zip"
check "bootanimation.zip is a valid zip" python3 -c 'import sys,zipfile; zipfile.ZipFile(sys.argv[1]).testzip()' "$repo/prebuilts/bootanimation/bootanimation.zip"
check "bootanimation.zip is not git-ignored" bash -c '! git -C "$1" check-ignore prebuilts/bootanimation/bootanimation.zip' _ "$repo"
check "port_extras.sh defaults to the prebuilts copy" \
    bash -c "grep -q 'prebuilts/bootanimation/bootanimation.zip' '$repo/scripts/port_extras.sh'"

mkdir -p "$P_FS/product/etc" "$B_FS/product/etc"
printf 'ro.product.build.version.release=5.10\n' > "$B_FS/product/etc/build.prop"

# default: the repo copy (prebuilts/bootanimation/bootanimation.zip) is used
files_from_base > "$work/out1" 2>&1 || true
check "bootanimation.zip copied to product/media" test -f "$P_FS/product/media/bootanimation.zip"
check "copy is byte-identical to the repo file" \
    cmp -s "$repo/prebuilts/bootanimation/bootanimation.zip" "$P_FS/product/media/bootanimation.zip"
check "repo copy logged" grep -q "bootanimation.zip from $repo/prebuilts/bootanimation/bootanimation.zip" "$work/out1"

# BOOT_ANIM override: the given file is used
mkdir -p "$work/custom"
cp "$repo/prebuilts/bootanimation/bootanimation.zip" "$work/custom/bootanimation.zip"
rm -rf "$P_FS/product/media"
BOOT_ANIM="$work/custom/bootanimation.zip" files_from_base > "$work/out2" 2>&1 || true
check "BOOT_ANIM override copied" \
    cmp -s "$work/custom/bootanimation.zip" "$P_FS/product/media/bootanimation.zip"
check "override logged" grep -q "bootanimation.zip from $work/custom/bootanimation.zip" "$work/out2"

# missing override -> base fallback
mkdir -p "$B_FS/product/media"
printf 'base-bootanimation' > "$B_FS/product/media/bootanimation.zip"
rm -rf "$P_FS/product/media"
BOOT_ANIM="$work/missing.zip" files_from_base > "$work/out3" 2>&1 || true
check "base fallback copy" test -f "$P_FS/product/media/bootanimation.zip"
check "base fallback content" test "$(cat "$P_FS/product/media/bootanimation.zip")" = "base-bootanimation"
check "base fallback logged" grep -q "bootanimation.zip from the base" "$work/out3"

exit "$fail"
