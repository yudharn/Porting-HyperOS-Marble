#!/usr/bin/env bash
# Regression test for a64_sync_cfg (scripts/port_arch64.sh).
# Base configs can be flat (imgextractor: /system/lib/libc.so) or nested
# (extract.erofs: /system/system/lib/libc.so). The port key is always the
# port image path (e.g. /system/system/lib/libc.so); only the value is copied.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0

check() { # file expected-line description
    if grep -qxF "$2" "$1"; then echo "ok: $3"; else
        echo "FAIL: $3 (missing '$2')"
        echo "--- $1"; cat "$1"
        fail=1
    fi
}

run_case() { # case-name base-system_fs_config base-system_file_contexts list
    local name=$1 bfs=$2 bfc=$3 list=$4
    local base="$work/$name/base" port="$work/$name/port"
    mkdir -p "$base" "$port/config"
    printf '%s\n' "$bfs" > "$base/system_fs_config"
    printf '%s\n' "$bfc" > "$base/system_file_contexts"
    printf '%s\n' "$list" > "$work/$name/list.txt"
    printf '/system/system/lib/libc.so GUESS 0 0\n' > "$port/config/system_fs_config"
    printf '/system/system/lib/libc\\.so u:object_r:GUESS:s0\n' > "$port/config/system_file_contexts"
    (
        set -u
        P_FS=$port
        warn() { echo "warn: $*" >&2; }
        ok() { :; }
        log() { :; }
        source "$repo/scripts/port_arch64.sh"
        a64_sync_cfg system "$base" "$work/$name/list.txt"
    )
    check "$port/config/system_fs_config" "/system/system/lib/libc.so 0 0 0644" "$name fs_config copied from base"
    check "$port/config/system_file_contexts" "/system/system/lib/libc\\.so u:object_r:system_lib_file:s0" "$name file_contexts copied from base"
}

# flat base (imgextractor)
run_case flat \
    "/system/lib/libc.so 0 0 0644" \
    "/system/lib/libc\\.so u:object_r:system_lib_file:s0" \
    "system/system/lib/libc.so"

# nested base (extract.erofs)
run_case nested \
    "/system/system/lib/libc.so 0 0 0644" \
    "/system/system/lib/libc\\.so u:object_r:system_lib_file:s0" \
    "system/system/lib/libc.so"

# system_ext: key depth matches on both sides
name=ext
base="$work/$name/base"; port="$work/$name/port"
mkdir -p "$base" "$port/config"
printf '/system_ext/lib/libfoo.so 0 0 0644\n' > "$base/system_ext_fs_config"
printf '/system_ext/lib/libfoo\\.so u:object_r:system_ext_lib_file:s0\n' > "$base/system_ext_file_contexts"
printf 'system_ext/lib/libfoo.so\n' > "$work/$name/list.txt"
printf '/system_ext/lib/libfoo.so GUESS 0 0\n' > "$port/config/system_ext_fs_config"
printf '/system_ext/lib/libfoo\\.so u:object_r:GUESS:s0\n' > "$port/config/system_ext_file_contexts"
(
    set -u
    P_FS=$port
    warn() { echo "warn: $*" >&2; }
    ok() { :; }
    log() { :; }
    source "$repo/scripts/port_arch64.sh"
    a64_sync_cfg system_ext "$base" "$work/$name/list.txt"
)
check "$port/config/system_ext_fs_config" "/system_ext/lib/libfoo.so 0 0 0644" "system_ext fs_config copied"
check "$port/config/system_ext_file_contexts" "/system_ext/lib/libfoo\\.so u:object_r:system_ext_lib_file:s0" "system_ext file_contexts copied"

exit "$fail"
