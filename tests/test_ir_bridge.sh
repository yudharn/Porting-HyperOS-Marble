#!/usr/bin/env bash
# Regression test for the marble IR AIDL bridge (issue #1):
# scripts/ir_bridge_fix.py labels the vendor IR bridge files from the stock IR
# HIDL HAL entries and updates runtime vendor_file_contexts; the device tree
# files exist and declare IConsumerIr/default.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

root="$work/b"
mkdir -p "$root/config" "$root/vendor/bin/hw" "$root/vendor/etc/init" \
    "$root/vendor/etc/vintf/manifest" "$root/vendor/etc/selinux"

# stock reference files and the bridge files copied from devices/marble/vendor
touch "$root/vendor/bin/hw/android.hardware.ir@1.0-service"
touch "$root/vendor/etc/init/android.hardware.ir@1.0-service.rc"
touch "$root/vendor/etc/vintf/manifest/vendor.xiaomi.hardware.vibratorfeature.service.xml"
cp "$repo/devices/marble/vendor/bin/hw/ir-bridge" "$root/vendor/bin/hw/"
cp "$repo/devices/marble/vendor/etc/init/ir-bridge.rc" "$root/vendor/etc/init/"
cp "$repo/devices/marble/vendor/etc/vintf/manifest/ir-bridge.xml" \
    "$root/vendor/etc/vintf/manifest/"

cat > "$root/config/vendor_fs_config" <<'EOF'
/ 0 0 0755
vendor/bin/hw/android.hardware.ir@1.0-service 0 2000 0755
vendor/etc/init/android.hardware.ir@1.0-service.rc 0 0 0644
vendor/etc/vintf/manifest/vendor.xiaomi.hardware.vibratorfeature.service.xml 0 0 0644
EOF
cat > "$root/config/vendor_file_contexts" <<'EOF'
/ u:object_r:vendor_file:s0
/vendor/bin/hw/android\.hardware\.ir@1\.0-service u:object_r:hal_ir_default_exec:s0
/vendor/etc/init/android\.hardware\.ir@1\.0-service\.rc u:object_r:vendor_configs_file:s0
/vendor/etc/vintf/manifest/vendor\.xiaomi\.hardware\.vibratorfeature\.service\.xml u:object_r:vendor_configs_file:s0
EOF
cat > "$root/vendor/etc/selinux/vendor_file_contexts" <<'EOF'
/vendor/bin/hw/android\.hardware\.ir@1\.0-service u:object_r:hal_ir_default_exec:s0
EOF

python3 "$repo/scripts/ir_bridge_fix.py" "$root" >"$work/first.out" 2>&1
check "helper succeeds" test -s "$work/first.out"
check "binary fs_config copied from stock IR HAL" \
    grep -qx 'vendor/bin/hw/ir-bridge 0 2000 0755' "$root/config/vendor_fs_config"
check "rc fs_config copied from stock IR HAL" \
    grep -qx 'vendor/etc/init/ir-bridge\.rc 0 0 0644' "$root/config/vendor_fs_config"
check "xml fs_config copied from vibratorfeature manifest" \
    grep -qx 'vendor/etc/vintf/manifest/ir-bridge\.xml 0 0 0644' "$root/config/vendor_fs_config"
check "binary gets hal_ir_default_exec" \
    grep -qxF '/vendor/bin/hw/ir-bridge u:object_r:hal_ir_default_exec:s0' \
    "$root/config/vendor_file_contexts"
check "rc gets vendor_configs_file" \
    grep -qxF '/vendor/etc/init/ir-bridge\.rc u:object_r:vendor_configs_file:s0' \
    "$root/config/vendor_file_contexts"
check "xml gets vendor_configs_file" \
    grep -qxF '/vendor/etc/vintf/manifest/ir-bridge\.xml u:object_r:vendor_configs_file:s0' \
    "$root/config/vendor_file_contexts"
check "runtime file_contexts labels the binary" \
    grep -qF '/(vendor|system/vendor)/bin/hw/ir-bridge u:object_r:hal_ir_default_exec:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"
check "runtime file_contexts labels the rc" \
    grep -qF '/(vendor|system/vendor)/etc/init/ir-bridge\.rc u:object_r:vendor_configs_file:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"
check "runtime file_contexts labels the xml" \
    grep -qF '/(vendor|system/vendor)/etc/vintf/manifest/ir-bridge\.xml u:object_r:vendor_configs_file:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"

# idempotent: a second run does not duplicate entries
python3 "$repo/scripts/ir_bridge_fix.py" "$root" >"$work/second.out" 2>&1
check "second run reports prepared" grep -q 'already prepared' "$work/second.out"
check "fs_config entry not duplicated" \
    test "$(grep -c '^vendor/bin/hw/ir-bridge ' "$root/config/vendor_fs_config")" -eq 1
check "runtime file_contexts entry not duplicated" \
    test "$(grep -c 'bin/hw/ir-bridge' "$root/vendor/etc/selinux/vendor_file_contexts")" -eq 1

# repo artifacts
check "bridge binary is executable and ELF" python3 - "$repo" <<'PY'
import os, sys
p = os.path.join(sys.argv[1], "devices/marble/vendor/bin/hw/ir-bridge")
assert os.access(p, os.X_OK)
with open(p, "rb") as f:
    assert f.read(4) == b"\x7fELF"
PY
check "bridge VINTF declares IConsumerIr/default" \
    bash -c "python3 '$repo/scripts/vintf_hal_probe.py' '$repo/devices/marble/vendor' | grep -qx 'android.hardware.ir.IConsumerIr/default'"
check "rc starts /vendor/bin/hw/ir-bridge" \
    grep -q '^service ir-bridge /vendor/bin/hw/ir-bridge$' \
    "$repo/devices/marble/vendor/etc/init/ir-bridge.rc"
check "rc declares the AIDL interface" \
    grep -q '^    interface aidl android.hardware.ir.IConsumerIr/default$' \
    "$repo/devices/marble/vendor/etc/init/ir-bridge.rc"
check "VINTF fragment version 1" \
    grep -q '^        <version>1</version>$' \
    "$repo/devices/marble/vendor/etc/vintf/manifest/ir-bridge.xml"

exit "$fail"
