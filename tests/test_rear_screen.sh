#!/usr/bin/env bash
# Regression test for drop_rear_screen (port_extras.sh).
#
# Issue #7: a donor with a rear display ships com.xiaomi.subscreencenter. marble has a
# single display, so the app only keeps a notification listener, a daily telemetry
# alarm and ~19 MB resident, and logs "skip bind: IS_INDEPENDENT_REAR_DEVICE=false".
# The build drops the app folder and its pipeline cache, nothing else.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

SCRIPT_DIR="$repo/scripts"
export SCRIPT_DIR
# shellcheck source=../scripts/port_extras.sh
source "$repo/scripts/port_extras.sh"
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
export TARGET_DEVICE=marble

make_tree() { # root
    local root=$1
    mkdir -p "$root/product/app/subscreencenter" \
             "$root/product/etc/pipeline_infos/com.xiaomi.subscreencenter" \
             "$root/product/app/MiuiHome" "$root/product/etc/pipeline_infos/com.other.app"
    : > "$root/product/app/subscreencenter/subscreencenter.apk"
    : > "$root/product/etc/pipeline_infos/com.xiaomi.subscreencenter/shader.bin"
    : > "$root/product/app/MiuiHome/MiuiHome.apk"
    : > "$root/product/etc/pipeline_infos/com.other.app/keep.bin"
}

# A: donor with the rear-screen payload -> app and its pipeline cache removed
make_tree "$work/a"
P_FS="$work/a" drop_rear_screen >"$work/a.out" 2>&1
check "app folder removed" test ! -d "$work/a/product/app/subscreencenter"
check "pipeline cache removed" test ! -d "$work/a/product/etc/pipeline_infos/com.xiaomi.subscreencenter"
check "launcher kept" test -f "$work/a/product/app/MiuiHome/MiuiHome.apk"
check "other pipeline caches kept" test -f "$work/a/product/etc/pipeline_infos/com.other.app/keep.bin"
check "logs what it dropped" grep -q 'dropped product/app/subscreencenter' "$work/a.out"

# B: donor without the payload -> only a log line
mkdir -p "$work/b/product/app"
P_FS="$work/b" drop_rear_screen >"$work/b.out" 2>&1
check "no payload: nothing removed" test -d "$work/b/product/app"
check "no payload: logged" grep -q 'ships no subscreencenter payload' "$work/b.out"

# C: priv-app layout (some donors) is removed as well
mkdir -p "$work/c/product/priv-app/subscreencenter"
: > "$work/c/product/priv-app/subscreencenter/subscreencenter.apk"
P_FS="$work/c" drop_rear_screen >"$work/c.out" 2>&1
check "priv-app layout removed" test ! -d "$work/c/product/priv-app/subscreencenter"

# D: nested donor layout (mi_ext/product) and system_ext/app are handled too
mkdir -p "$work/d/mi_ext/product/app/subscreencenter" \
         "$work/d/mi_ext/product/etc/pipeline_infos/com.xiaomi.subscreencenter" \
         "$work/d/system_ext/app/subscreencenter" \
         "$work/d/product/etc/pipeline_infos/com.other.app"
: > "$work/d/mi_ext/product/app/subscreencenter/subscreencenter.apk"
: > "$work/d/system_ext/app/subscreencenter/subscreencenter.apk"
: > "$work/d/mi_ext/product/etc/pipeline_infos/com.xiaomi.subscreencenter/x.bin"
: > "$work/d/product/etc/pipeline_infos/com.other.app/keep.bin"
P_FS="$work/d" drop_rear_screen >"$work/d.out" 2>&1
check "nested mi_ext app removed" test ! -d "$work/d/mi_ext/product/app/subscreencenter"
check "nested mi_ext pipeline cache removed" \
    test ! -d "$work/d/mi_ext/product/etc/pipeline_infos/com.xiaomi.subscreencenter"
check "system_ext app removed" test ! -d "$work/d/system_ext/app/subscreencenter"
check "unrelated pipeline cache kept" test -f "$work/d/product/etc/pipeline_infos/com.other.app/keep.bin"

exit "$fail"
