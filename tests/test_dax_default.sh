#!/usr/bin/env bash
# Regression test for the bundled dax-default.xml: the port must use
# prebuilts/dax-default.xml instead of the base ROM (or donor) copy.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

script="$repo/scripts/port_extras.sh"
prebuilt="$repo/prebuilts/dax-default.xml"

check "prebuilts/dax-default.xml exists" test -s "$prebuilt"
check "prebuilts/dax-default.xml is valid XML" \
    python3 -c 'import sys, xml.etree.ElementTree as ET; ET.parse(sys.argv[1])' "$prebuilt"
check "prebuilts/dax-default.xml is not git-ignored" \
    bash -c '! git -C "$1" check-ignore prebuilts/dax-default.xml' _ "$repo"
check "port_extras.sh bundles prebuilts/dax-default.xml" \
    grep -q 'prebuilts/dax-default.xml' "$script"
check "port.sh calls dax_default_install" \
    grep -q '^    dax_default_install$' "$repo/scripts/port.sh"

export SCRIPT_DIR="$repo/scripts"
log() { :; }
ok() { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die() { printf 'DIE %s\n' "$*" >&2; return 1; }
# shellcheck source=../scripts/port_extras.sh
source "$script"

# Existing base (vendor/odm) and donor (product) copies are replaced.
B_FS="$work/b1"; P_FS="$work/p1"
mkdir -p "$B_FS/vendor/etc" "$B_FS/odm" "$P_FS/product/etc"
printf 'base vendor dax' > "$B_FS/vendor/etc/dax-default.xml"
printf 'base odm dax' > "$B_FS/odm/dax-default.xml"
printf 'donor product dax' > "$P_FS/product/etc/dax-default.xml"
dax_default_install > "$work/out1" 2>&1
check "base vendor dax-default replaced" \
    cmp -s "$prebuilt" "$B_FS/vendor/etc/dax-default.xml"
check "base odm dax-default replaced" \
    cmp -s "$prebuilt" "$B_FS/odm/dax-default.xml"
check "donor product dax-default replaced" \
    cmp -s "$prebuilt" "$P_FS/product/etc/dax-default.xml"
check "base vendor path logged" grep -q 'vendor/etc/dax-default.xml' "$work/out1"
check "donor product path logged" grep -q 'product/etc/dax-default.xml' "$work/out1"

# No existing file: create vendor/etc/dax-default.xml in the base vendor tree.
B_FS="$work/b2"; P_FS="$work/p2"
mkdir -p "$B_FS/vendor" "$P_FS/product/etc"
dax_default_install > "$work/out2" 2>&1
check "missing dax-default created under vendor/etc" \
    cmp -s "$prebuilt" "$B_FS/vendor/etc/dax-default.xml"
check "created path logged" grep -q 'vendor/etc/dax-default.xml' "$work/out2"

# Missing base vendor: warn and leave the tree alone.
B_FS="$work/b3"; P_FS="$work/p3"
mkdir -p "$P_FS/product/etc"
dax_default_install > "$work/out3" 2>&1
check "missing base vendor warns" grep -q 'base vendor not extracted' "$work/out3"
check "missing base vendor creates nothing" test ! -e "$B_FS/vendor/etc/dax-default.xml"

exit "$fail"
