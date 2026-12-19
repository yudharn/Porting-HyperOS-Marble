#!/usr/bin/env bash
# Regression test for the vold/vold_prepare_subdirs Android version gate in
# scripts/port_arch64.sh (issue #5).
#
# A base A15 vold copied into an A17 donor system exits with status 1 under the
# A17 vold.rc (reboot_on_failure) and reboots the phone before the boot
# animation. The base vold must only be taken when the donor SDK is not newer
# than the base SDK; otherwise the donor's own binaries stay.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
port=$work/port
trap 'rm -rf "$work"' EXIT

fail=0
check() { # test-description command...
    local d=$1; shift
    if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi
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

    # unit: just the version decision
    if a64_keep_donor_vold 35 37; then echo 0 > "$work/rc_a15_a17"; else echo 1 > "$work/rc_a15_a17"; fi
    if a64_keep_donor_vold 35 35; then echo 0 > "$work/rc_a15_a15"; else echo 1 > "$work/rc_a15_a15"; fi
    if a64_keep_donor_vold 37 35; then echo 0 > "$work/rc_a17_a15"; else echo 1 > "$work/rc_a17_a15"; fi
    if a64_keep_donor_vold "" 37; then echo 0 > "$work/rc_unknown"; else echo 1 > "$work/rc_unknown"; fi
) || true

# arch64_fix end-to-end on fixtures: A15 base override + A17 donor
base=$work/base
mkdir -p "$base/bin" "$base/lib"
printf 'ro.build.version.sdk=35\n' > "$base/build.prop"
printf 'ELF32 base linker\n' > "$base/bin/linker"
printf 'ELF32 base vold\n' > "$base/bin/vold"
printf 'ELF32 base vold_prepare_subdirs\n' > "$base/bin/vold_prepare_subdirs"
printf '/system/lib/libc.so 0 0 0644\n' > "$base/system_fs_config"
printf '/system/lib/libc\\.so u:object_r:system_lib_file:s0\n' > "$base/system_file_contexts"

mkdir -p "$port/system/system/bin" "$port/config" "$port/vendor/etc/init" "$port/odm/etc" \
         "$port/vendor" "$port/system_ext"
printf 'ro.build.version.sdk=37\n' > "$port/system/system/build.prop"
printf 'ELF32 donor linker\n' > "$port/system/system/bin/linker"
printf 'ELF64 donor vold\n' > "$port/system/system/bin/vold"
printf 'ELF64 donor vold_prepare_subdirs\n' > "$port/system/system/bin/vold_prepare_subdirs"
: > "$port/vendor/build.prop"
: > "$port/odm/etc/build.prop"
: > "$port/config/system_fs_config"
: > "$port/config/system_file_contexts"

(
    set -u
    warn() { echo "warn: $*" >&2; }
    ok() { :; }
    log() { echo "$*"; }
    get_prop() { sed -n "s/^$2=//p" "$1" 2>/dev/null | head -1; }
    set_prop() { :; }
    is_true() { return 1; }
    P_FS=$port
    B_FS=$port
    B_IMG=$work/noimg
    WORK=$work/w
    EXTRACT_EROFS=/nonexistent
    mkdir -p "$WORK"
    BIN=/nonexistent
    source "$repo/scripts/port_arch64.sh"
    ARCH64_FIX=true
    ARCH64_COPY_LIB=false
    ARCH64_RUNTIME=off
    A64_BASE_SYS_OVERRIDE=$base
    A64_BASE_CFG_OVERRIDE=$base
    a64_check_runtime_linker() { :; }
    arch64_fix > "$work/fix.out" 2>&1
) || true

check "A15 base -> A17 donor keeps donor vold" test "$(cat "$work/rc_a15_a17")" == 0
check "same SDK takes the base vold" test "$(cat "$work/rc_a15_a15")" == 1
check "older donor takes the base vold" test "$(cat "$work/rc_a17_a15")" == 1
check "unknown SDK falls back to the base vold" test "$(cat "$work/rc_unknown")" == 1
check "arch64_fix kept donor vold (A17)" grep -qx 'ELF64 donor vold' "$port/system/system/bin/vold"
check "arch64_fix kept donor vold_prepare_subdirs (A17)" grep -qx 'ELF64 donor vold_prepare_subdirs' "$port/system/system/bin/vold_prepare_subdirs"
check "arch64_fix still took base linker" grep -qx 'ELF32 base linker' "$port/system/system/bin/linker"
check "arch64_fix logged the keep decision" grep -q "keeping the donor's vold/vold_prepare_subdirs" "$work/fix.out"

# Donor not newer (A17 base -> A15 donor) still takes the base binaries
port2=$work/port2
mkdir -p "$port2/system/system/bin" "$port2/config" "$port2/vendor/etc/init" "$port2/odm/etc" \
         "$port2/vendor" "$port2/system_ext"
printf 'ro.build.version.sdk=35\n' > "$port2/system/system/build.prop"
printf 'ELF32 donor linker\n' > "$port2/system/system/bin/linker"
printf 'ELF32 donor vold\n' > "$port2/system/system/bin/vold"
printf 'ELF32 donor vold_prepare_subdirs\n' > "$port2/system/system/bin/vold_prepare_subdirs"
: > "$port2/vendor/build.prop"
: > "$port2/odm/etc/build.prop"
: > "$port2/config/system_fs_config"
: > "$port2/config/system_file_contexts"
(
    set -u
    warn() { echo "warn: $*" >&2; }
    ok() { :; }
    log() { echo "$*"; }
    get_prop() { sed -n "s/^$2=//p" "$1" 2>/dev/null | head -1; }
    set_prop() { :; }
    is_true() { return 1; }
    P_FS=$port2
    B_FS=$port2
    B_IMG=$work/noimg
    WORK=$work/w2
    EXTRACT_EROFS=/nonexistent
    mkdir -p "$WORK"
    BIN=/nonexistent
    source "$repo/scripts/port_arch64.sh"
    ARCH64_FIX=true
    ARCH64_COPY_LIB=false
    ARCH64_RUNTIME=off
    A64_BASE_SYS_OVERRIDE=$base
    A64_BASE_CFG_OVERRIDE=$base
    a64_check_runtime_linker() { :; }
    arch64_fix > "$work/fix2.out" 2>&1
) || true

check "A15 base -> A15 donor takes the base vold" grep -qx 'ELF32 base vold' "$port2/system/system/bin/vold"
check "A15 base -> A15 donor takes the base vold_prepare_subdirs" grep -qx 'ELF32 base vold_prepare_subdirs' "$port2/system/system/bin/vold_prepare_subdirs"

exit "$fail"
