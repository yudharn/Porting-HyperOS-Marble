#!/usr/bin/env bash
# Regression test for the marble micharge AIDL bridge:
# scripts/micharge_bridge_fix.py labels the vendor bridge files, registers the
# AIDL service name in vendor_service_contexts, adds the hal_micharge_service
# type and platform_app rules to vendor_sepolicy.cil, and removes the stale
# precompiled policy; the device tree files exist and declare IMiCharge/default.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

root="$work/b"
mkdir -p "$root/config" "$root/vendor/bin/hw" "$root/vendor/etc/init" \
    "$root/vendor/etc/vintf/manifest" "$root/vendor/etc/selinux" \
    "$root/odm/etc/selinux"

# stock reference files and the bridge files copied from devices/marble/vendor
touch "$root/vendor/bin/hw/vendor.xiaomi.hardware.micharge@1.0-service"
touch "$root/vendor/etc/init/vendor.xiaomi.hardware.micharge@1.0-service.rc"
touch "$root/vendor/etc/vintf/manifest/vendor.xiaomi.hardware.micharge@1.0.xml"
cp "$repo/devices/marble/vendor/bin/hw/micharge-bridge" "$root/vendor/bin/hw/"
cp "$repo/devices/marble/vendor/etc/init/micharge-bridge.rc" "$root/vendor/etc/init/"
cp "$repo/devices/marble/vendor/etc/vintf/manifest/micharge-bridge.xml" \
    "$root/vendor/etc/vintf/manifest/"

cat > "$root/config/vendor_fs_config" <<'EOF'
/ 0 0 0755
vendor/bin/hw/vendor.xiaomi.hardware.micharge@1.0-service 0 2000 0755
vendor/etc/init/vendor.xiaomi.hardware.micharge@1.0-service.rc 0 0 0644
vendor/etc/vintf/manifest/vendor.xiaomi.hardware.micharge@1.0.xml 0 0 0644
EOF
cat > "$root/config/vendor_file_contexts" <<'EOF'
/ u:object_r:vendor_file:s0
/vendor/bin/hw/vendor\.xiaomi\.hardware\.micharge@1\.0-service u:object_r:hal_micharge_default_exec:s0
/vendor/etc/init/vendor\.xiaomi\.hardware\.micharge@1\.0-service\.rc u:object_r:vendor_configs_file:s0
/vendor/etc/vintf/manifest/vendor\.xiaomi\.hardware\.micharge@1\.0\.xml u:object_r:vendor_configs_file:s0
EOF
cat > "$root/vendor/etc/selinux/vendor_file_contexts" <<'EOF'
/vendor/bin/hw/vendor\.xiaomi\.hardware\.micharge@1\.0-service u:object_r:hal_micharge_default_exec:s0
EOF
cat > "$root/vendor/etc/selinux/vendor_service_contexts" <<'EOF'
vendor.xiaomi.hardware.micharge@1.0::IMiCharge u:object_r:hal_micharge_hwservice:s0
EOF
cat > "$root/vendor/etc/selinux/vendor_sepolicy.cil" <<'EOF'
(type hal_micharge_default)
EOF
touch "$root/odm/etc/selinux/precompiled_sepolicy" \
      "$root/odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"

python3 "$repo/scripts/micharge_bridge_fix.py" "$root" >"$work/first.out" 2>&1
check "helper succeeds" test -s "$work/first.out"
check "binary fs_config copied from stock micharge HAL" \
    grep -qx 'vendor/bin/hw/micharge-bridge 0 2000 0755' "$root/config/vendor_fs_config"
check "rc fs_config copied from stock micharge HAL" \
    grep -qx 'vendor/etc/init/micharge-bridge\.rc 0 0 0644' "$root/config/vendor_fs_config"
check "xml fs_config copied from stock micharge HAL" \
    grep -qx 'vendor/etc/vintf/manifest/micharge-bridge\.xml 0 0 0644' "$root/config/vendor_fs_config"
check "binary gets hal_micharge_default_exec" \
    grep -qxF '/vendor/bin/hw/micharge-bridge u:object_r:hal_micharge_default_exec:s0' \
    "$root/config/vendor_file_contexts"
check "rc gets vendor_configs_file" \
    grep -qxF '/vendor/etc/init/micharge-bridge\.rc u:object_r:vendor_configs_file:s0' \
    "$root/config/vendor_file_contexts"
check "xml gets vendor_configs_file" \
    grep -qxF '/vendor/etc/vintf/manifest/micharge-bridge\.xml u:object_r:vendor_configs_file:s0' \
    "$root/config/vendor_file_contexts"
check "runtime file_contexts labels the bridge" \
    grep -qF '/(vendor|system/vendor)/bin/hw/micharge-bridge u:object_r:hal_micharge_default_exec:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"
check "runtime file_contexts labels the rc" \
    grep -qF '/(vendor|system/vendor)/etc/init/micharge-bridge\.rc u:object_r:vendor_configs_file:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"
check "runtime file_contexts labels the xml" \
    grep -qF '/(vendor|system/vendor)/etc/vintf/manifest/micharge-bridge\.xml u:object_r:vendor_configs_file:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"
check "service_contexts registers AIDL IMiCharge/default" \
    grep -qx 'vendor.xiaomi.hardware.micharge.IMiCharge/default u:object_r:hal_micharge_service:s0' \
    "$root/vendor/etc/selinux/vendor_service_contexts"
check "CIL declares hal_micharge_service" \
    grep -qx '(type hal_micharge_service)' "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "CIL grants platform_app find on the bridge service" \
    grep -qx '(allow platform_app_32_0 hal_micharge_service (service_manager (find)))' \
    "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "CIL grants platform_app HIDL hwservice find" \
    grep -qx '(allow platform_app_32_0 hal_micharge_hwservice (hwservice_manager (find)))' \
    "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "precompiled policy removed so init compiles CIL" \
    test ! -e "$root/odm/etc/selinux/precompiled_sepolicy"
check "precompiled sha marker removed" \
    test ! -e "$root/odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"

# idempotent: a second run does not duplicate entries
python3 "$repo/scripts/micharge_bridge_fix.py" "$root" >"$work/second.out" 2>&1
check "second run reports prepared" grep -q 'already prepared' "$work/second.out"
check "service_contexts entry not duplicated" \
    test "$(grep -c 'hal_micharge_service' "$root/vendor/etc/selinux/vendor_service_contexts")" -eq 1
check "fs_config entry not duplicated" \
    test "$(grep -c '^vendor/bin/hw/micharge-bridge ' "$root/config/vendor_fs_config")" -eq 1

# repo artifacts
check "bridge binary is executable and ELF" python3 - "$repo" <<'PY'
import os, sys
p = os.path.join(sys.argv[1], "devices/marble/vendor/bin/hw/micharge-bridge")
assert os.access(p, os.X_OK)
with open(p, "rb") as f:
    assert f.read(4) == b"\x7fELF"
PY
check "rc starts /vendor/bin/hw/micharge-bridge" \
    grep -q '^service micharge-bridge /vendor/bin/hw/micharge-bridge$' \
    "$repo/devices/marble/vendor/etc/init/micharge-bridge.rc"
check "rc declares the AIDL interface" \
    grep -q '^    interface aidl vendor.xiaomi.hardware.micharge.IMiCharge/default$' \
    "$repo/devices/marble/vendor/etc/init/micharge-bridge.rc"
check "VINTF fragment version 2" \
    grep -q '^        <version>2</version>$' \
    "$repo/devices/marble/vendor/etc/vintf/manifest/micharge-bridge.xml"
check "validate workflow runs test_micharge_bridge.sh" \
    grep -q 'bash tests/test_micharge_bridge.sh' "$repo/.github/workflows/validate.yml"

exit "$fail"
