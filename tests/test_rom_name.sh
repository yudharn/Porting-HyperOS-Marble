#!/usr/bin/env bash
# Regression test for the output zip / artifact name: the HyperYDOS prefix and
# the optional rom_version suffix (empty = no suffix).
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

die() { printf 'DIE %s\n' "$*" >&2; exit 1; }
export TARGET_DEVICE=marble
eval "$(sed -n '/^rom_zip_name()/,/^}/p' "$repo/scripts/port.sh")"

ROM_VERSION=""
check "default name is HyperYDOS + port version + date" \
    test "$(rom_zip_name OS4.0.100.1.XPICNXM 20261221)" = \
         "HyperYDOS_OS4.0.100.1.XPICNXM_marble_port_20261221"
ROM_VERSION=v1
check "rom_version follows the HyperYDOS prefix" \
    test "$(rom_zip_name OS4.0.100.1.XPICNXM 20261221)" = \
         "HyperYDOS-v1_OS4.0.100.1.XPICNXM_marble_port_20261221"
ROM_VERSION=2.5-beta
check "rom_version may contain dots and dashes" \
    test "$(rom_zip_name OS4 20261221)" = "HyperYDOS-2.5-beta_OS4_marble_port_20261221"

out=$( ( export ROM_VERSION='../evil'; rom_zip_name x y ) 2>&1 ) && rc=0 || rc=$?
check "unsafe rom_version fails loudly" test "$rc" -ne 0
check "unsafe rom_version error names the setting" grep -q 'ROM_VERSION' <<< "$out"
check "unsafe rom_version creates no name" bash -c "! grep -q 'HyperYDOS' <<< '$out'"

check "port.sh uses rom_zip_name for the output zip" \
    grep -q 'name=$(rom_zip_name' "$repo/scripts/port.sh"
check "workflow exposes a rom_version input" \
    grep -q '^      rom_version:' "$repo/.github/workflows/port-hyperos.yml"
check "workflow passes ROM_VERSION to port.sh" \
    grep -qF 'ROM_VERSION: ${{ inputs.rom_version }}' "$repo/.github/workflows/port-hyperos.yml"
check "README documents rom_version" grep -q '`rom_version`' "$repo/README.md"

exit "$fail"
