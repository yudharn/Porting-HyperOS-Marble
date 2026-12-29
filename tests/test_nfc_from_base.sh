#!/usr/bin/env bash
# Regression test: the base NFC app (NQNfcNci, com.android.nfc) replaces the
# donor NFC stack before debloat removes XMNfcNci/Nfc_st.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }
absent() { ! grep -qxF "$1" "$repo/debloat_packages.txt"; }

log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die()  { printf 'DIE %s\n' "$*"; exit 1; }

eval "$(sed -n '/^nfc_from_base()/,/^}/p' "$repo/scripts/port.sh")"
base_privapp_perms() { :; }
DEBLOAT_KEEP=""
# shellcheck disable=SC2034
DEBLOAT_PACKAGES_FILE="$repo/debloat_packages.txt"

# donor NFC folders are on the removal list
for nfc in XMNfcNci Nfc_st; do
    check "$nfc is debloated" bash -c "grep -v '^#' '$repo/debloat_packages.txt' | grep -qE '^${nfc}([[:space:]]|$)'"
done
check "NQNfcNci is not debloated" absent NQNfcNci

# 1) base nested pangu path replaces the donor copy
mkdir -p "$work/b1/product/pangu/system/app/NQNfcNci" \
         "$work/p1/product/pangu/system/app/NQNfcNci" \
         "$work/p1/product/pangu/system/app/XMNfcNci"
printf 'base-nfc' > "$work/b1/product/pangu/system/app/NQNfcNci/NQNfcNci.apk"
printf 'donor-nfc' > "$work/p1/product/pangu/system/app/NQNfcNci/NQNfcNci.apk"
B_FS="$work/b1" P_FS="$work/p1" nfc_from_base > "$work/p1.out" 2>&1
check "base NFC apk copied" test "$(cat "$work/p1/product/pangu/system/app/NQNfcNci/NQNfcNci.apk")" = base-nfc
check "base NFC path logged" grep -q 'NFC: NQNfcNci from base product/pangu/system/app/NQNfcNci' "$work/p1.out"

# 2) fallback recursive lookup under base product
mkdir -p "$work/b2/product/other/system/app/NQNfcNci" \
         "$work/p2/product/other/system/app/NQNfcNci"
printf 'base-nested' > "$work/b2/product/other/system/app/NQNfcNci/NQNfcNci.apk"
printf 'donor-old' > "$work/p2/product/other/system/app/NQNfcNci/NQNfcNci.apk"
B_FS="$work/b2" P_FS="$work/p2" nfc_from_base > "$work/p2.out" 2>&1
check "fallback NFC copied" test "$(cat "$work/p2/product/other/system/app/NQNfcNci/NQNfcNci.apk")" = base-nested

# 3) missing base NFC app warns honestly and keeps an existing donor NQNfcNci
mkdir -p "$work/p3/product/pangu/system/app/NQNfcNci"
printf 'donor-nfc' > "$work/p3/product/pangu/system/app/NQNfcNci/NQNfcNci.apk"
mkdir -p "$work/b3/product/app"
DEBLOAT_KEEP="Other"
B_FS="$work/b3" P_FS="$work/p3" nfc_from_base > "$work/p3.out" 2>&1
check "missing base NFC warns" grep -q 'WARN NFC: base has no' "$work/p3.out"
check "missing base NFC keeps donor NQNfcNci" test -f "$work/p3/product/pangu/system/app/NQNfcNci/NQNfcNci.apk"

check "missing base NFC keeps donor XMNfcNci/Nfc_st" \
    test "$DEBLOAT_KEEP" = "Other XMNfcNci Nfc_st"
DEBLOAT_KEEP=""
B_FS="$work/b1" P_FS="$work/p1" nfc_from_base > /dev/null 2>&1
check "base NFC present: donor apps stay on the debloat list" test -z "$DEBLOAT_KEEP"

# 4) patch_port_resources calls nfc_from_base before debloat_packages
python3 - "$repo/scripts/port.sh" <<'PY'
import sys
t = open(sys.argv[1]).read()
start = t.index('patch_port_resources() {')
end = t.index('\n}\n', start)
body = t[start:end]
nfc = body.index('nfc_from_base')
debloat = body.index('debloat_packages')
assert nfc < debloat, (nfc, debloat)
PY
check "nfc_from_base runs before debloat_packages in patch_port_resources" true

exit "$fail"
