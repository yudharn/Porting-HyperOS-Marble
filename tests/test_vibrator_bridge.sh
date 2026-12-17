#!/usr/bin/env bash
# Regression test for the marble vibrator bridge (issue #4):
# scripts/vibrator_bridge_fix.py labels the vendor bridge files, adds
# IVibrator/default to the stock override VINTF fragment, adds the
# hal_vibrator_default self-call rule to vendor_sepolicy.cil and removes the
# stale precompiled policy so init compiles the CIL.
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
touch "$root/vendor/bin/hw/vendor.xiaomi.hardware.vibratorfeature.service"
touch "$root/vendor/etc/init/vendor.xiaomi.hardware.vibratorfeature.service.rc"
touch "$root/vendor/etc/vintf/manifest/vendor.xiaomi.hardware.vibratorfeature.service.xml"
cp "$repo/devices/marble/vendor/bin/hw/vibrator-bridge" "$root/vendor/bin/hw/"
cp "$repo/devices/marble/vendor/etc/init/vibrator-bridge.rc" "$root/vendor/etc/init/"
cat > "$root/vendor/etc/vintf/manifest/vendor.xiaomi.hardware.vibratorfeature.service.xml" <<'EOF'
<manifest version="1.0" type="device">
    <hal format="aidl" override="true">
        <name>android.hardware.vibrator</name>
        <fqname>IVibrator/vibratorfeature</fqname>
    </hal>
</manifest>
EOF

cat > "$root/config/vendor_fs_config" <<'EOF'
/ 0 0 0755
vendor/bin/hw/vendor.xiaomi.hardware.vibratorfeature.service 0 2000 0755
vendor/etc/init/vendor.xiaomi.hardware.vibratorfeature.service.rc 0 0 0644
vendor/etc/vintf/manifest/vendor.xiaomi.hardware.vibratorfeature.service.xml 0 0 0644
EOF
cat > "$root/config/vendor_file_contexts" <<'EOF'
/ u:object_r:vendor_file:s0
/vendor/bin/hw/vendor\.xiaomi\.hardware\.vibratorfeature\.service u:object_r:hal_vibrator_default_exec:s0
/vendor/etc/init/vendor\.xiaomi\.hardware\.vibratorfeature\.service\.rc u:object_r:vendor_configs_file:s0
/vendor/etc/vintf/manifest/vendor\.xiaomi\.hardware\.vibratorfeature\.service\.xml u:object_r:vendor_configs_file:s0
EOF
cat > "$root/vendor/etc/selinux/vendor_file_contexts" <<'EOF'
/vendor/bin/hw/vendor\.xiaomi\.hardware\.vibratorfeature\.service u:object_r:hal_vibrator_default_exec:s0
EOF
cat > "$root/vendor/etc/selinux/vendor_sepolicy.cil" <<'EOF'
(type hal_vibrator_default)
EOF
touch "$root/odm/etc/selinux/precompiled_sepolicy" \
      "$root/odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"

python3 "$repo/scripts/vibrator_bridge_fix.py" "$root" >"$work/first.out" 2>&1
check "helper succeeds" test -s "$work/first.out"
check "binary fs_config copied from vibratorfeature" \
    grep -qx 'vendor/bin/hw/vibrator-bridge 0 2000 0755' "$root/config/vendor_fs_config"
check "rc fs_config copied from vibratorfeature" \
    grep -qx 'vendor/etc/init/vibrator-bridge\.rc 0 0 0644' "$root/config/vendor_fs_config"
check "binary gets hal_vibrator_default_exec" \
    grep -qxF '/vendor/bin/hw/vibrator-bridge u:object_r:hal_vibrator_default_exec:s0' \
    "$root/config/vendor_file_contexts"
check "rc gets vendor_configs_file" \
    grep -qxF '/vendor/etc/init/vibrator-bridge\.rc u:object_r:vendor_configs_file:s0' \
    "$root/config/vendor_file_contexts"
check "stock VINTF fragment now declares IVibrator/default" \
    grep -q '<fqname>IVibrator/default</fqname>' \
    "$root/vendor/etc/vintf/manifest/vendor.xiaomi.hardware.vibratorfeature.service.xml"
check "stock VINTF fragment still declares IVibrator/vibratorfeature" \
    grep -q '<fqname>IVibrator/vibratorfeature</fqname>' \
    "$root/vendor/etc/vintf/manifest/vendor.xiaomi.hardware.vibratorfeature.service.xml"
check "no separate bridge VINTF fragment is shipped" \
    test ! -e "$repo/devices/marble/vendor/etc/vintf/manifest/vibrator-bridge.xml"
check "runtime file_contexts labels the bridge" \
    grep -qF '/(vendor|system/vendor)/bin/hw/vibrator-bridge u:object_r:hal_vibrator_default_exec:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"
check "CIL has binder call/transfer rule" \
    grep -qxF '(allow hal_vibrator_default hal_vibrator_default (binder (call transfer)))' \
    "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "CIL has fd use rule" \
    grep -qxF '(allow hal_vibrator_default hal_vibrator_default (fd (use)))' \
    "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "precompiled policy removed so init compiles CIL" \
    test ! -e "$root/odm/etc/selinux/precompiled_sepolicy"
check "precompiled sha marker removed" \
    test ! -e "$root/odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"

# idempotent: a second run does not duplicate entries
python3 "$repo/scripts/vibrator_bridge_fix.py" "$root" >"$work/second.out" 2>&1
check "second run reports prepared" grep -q 'already prepared' "$work/second.out"
check "CIL rule not duplicated" \
    test "$(grep -c 'hal_vibrator_default hal_vibrator_default' "$root/vendor/etc/selinux/vendor_sepolicy.cil")" -eq 2
check "fs_config entry not duplicated" \
    test "$(grep -c '^vendor/bin/hw/vibrator-bridge ' "$root/config/vendor_fs_config")" -eq 1
check "VINTF default fqname not duplicated" \
    test "$(grep -c '<fqname>IVibrator/default</fqname>' "$root/vendor/etc/vintf/manifest/vendor.xiaomi.hardware.vibratorfeature.service.xml")" -eq 1

# repo artifacts
check "bridge binary is executable and ELF" python3 - "$repo" <<'PY'
import os, sys
p = os.path.join(sys.argv[1], "devices/marble/vendor/bin/hw/vibrator-bridge")
assert os.access(p, os.X_OK)
with open(p, "rb") as f:
    assert f.read(4) == b"\x7fELF"
PY
check "rc starts /vendor/bin/hw/vibrator-bridge" \
    grep -q '^service vibrator-bridge /vendor/bin/hw/vibrator-bridge$' \
    "$repo/devices/marble/vendor/etc/init/vibrator-bridge.rc"
check "rc does not restart-kill the stock HAL" \
    bash -c "! grep -q 'restart vibratorfeature-hal-service' '$repo/devices/marble/vendor/etc/init/vibrator-bridge.rc'"

exit "$fail"
