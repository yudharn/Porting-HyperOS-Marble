#!/usr/bin/env bash
# Regression test: MiSound is kept from the donor, not replaced with the base one.
# REPLACE_FROM_BASE no longer contains "misound" (scripts/port.sh default and the
# workflow env), so patch_port_resources never calls app_from_base MiSound.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

check "port.sh default REPLACE_FROM_BASE keeps the donor MiSound" python3 - "$repo/scripts/port.sh" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
m = re.search(r'^REPLACE_FROM_BASE=\$\{REPLACE_FROM_BASE:-(.*)\}$', t, re.M)
assert m, "REPLACE_FROM_BASE default not found"
items = m.group(1).strip('"').split()
assert "misound" not in items, items
assert "biometric" in items, items
PY

check "workflow env REPLACE_FROM_BASE keeps the donor MiSound" python3 - "$repo/.github/workflows/port-hyperos.yml" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
m = re.search(r'^  REPLACE_FROM_BASE: "(.*)"', t, re.M)
assert m, "workflow REPLACE_FROM_BASE not found"
items = m.group(1).split()
assert "misound" not in items, items
assert "biometric" in items, items
PY

# The misound branch still exists, but only runs when the list asks for it.
check "app_from_base MiSound is still available as an explicit opt-in" \
    grep -q 'app_from_base MiSound' "$repo/scripts/port.sh"
check "port.sh reports the kept donor MiSound in the build log" \
    grep -q 'MiSound: donor copy kept' "$repo/scripts/port.sh"

# Functional check: app_from_base replaces the donor folder only when called.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/B_FS/product/app/MiSound" "$work/P_FS/product/app/MiSound"
printf 'base' > "$work/B_FS/product/app/MiSound/MiSound.apk"
printf 'donor' > "$work/P_FS/product/app/MiSound/MiSound.apk"
eval "$(sed -n '/^app_from_base()/,/^}/p' "$repo/scripts/port.sh")"
export B_FS="$work/B_FS" P_FS="$work/P_FS"
base_privapp_perms() { :; }
log() { :; }
ok() { :; }
# default list (no misound): the donor folder is untouched
for item in device_features displayconfig overlay camera biometric; do
    case $item in misound) app_from_base MiSound ;; esac
done
check "donor MiSound survives with the default list" \
    bash -c "[[ \$(cat '$work/P_FS/product/app/MiSound/MiSound.apk') == donor ]]"
# explicit opt-in still replaces it with the base copy
app_from_base MiSound
check "explicit misound opt-in replaces it with the base copy" \
    bash -c "[[ \$(cat '$work/P_FS/product/app/MiSound/MiSound.apk') == base ]]"

exit "$fail"
