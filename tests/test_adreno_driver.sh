#!/usr/bin/env bash
# Regression test for the optional Adreno GPU driver overlay (adreno_driver
# workflow boolean, default off): scripts/vendor_overlay.py copies the module's
# system/vendor tree over the base vendor partition and fills in fs_config /
# file_contexts for new paths from a stock sibling.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

check "port.sh defaults ADRENO_DRIVER off" grep -q '^ADRENO_DRIVER=${ADRENO_DRIVER:-false}' "$repo/scripts/port.sh"
check "port.sh has the V837.0.9 full zip URL" \
    grep -q 'V837.0.9-.full.zip' "$repo/scripts/port.sh"
check "driver step selects the Adreno EGL/Vulkan props" \
    bash -c "grep -q 'set_prop \"\$B_FS/vendor/build.prop\" ro.hardware.vulkan adreno' '$repo/scripts/port.sh' && grep -q 'set_prop \"\$B_FS/vendor/build.prop\" ro.hardware.egl adreno' '$repo/scripts/port.sh'"
check "workflow exposes adreno_driver (default false) and keeps <=25 inputs" python3 - "$repo/.github/workflows/port-hyperos.yml" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
block = t.split("  workflow_dispatch:", 1)[1].split("\npermissions:", 1)[0]
names = re.findall(r"^      ([a-zA-Z0-9_]+):", block, re.M)
assert len(names) <= 25, "workflow inputs = %d: %s" % (len(names), names)
assert "adreno_driver" in names
assert "mediaeditor_apk_url" not in names
m = re.search(r"^      adreno_driver:\n(.*?)(?=^      \S|\Z)", block, re.M | re.S)
assert m, "no adreno_driver input block"
assert "default: false" in m.group(1) and "type: boolean" in m.group(1)
assert t.count("ADRENO_DRIVER: ${{ inputs.adreno_driver && 'true' || 'false' }}") == 2
assert "MEDIAEDITOR_APK_URL: \"\"" in t
assert "MEDIAEDITOR_APK: ${{ env.MEDIAEDITOR_APK_URL }}" in t
assert "inputs.mediaeditor_apk_url" not in t
PY

# ---- scripts/vendor_overlay.py on a small fake vendor tree
root="$work/root"
mkdir -p "$root/vendor/lib64/egl" "$root/vendor/etc/permissions" "$root/config"
printf 'old-gsl' > "$root/vendor/lib64/libgsl.so"
printf 'old-egl' > "$root/vendor/lib64/egl/libGLESv2_adreno.so"
printf 'old-xml' > "$root/vendor/etc/permissions/android.hardware.vulkan.level-1.xml"
cat > "$root/config/vendor_fs_config" <<'EOF'
/ 0 0 0755
vendor/lib64 0 0 0755
vendor/lib64/libgsl.so 0 0 0644
vendor/lib64/egl 0 0 0755
vendor/lib64/egl/libGLESv2_adreno.so 0 0 0644
vendor/etc/permissions 0 0 0755
vendor/etc/permissions/android.hardware.vulkan.level-1.xml 0 0 0644
EOF
cat > "$root/config/vendor_file_contexts" <<'EOF'
/ u:object_r:vendor_file:s0
/vendor/lib64 u:object_r:vendor_file:s0
/vendor/lib64/libgsl\.so u:object_r:same_process_hal_file:s0
/vendor/lib64/egl u:object_r:vendor_file:s0
/vendor/lib64/egl/libGLESv2_adreno\.so u:object_r:same_process_hal_file:s0
/vendor/etc/permissions u:object_r:vendor_configs_file:s0
/vendor/etc/permissions/android.hardware.vulkan.level-1\.xml u:object_r:vendor_configs_file:s0
EOF

src="$work/src"
mkdir -p "$src/lib64/egl" "$src/lib64/hw" "$src/firmware" "$src/etc/permissions"
printf 'new-gsl' > "$src/lib64/libgsl.so"
printf 'new-egl' > "$src/lib64/egl/libGLESv2_adreno.so"
printf 'new-vulkan' > "$src/lib64/hw/vulkan.adreno.so"
printf 'new-fw' > "$src/firmware/a660_sqe.fw"
printf 'new-xml' > "$src/etc/permissions/test.xml"

python3 "$repo/scripts/vendor_overlay.py" "$root" "$src" > "$work/overlay.out"
check "existing driver files are replaced" \
    bash -c "[[ \$(cat '$root/vendor/lib64/libgsl.so') == new-gsl ]]"
check "existing EGL lib is replaced" \
    bash -c "[[ \$(cat '$root/vendor/lib64/egl/libGLESv2_adreno.so') == new-egl ]]"
check "new file copied into a new directory" test -f "$root/vendor/lib64/hw/vulkan.adreno.so"
check "firmware from the zip is overlaid" test -f "$root/vendor/firmware/a660_sqe.fw"
check "new file inherits the sibling fs_config mode" \
    grep -qx 'vendor/lib64/hw/vulkan.adreno.so 0 0 0644' "$root/config/vendor_fs_config"
check "new directory gets an fs_config entry" \
    grep -qx 'vendor/lib64/hw 0 0 0755' "$root/config/vendor_fs_config"
check "new library inherits the sibling SELinux label" \
    grep -qF '/vendor/lib64/hw/vulkan\.adreno\.so u:object_r:same_process_hal_file:s0' \
    "$root/config/vendor_file_contexts"
check "new permissions XML inherits the vendor_configs_file label" \
    grep -qF '/vendor/etc/permissions/test\.xml u:object_r:vendor_configs_file:s0' \
    "$root/config/vendor_file_contexts"
check "new firmware gets a context entry" \
    grep -qF '/vendor/firmware/a660_sqe\.fw ' "$root/config/vendor_file_contexts"

fs_before=$(wc -l < "$root/config/vendor_fs_config")
ctx_before=$(wc -l < "$root/config/vendor_file_contexts")
python3 "$repo/scripts/vendor_overlay.py" "$root" "$src" > "$work/overlay2.out"
check "second overlay run keeps config sizes (idempotent)" \
    test "$(wc -l < "$root/config/vendor_fs_config")" -eq "$fs_before"
check "second overlay run does not duplicate file_contexts" \
    test "$(wc -l < "$root/config/vendor_file_contexts")" -eq "$ctx_before"
check "missing source tree fails loudly" \
    bash -c "! python3 '$repo/scripts/vendor_overlay.py' '$root' '$work/nope'"
check "source without files fails loudly" \
    bash -c "mkdir -p '$work/empty' && ! python3 '$repo/scripts/vendor_overlay.py' '$root' '$work/empty'"

# ---- adreno_driver_install from port.sh with a fake module zip
eval "$(sed -n '/^adreno_driver_install()/,/^}/p' "$repo/scripts/port.sh")"
export SCRIPT_DIR="$repo/scripts"
is_true() { [[ ${1,,} == true || $1 == 1 || ${1,,} == yes ]]; }
log() { printf 'LOG %s\n' "$*"; }
ok()  { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die() { echo "DIE $*" >&2; exit 1; }
set_prop() { :; }
fetch() { echo "$FAKE_ZIP"; }

python3 - "$work/mod.zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("module.prop", "id=adreno_gpu_driver\n")
    z.writestr("system/vendor/lib64/libgsl.so", b"driver-lib")
    z.writestr("system/vendor/firmware/a660_sqe.fw", b"driver-fw")
PY

mkdir -p "$work/case1/config" "$work/case1/vendor/lib64"
cp "$root/config/vendor_fs_config" "$root/config/vendor_file_contexts" "$work/case1/config/"
printf 'old' > "$work/case1/vendor/lib64/libgsl.so"
B_FS="$work/case1" WORK="$work/case1/work" KEEP_DOWNLOADS=false FAKE_ZIP="$work/mod.zip" \
    ADRENO_DRIVER=true ADRENO_DRIVER_URL="https://example.invalid/driver.zip" \
    adreno_driver_install > "$work/case1.out" 2>&1
check "ADRENO_DRIVER=true overlays the zip vendor files" \
    bash -c "[[ \$(cat '$work/case1/vendor/lib64/libgsl.so') == driver-lib ]]"
check "ADRENO_DRIVER=true logs both the overlay and the result" \
    bash -c "grep -q 'vendor_overlay: copied 2 files' '$work/case1.out' && grep -q 'adreno driver: V837.0.9' '$work/case1.out'"
check "driver stage is cleaned up" test ! -e "$work/case1/work/adreno_driver"

mkdir -p "$work/case2/config" "$work/case2/vendor/lib64"
cp "$root/config/vendor_fs_config" "$root/config/vendor_file_contexts" "$work/case2/config/"
printf 'stock' > "$work/case2/vendor/lib64/libgsl.so"
B_FS="$work/case2" WORK="$work/case2/work" KEEP_DOWNLOADS=false FAKE_ZIP="$work/mod.zip" \
    ADRENO_DRIVER=false ADRENO_DRIVER_URL="https://example.invalid/driver.zip" \
    adreno_driver_install > "$work/case2.out" 2>&1
check "ADRENO_DRIVER=false leaves the stock vendor untouched" \
    bash -c "[[ \$(cat '$work/case2/vendor/lib64/libgsl.so') == stock ]]"
check "ADRENO_DRIVER=false does not download the driver zip" \
    test ! -e "$work/case2/work/adreno_driver.zip"

exit "$fail"
