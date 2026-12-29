#!/usr/bin/env bash
# Regression test for the Adreno GPU driver labeling method:
# scripts/gpu_driver_fix.py appends fs_config/file_contexts entries for the
# driver files shipped under devices/marble/vendor/{lib,lib64,firmware,
# etc/permissions}, never changes entries the base already has, updates the
# runtime vendor_file_contexts and is idempotent. The driver files themselves
# are copied by apply_device_files().
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

make_base() { # root
    local root=$1
    mkdir -p "$root/config" "$root/vendor/etc/selinux"
    printf '/ 0 0 0755\n' > "$root/config/vendor_fs_config"
    printf '/ u:object_r:vendor_file:s0\n' > "$root/config/vendor_file_contexts"
    printf '/vendor/etc/init/foo\\.rc u:object_r:vendor_configs_file:s0\n' \
        > "$root/vendor/etc/selinux/vendor_file_contexts"
}

# --- a small fake device tree
dev="$work/dev"
mkdir -p "$dev/vendor/lib/egl" "$dev/vendor/lib64/hw" "$dev/vendor/firmware" "$dev/vendor/etc/permissions"
printf x > "$dev/vendor/lib/libfoo.so"
printf x > "$dev/vendor/lib/egl/libEGL_bar.so"
printf x > "$dev/vendor/lib64/hw/vulkan.baz.so"
printf x > "$dev/vendor/firmware/a660_sqe.fw"
printf x > "$dev/vendor/etc/permissions/android.hardware.vulkan.version-1_3.xml"

root="$work/b"
make_base "$root"
# an entry the base already has must win (mode and label unchanged)
printf 'vendor/lib/libfoo.so 0 0 0644\n' >> "$root/config/vendor_fs_config"
printf '/vendor/lib/libfoo\\.so u:object_r:vendor_file:s0\n' >> "$root/config/vendor_file_contexts"

python3 "$repo/scripts/gpu_driver_fix.py" "$root" "$dev" > "$work/first.out" 2>&1
check "helper succeeds" test -s "$work/first.out"
check "stock fs_config entry preserved" grep -qx 'vendor/lib/libfoo.so 0 0 0644' "$root/config/vendor_fs_config"
check "stock file_contexts entry preserved" grep -qxF '/vendor/lib/libfoo\.so u:object_r:vendor_file:s0' "$root/config/vendor_file_contexts"
check "new lib gets same_process_hal_file + 0755" \
    bash -c "grep -qx 'vendor/lib/egl/libEGL_bar.so 0 0 0755' '$root/config/vendor_fs_config' && grep -qxF '/vendor/lib/egl/libEGL_bar\.so u:object_r:same_process_hal_file:s0' '$root/config/vendor_file_contexts'"
check "lib64 gets same_process_hal_file" \
    grep -qxF '/vendor/lib64/hw/vulkan\.baz\.so u:object_r:same_process_hal_file:s0' "$root/config/vendor_file_contexts"
check "firmware gets system_file + 0644" \
    bash -c "grep -qx 'vendor/firmware/a660_sqe.fw 0 0 0644' '$root/config/vendor_fs_config' && grep -qxF '/vendor/firmware/a660_sqe\.fw u:object_r:system_file:s0' '$root/config/vendor_file_contexts'"
check "permissions xml gets vendor_configs_file + 0644" \
    bash -c "grep -qx 'vendor/etc/permissions/android.hardware.vulkan.version-1_3.xml 0 0 0644' '$root/config/vendor_fs_config' && grep -qxF '/vendor/etc/permissions/android\.hardware\.vulkan\.version-1_3\.xml u:object_r:vendor_configs_file:s0' '$root/config/vendor_file_contexts'"
check "runtime file_contexts labels the new lib" \
    grep -qF '/(vendor|system/vendor)/lib64/hw/vulkan\.baz\.so u:object_r:same_process_hal_file:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"

# idempotent
python3 "$repo/scripts/gpu_driver_fix.py" "$root" "$dev" > "$work/second.out" 2>&1
check "second run reports prepared" grep -q 'already prepared' "$work/second.out"
check "no duplicated fs_config entries" \
    test "$(grep -c '^vendor/lib64/hw/vulkan.baz.so ' "$root/config/vendor_fs_config")" -eq 1

# missing config fails loudly
mkdir -p "$work/broken/vendor/etc/selinux"
printf '\n' > "$work/broken/vendor/etc/selinux/vendor_file_contexts"
if python3 "$repo/scripts/gpu_driver_fix.py" "$work/broken" "$dev" > "$work/broken.out" 2>&1; then
    echo "FAIL: missing config should fail the helper"; fail=1
else
    echo "ok: missing config fails the helper"
fi
check "missing config named in the error" grep -q 'vendor_fs_config missing' "$work/broken.out"

# --- the real device tree: every shipped driver file gets an entry
real="$work/real"
make_base "$real"
python3 "$repo/scripts/gpu_driver_fix.py" "$real" "$repo/devices/marble/gpu_driver" > "$work/real.out" 2>&1
n_files=$(find "$repo/devices/marble/gpu_driver/vendor/lib" "$repo/devices/marble/gpu_driver/vendor/lib64" \
    "$repo/devices/marble/gpu_driver/vendor/firmware" "$repo/devices/marble/gpu_driver/vendor/etc/permissions" \
    -type f | wc -l)
n_entries=$(grep -cE '^vendor/(lib|lib64|firmware|etc/permissions)/' "$real/config/vendor_fs_config")
check "all $n_files driver files are in fs_config" test "$n_entries" -eq "$n_files"
check "all driver files are in file_contexts" \
    test "$(grep -cE '^/vendor/(lib|lib64|firmware|etc/permissions)/' "$real/config/vendor_file_contexts")" -eq "$n_files"
check "driver libraries are 0755" \
    test "$(grep -E '^vendor/(lib|lib64)/.*\.so ' "$real/config/vendor_fs_config" | grep -cv ' 0755$')" -eq 0

# --- GPU_DRIVER gates the overlay
eval "$(sed -n '/^gpu_driver_fix()/,/^}/p' "$repo/scripts/port.sh")"
# shellcheck disable=SC2317
log()  { printf 'LOG %s\n' "$*"; }
# shellcheck disable=SC2317
ok()   { printf 'OK %s\n' "$*"; }
# shellcheck disable=SC2317
warn() { printf 'WARN %s\n' "$*"; }
# shellcheck disable=SC2317
die()  { printf 'DIE %s\n' "$*"; exit 1; }
# shellcheck disable=SC2034
SCRIPT_DIR="$repo/scripts"
gdev="$work/gdev"; mkdir -p "$gdev/gpu_driver/vendor/lib"
printf x > "$gdev/gpu_driver/vendor/lib/libgate.so"
# shellcheck disable=SC2034
DEVICE_FILES_DIR="$gdev"
# shellcheck disable=SC2034
WORK="$work/gatework"; mkdir -p "$WORK"

gate="$work/gate-off"; make_base "$gate"; mkdir -p "$gate/vendor"
# shellcheck disable=SC2034
B_FS="$gate" GPU_DRIVER=false gpu_driver_fix > "$work/gate-off.out" 2>&1
check "off: driver file not copied" test ! -e "$gate/vendor/lib/libgate.so"
check "off: logged as disabled" grep -q 'gpu-driver: disabled' "$work/gate-off.out"
check "off: no fs_config entry" bash -c "! grep -q libgate.so '$gate/config/vendor_fs_config'"

gate="$work/gate-on"; make_base "$gate"; mkdir -p "$gate/vendor"
# shellcheck disable=SC2034
B_FS="$gate" GPU_DRIVER=true gpu_driver_fix > "$work/gate-on.out" 2>&1
check "on: driver file copied" test -f "$gate/vendor/lib/libgate.so"
check "on: fs_config entry added" grep -qx 'vendor/lib/libgate.so 0 0 0755' "$gate/config/vendor_fs_config"
check "on: file_contexts entry added" grep -qxF '/vendor/lib/libgate\.so u:object_r:same_process_hal_file:s0' "$gate/config/vendor_file_contexts"
check "on: applied logged" grep -q 'gpu-driver: Adreno GPU driver applied (1 files)' "$work/gate-on.out"

# wiring
check "port.sh defines gpu_driver_fix" grep -q '^gpu_driver_fix()' "$repo/scripts/port.sh"
check "port.sh calls gpu_driver_fix in main" grep -q '^    gpu_driver_fix' "$repo/scripts/port.sh"
check "workflow exposes the gpu_driver input" grep -q '^      gpu_driver:' "$repo/.github/workflows/port-hyperos.yml"
check "workflow passes GPU_DRIVER to port.sh" grep -qF 'GPU_DRIVER: ${{ inputs.gpu_driver }}' "$repo/.github/workflows/port-hyperos.yml"
check "workflow Summary passes and prints GPU_DRIVER" \
    python3 - "$repo/.github/workflows/port-hyperos.yml" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"      - name: Summary\n(.*?)(?=\n      - name: |\Z)", text, re.S)
assert m, "Summary step not found"
step = m.group(0)
assert "GPU_DRIVER: ${{ inputs.gpu_driver }}" in step, step
assert 'echo "| GPU driver | ${GPU_DRIVER} |"' in step, step
PY
check "validate workflow runs test_gpu_driver.sh" \
    grep -q 'bash tests/test_gpu_driver.sh' "$repo/.github/workflows/validate.yml"

exit "$fail"
