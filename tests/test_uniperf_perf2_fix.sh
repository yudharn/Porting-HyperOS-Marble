#!/usr/bin/env bash
# Regression test for the donor A17 AIDL perf2/uniperf/qnextgen fix:
# scripts/uniperf_perf2_fix.py labels the extracted donor files, adds the
# service contexts and vendor CIL types/rules, and removes the stale
# precompiled policy. Donor images are not needed in the repository; this test
# uses --skip-extract with a synthetic tree.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

root="$work/b"
mkdir -p "$root"

python3 - "$repo" "$root" <<'PY'
import importlib.util, os, shutil, sys
repo, root = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location(
    "uniperf_perf2_fix", os.path.join(repo, "scripts", "uniperf_perf2_fix.py"))
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

def mk(rel, data=b"x"):
    p = os.path.join(root, rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "wb") as f:
        f.write(data)

# files copied by apply_device_files() from devices/marble/vendor
for rel in ("bin/hw/run-with-libs", "etc/init/uniperf-perf2-qnextgen.rc"):
    src = os.path.join(repo, "devices", "marble", "vendor", rel)
    dst = os.path.join(root, "vendor", rel)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    shutil.copyfile(src, dst)
    os.chmod(dst, 0o755 if rel.startswith("bin/") else 0o644)

# files normally extracted from donor vendor/odm
for rel in m.VENDOR_COPY:
    mk(m.vendor_target(rel))
for rel in m.ODM_COPY:
    mk("odm" + rel)
for libdir, _ in m.PRIVATE_LIB_DIRS:
    mk(libdir + "/libdummy.so")

# base configs in the normalized (post-configfix) format
mk("config/vendor_fs_config", b"/ 0 0 0755\nvendor/lib64 0 0 0755\n")
mk("config/vendor_file_contexts", b"/ u:object_r:vendor_file:s0\n")
mk("config/odm_fs_config", b"/ 0 0 0755\n")
mk("config/odm_file_contexts", b"/ u:object_r:vendor_file:s0\n")
mk("vendor/etc/selinux/vendor_file_contexts", b"/vendor/bin/hw/vendor\\.qti\\.hardware\\.perf-hal-service u:object_r:vendor_hal_perf_default_exec:s0\n")
mk("vendor/etc/selinux/vendor_service_contexts", b"# vendor service contexts\n")
mk("vendor/etc/selinux/vendor_sepolicy.cil", b"(type vendor_hal_perf_default)\n")
mk("odm/etc/selinux/precompiled_sepolicy")
mk("odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256")
PY

if ! python3 "$repo/scripts/uniperf_perf2_fix.py" "$root" --skip-extract >"$work/first.out" 2>&1; then
    cat "$work/first.out" >&2
    exit 1
fi
check "helper succeeds" test -s "$work/first.out"

check "perf2 binary fs_config entry" \
    grep -qx 'vendor/bin/hw/vendor.qti.hardware.perf2-hal-service 0 2000 0755' "$root/config/vendor_fs_config"
check "qnextgen launcher copy created and executable" \
    test -x "$root/vendor/bin/hw/run-with-libs-qesd"
check "qnextgen binary fs_config entry" \
    grep -qx 'vendor/bin/hw/qnextgen-api-fwk-mgr 0 2000 0755' "$root/config/vendor_fs_config"
check "private library dir fs_config entry" \
    grep -qx 'vendor/qnextgen/lib64 0 0 0755' "$root/config/vendor_fs_config"
check "private library fs_config entry" \
    grep -qx 'vendor/uniperf-perf2/lib64/libdummy.so 0 0 0644' "$root/config/vendor_fs_config"
check "perf2 binary gets vendor_hal_perf_default_exec" \
    grep -qxF '/vendor/bin/hw/vendor\.qti\.hardware\.perf2-hal-service u:object_r:vendor_hal_perf_default_exec:s0' \
    "$root/config/vendor_file_contexts"
check "qnextgen binary gets vendor_hal_qesdhal_default_exec" \
    grep -qxF '/vendor/bin/hw/qnextgen-api-fwk-mgr u:object_r:vendor_hal_qesdhal_default_exec:s0' \
    "$root/config/vendor_file_contexts"
check "private library gets vendor_file" \
    grep -qxF '/vendor/qnextgen/lib64/libdummy\.so u:object_r:vendor_file:s0' \
    "$root/config/vendor_file_contexts"
check "ODM config gets vendor_configs_file" \
    grep -qxF '/odm/etc/MispeedDeviceConfig\.json u:object_r:vendor_configs_file:s0' \
    "$root/config/odm_file_contexts"
check "ODM fs_config entry added" \
    grep -qx 'odm/etc/UniperfHintMapsConfig.xml 0 0 0644' "$root/config/odm_fs_config"

check "runtime file_contexts labels qesdk data dir" \
    grep -qF '/data/vendor/qesdk(/.*)? u:object_r:vendor_data_file:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"
check "runtime file_contexts labels launcher copy" \
    grep -qF '/(vendor|system/vendor)/bin/hw/run-with-libs-qesd u:object_r:vendor_hal_qesdhal_default_exec:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"
check "service context for SnapdragonServices" \
    grep -qE '^vendor\.qti\.snapdragonServices\.ISnapdragonServices/default +u:object_r:vendor_hal_snapx_service:s0$' \
    "$root/vendor/etc/selinux/vendor_service_contexts"
check "service context for perf2" \
    grep -qE '^vendor\.qti\.hardware\.perf2\.IPerf/default +u:object_r:hal_perf2_service:s0$' \
    "$root/vendor/etc/selinux/vendor_service_contexts"
check "service context for uniperf" \
    grep -qE '^vendor\.xiaomi\.hardware\.uniperf\.IUniperf/default +u:object_r:hal_uniperf_service:s0$' \
    "$root/vendor/etc/selinux/vendor_service_contexts"
check "service context for qesdhalaidl" \
    grep -qE '^vendor\.qti\.qesdhalaidl\.IQesdhal/default +u:object_r:vendor_hal_qesdhalaidl_service:s0$' \
    "$root/vendor/etc/selinux/vendor_service_contexts"

check "CIL declares new service types" \
    grep -qxF '(type hal_uniperf_service)' "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "CIL adds new types to service_manager_type" \
    grep -qxF '(typeattributeset service_manager_type (hal_uniperf_service hal_perf2_service vendor_hal_snapx_service vendor_hal_qesdhalaidl_service))' \
    "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "CIL allows perf2 registration" \
    grep -qxF '(allow vendor_hal_perf_server hal_perf2_service (service_manager (add find)))' \
    "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "CIL allows qesdhal launcher exec" \
    grep -qxF '(allow vendor_hal_qesdhal_default vendor_hal_qesdhal_default_exec (file (execute_no_trans)))' \
    "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "CIL allows qesdhal data dir" \
    grep -qxF '(allow vendor_hal_qesdhal_default vendor_data_file (dir (search read open getattr add_name remove_name write)))' \
    "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "base qesdk-manager rc disabled" \
    grep -q 'Disabled' "$root/vendor/etc/init/qesdk-manager.rc"
check "precompiled policy removed" \
    test ! -e "$root/odm/etc/selinux/precompiled_sepolicy"
check "precompiled sha marker removed" \
    test ! -e "$root/odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"

# idempotent: a second run does not duplicate entries
python3 "$repo/scripts/uniperf_perf2_fix.py" "$root" --skip-extract >"$work/second.out" 2>&1
check "second run reports prepared" grep -q 'already prepared' "$work/second.out"
check "service contexts not duplicated" \
    test "$(grep -c 'vendor.qti.hardware.perf2.IPerf/default' "$root/vendor/etc/selinux/vendor_service_contexts")" -eq 1
check "CIL rule not duplicated" \
    test "$(grep -c 'allow vendor_hal_perf_server hal_perf2_service' "$root/vendor/etc/selinux/vendor_sepolicy.cil")" -eq 1
check "fs_config entry not duplicated" \
    test "$(grep -c '^vendor/bin/hw/qnextgen-api-fwk-mgr ' "$root/config/vendor_fs_config")" -eq 1

# missing donor images: skip cleanly and remove the staged service rc
root2="$work/c"
mkdir -p "$root2/vendor/etc/init"
printf 'service dummy\n' > "$root2/vendor/etc/init/uniperf-perf2-qnextgen.rc"
check "missing donor images skip cleanly" \
    python3 "$repo/scripts/uniperf_perf2_fix.py" "$root2" --donor-vendor "$work/nope.img" --donor-odm "$work/nope2.img"
check "skip removes staged service rc" \
    test ! -e "$root2/vendor/etc/init/uniperf-perf2-qnextgen.rc"

# repo artifacts
check "launcher binary is executable and ELF" python3 - "$repo" <<'PY'
import os, sys
p = os.path.join(sys.argv[1], "devices/marble/vendor/bin/hw/run-with-libs")
assert os.access(p, os.X_OK)
with open(p, "rb") as f:
    assert f.read(4) == b"\x7fELF"
PY
check "service rc starts all three donor services" \
    bash -c "grep -q '^service qnextgen-api-fwk-mgr ' '$repo/devices/marble/vendor/etc/init/uniperf-perf2-qnextgen.rc' && \
             grep -q '^service perf2-hal-1-0 ' '$repo/devices/marble/vendor/etc/init/uniperf-perf2-qnextgen.rc' && \
             grep -q '^service uniperf_halservice ' '$repo/devices/marble/vendor/etc/init/uniperf-perf2-qnextgen.rc'"
check "no donor binaries stored in the repository" \
    bash -c "! find '$repo/devices/marble' -type f \( -name 'vendor.qti.hardware.perf2-hal-service' -o -name 'vendor.xiaomi.hardware.uniperf-service' -o -name 'qnextgen-api-fwk-mgr' -o -name '*.so' \) | grep -q ."

exit "$fail"
