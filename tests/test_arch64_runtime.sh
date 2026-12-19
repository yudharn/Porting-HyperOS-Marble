#!/usr/bin/env bash
# Regression test for a64_runtime_32bit_overlay (ARCH64_RUNTIME=base32).
# Builds a fake ext4 APEX payload with a 32-bit linker + libs and checks that
# they are copied as real files into the port /system (the donor APEX stays).
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

for t in debugfs mke2fs zip python3; do
    if ! command -v "$t" >/dev/null 2>&1; then
        echo "skip: $t not available"
        exit 0
    fi
done

base="$work/base"
port="$work/port"
mkdir -p "$base/apex" "$base/lib" "$port/system/system/bin" "$port/system/system/lib" "$port/config" "$work/fixture/bin" "$work/fixture/lib"

printf 'ELF32 fake linker\n' > "$work/fixture/bin/linker"
chmod 0755 "$work/fixture/bin/linker"
printf 'libc32\n' > "$work/fixture/lib/libc.so"
printf 'libm32\n' > "$work/fixture/lib/libm.so"
ln -s libm.so "$work/fixture/lib/libdl.so"
ln -s /apex/com.android.runtime/lib/libc.so "$work/fixture/lib/liblog.so"
printf 'mallocdebug32\n' > "$work/fixture/lib/libc_malloc_debug.so"
printf 'mallocHooks32\n' > "$work/fixture/lib/libc_malloc_hooks.so"
# A15 runtime APEX ships symlinks into /system/lib for these libs: the real
# files live in the base system/lib and must not be replaced by self-symlinks.
ln -s /system/lib/libc++.so "$work/fixture/lib/libc++.so"
printf 'libcpp32\n' > "$base/lib/libc++.so"
ln -s /system/lib/libexisting.so "$work/fixture/lib/libexisting.so"
ln -s /system/lib/libmissing.so "$work/fixture/lib/libmissing.so"
truncate -s 8M "$work/payload.img"
mke2fs -q -t ext4 -d "$work/fixture" "$work/payload.img"
(
    cd "$work"
    cp payload.img apex_payload.img
    zip -q "$base/apex/com.android.runtime.apex" apex_payload.img
)

# port layout: the base copy left dangling symlinks to the donor APEX
ln -s /apex/com.android.runtime/bin/linker "$port/system/system/bin/linker"
ln -s /apex/com.android.runtime/lib/libc.so "$port/system/system/lib/libc.so"
ln -s /apex/com.android.runtime/lib/libm.so "$port/system/system/lib/libm.so"
# the base system/lib copy already provided these real files before the overlay
printf 'stale-cpp32\n' > "$port/system/system/lib/libc++.so"
printf 'existing32\n' > "$port/system/system/lib/libexisting.so"

printf '/system/bin/linker 0 2000 0755\n' > "$base/system_fs_config"
printf '/system/lib/libc.so 0 0 0644\n' >> "$base/system_fs_config"
printf '/system/lib/libm.so 0 0 0644\n' >> "$base/system_fs_config"
printf '/system/lib/libdl.so 0 0 0644\n' >> "$base/system_fs_config"
printf '/system/lib/liblog.so 0 0 0644\n' >> "$base/system_fs_config"
printf '/system/lib/libc++.so 0 0 0644\n' >> "$base/system_fs_config"
printf '/system/bin/linker u:object_r:system_linker_exec:s0\n' > "$base/system_file_contexts"
printf '/system/lib/libc\\.so u:object_r:system_lib_file:s0\n' >> "$base/system_file_contexts"
printf '/system/lib/libm\\.so u:object_r:system_lib_file:s0\n' >> "$base/system_file_contexts"
printf '/system/lib/libdl\\.so u:object_r:system_lib_file:s0\n' >> "$base/system_file_contexts"
printf '/system/lib/liblog\\.so u:object_r:system_lib_file:s0\n' >> "$base/system_file_contexts"
printf '/system/lib/libc\\+\\+\\.so u:object_r:system_lib_file:s0\n' >> "$base/system_file_contexts"
printf '/system/system/bin/linker 0 2000 0755\n' > "$port/config/system_fs_config"
printf '/system/system/lib/libc.so 0 0 0644\n' >> "$port/config/system_fs_config"
printf '/system/system/lib/libm.so 0 0 0644\n' >> "$port/config/system_fs_config"
: > "$port/config/system_file_contexts"
printf 'system/system/lib/libc.so\nsystem/system/lib/libm.so\n' > "$work/list.txt"

(
    set -u
    P_FS=$port
    BIN=/nonexistent
    warn() { echo "warn: $*" >&2; }
    ok() { :; }
    log() { :; }
    source "$repo/scripts/port_arch64.sh"
    a64_runtime_32bit_overlay "$base" "$port/system/system" "$work/list.txt"
    a64_sync_cfg system "$base" "$work/list.txt"
)

fail=0
check() { # test-description command...
    local d=$1; shift
    if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi
}
check "linker is a real file" test -f "$port/system/system/bin/linker" -a ! -L "$port/system/system/bin/linker"
check "linker is executable" test -x "$port/system/system/bin/linker"
check "libc is a real file" test -f "$port/system/system/lib/libc.so" -a ! -L "$port/system/system/lib/libc.so"
check "libm is a real file" test -f "$port/system/system/lib/libm.so" -a ! -L "$port/system/system/lib/libm.so"
check "libdl symlink resolved to a real file" test -f "$port/system/system/lib/libdl.so" -a ! -L "$port/system/system/lib/libdl.so"
check "libdl content is the libm target" grep -qx libm32 "$port/system/system/lib/libdl.so"
check "liblog absolute symlink resolved to a real file" test -f "$port/system/system/lib/liblog.so" -a ! -L "$port/system/system/lib/liblog.so"
check "liblog content is the libc target" grep -qx libc32 "$port/system/system/lib/liblog.so"
check "linker in fs_config" grep -qxF '/system/system/bin/linker 0 2000 0755' "$port/config/system_fs_config"
check "libc in fs_config" grep -qxF '/system/system/lib/libc.so 0 0 0644' "$port/config/system_fs_config"
check "linker label" grep -qxF '/system/system/bin/linker u:object_r:system_linker_exec:s0' "$port/config/system_file_contexts"
check "libc label" grep -qxF '/system/system/lib/libc\.so u:object_r:system_lib_file:s0' "$port/config/system_file_contexts"
check "malloc_debug fallback fs_config" grep -qxF '/system/system/lib/libc_malloc_debug.so 0 0 0644' "$port/config/system_fs_config"
check "malloc_debug fallback label" grep -qxF '/system/system/lib/libc_malloc_debug\.so u:object_r:system_lib_file:s0' "$port/config/system_file_contexts"
check "malloc_hooks fallback fs_config" grep -qxF '/system/system/lib/libc_malloc_hooks.so 0 0 0644' "$port/config/system_fs_config"

# issue #5: APEX symlinks into /system/lib must not become self-referential symlinks
check "libc++.so is a real file, not a self-symlink" test -f "$port/system/system/lib/libc++.so" -a ! -L "$port/system/system/lib/libc++.so"
check "libc++.so content came from base system/lib" grep -qx libcpp32 "$port/system/system/lib/libc++.so"
check "existing real file is not replaced by an unresolved symlink" test -f "$port/system/system/lib/libexisting.so" -a ! -L "$port/system/system/lib/libexisting.so"
check "existing real file content preserved" grep -qx existing32 "$port/system/system/lib/libexisting.so"
check "missing symlink target is skipped" test ! -e "$port/system/system/lib/libmissing.so" -a ! -L "$port/system/system/lib/libmissing.so"
check "libc++.so in fs_config" grep -qxF '/system/system/lib/libc++.so 0 0 0644' "$port/config/system_fs_config"
check "libc++.so label" grep -qxF '/system/system/lib/libc\+\+\.so u:object_r:system_lib_file:s0' "$port/config/system_file_contexts"

exit "$fail"
