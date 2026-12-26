#!/usr/bin/env bash
# Regression tests for the remaining BaSO4X/marble_rom_build parity fixes:
#   - keep MGLRU (drop the perfservice SmartCache write to lru_gen/enabled)
#   - drop the duplicate swapon_all from perfservice.rc
#   - add the TurboSched property read rules (type-guarded, deduplicated),
#     drop stale precompiled policies and refresh system_ext_sepolicy_and_mapping.sha256
#   - ro.millet.netlink fallback to 31 when the marble base does not define it
#   - label the bundled libvideoservice*.so vendor libraries
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

# ------------------------------------------------------------------ fixture
make_policy_tree() { # root [mapping-name]
    local r=$1 map=${2:-202604}
    rm -rf "$r"
    mkdir -p "$r/b/vendor/etc/selinux" "$r/b/odm/etc/selinux" \
             "$r/p/system_ext/etc/selinux/mapping" \
             "$r/p/system/system/etc/selinux" \
             "$r/p/system/system/etc/init/hw" "$r/p/system_ext/etc/init"
    printf '%s\n' "$map" > "$r/b/vendor/etc/selinux/plat_sepolicy_vers.txt"
    cat > "$r/b/vendor/etc/selinux/vendor_sepolicy.cil" <<'EOF'
(type bluetooth)
(type mediaserver)
(type nfc)
(type platform_app)
(type platform_app_36)
(type priv_app)
(type priv_app_36)
(type system_app)
(type vendor_qcc_app)
(type vendor_turbosched_prop)
EOF
    cat > "$r/p/system/system/etc/selinux/system_sepolicy.cil" <<'EOF'
(type mediaprovider)
EOF
    cat > "$r/p/system_ext/etc/selinux/system_ext_sepolicy.cil" <<'EOF'
(allow bluetooth vendor_turbosched_prop (file (getattr open read map)))
(allow graphicsengine hwservicemanager_prop (file (read getattr map open)))
EOF
    printf 'mapping-%s\n' "$map" > "$r/p/system_ext/etc/selinux/mapping/$map.cil"
    touch "$r/b/vendor/etc/selinux/precompiled_sepolicy" \
          "$r/b/vendor/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256" \
          "$r/b/odm/etc/selinux/precompiled_sepolicy" \
          "$r/p/system_ext/etc/selinux/precompiled_sepolicy" \
          "$r/p/system/system/etc/selinux/precompiled_sepolicy"
    cat > "$r/p/system/system/etc/init/hw/init.rc" <<'EOF'
service vendor.foo /vendor/bin/foo
    class core

on property:persist.sys.stability.SmartCacheEnable=true
    write /sys/kernel/mm/lru_gen/enabled 0
    write /sys/kernel/mm/lru_gen/min_ttl_ms 1000
    setprop persist.sys.foo 1

# comment between blocks
on property:persist.sys.stability.SmartCacheEnable=true
    write /sys/kernel/mm/lru_gen/enabled 0

on property:other=1
    write /sys/kernel/mm/lru_gen/enabled 0
EOF
    cat > "$r/p/system_ext/etc/init/perfservice.rc" <<'EOF'
service perfservice /system/bin/foo
    class core

on property:ro.vendor.qti.per_boot_created=1
    swapon_all /vendor/etc/fstab.default
    write /proc/sys/vm/foo 1

on property:other=1
    swapon_all /vendor/etc/fstab.default
EOF
    cat > "$r/init.rc.expected" <<'EOF'
service vendor.foo /vendor/bin/foo
    class core

on property:persist.sys.stability.SmartCacheEnable=true
    write /sys/kernel/mm/lru_gen/min_ttl_ms 1000
    setprop persist.sys.foo 1

# comment between blocks
on property:persist.sys.stability.SmartCacheEnable=true

on property:other=1
    write /sys/kernel/mm/lru_gen/enabled 0
EOF
    cat > "$r/perfservice.rc.expected" <<'EOF'
service perfservice /system/bin/foo
    class core

on property:ro.vendor.qti.per_boot_created=1
    write /proc/sys/vm/foo 1

on property:other=1
    swapon_all /vendor/etc/fstab.default
EOF
}

# ------------------------------------------------------------------ parity helper
check "marble_parity_fix.py exists" test -f "$repo/scripts/marble_parity_fix.py"

a="$work/a"
make_policy_tree "$a" 202604
python3 "$repo/scripts/marble_parity_fix.py" "$a/b" "$a/p" > "$work/a.out" 2>&1
check "init.rc keeps MGLRU and only drops SmartCache write 0" \
    cmp -s "$a/init.rc.expected" "$a/p/system/system/etc/init/hw/init.rc"
check "perfservice.rc drops only per_boot swapon_all" \
    cmp -s "$a/perfservice.rc.expected" "$a/p/system_ext/etc/init/perfservice.rc"
check "helper logs the MGLRU and swapon changes" \
    bash -c "grep -q 'lru_gen' '$work/a.out' && grep -q 'swapon_all' '$work/a.out'"

se="$a/p/system_ext/etc/selinux/system_ext_sepolicy.cil"
for d in mediaprovider mediaserver nfc platform_app platform_app_36 priv_app priv_app_36 system_app vendor_qcc_app; do
    check "TurboSched rule added for $d" \
        grep -qxF "(allow $d vendor_turbosched_prop (file (getattr open read map)))" "$se"
done
check "existing TurboSched rule is not duplicated" \
    test "$(grep -cF '(allow bluetooth vendor_turbosched_prop (file (getattr open read map)))' "$se")" -eq 1
check "undeclared domain gets no TurboSched rule" \
    bash -c "! grep -q '(allow radio vendor_turbosched_prop' '$se'"
check "omitted domain is reported" grep -q 'omitted 1 TurboSched domain.*radio' "$work/a.out"
check "existing Vulkan rule kept" \
    grep -qxF '(allow graphicsengine hwservicemanager_prop (file (read getattr map open)))' "$se"
check "base vendor precompiled policy removed" \
    test ! -e "$a/b/vendor/etc/selinux/precompiled_sepolicy"
check "base odm precompiled policy removed" \
    test ! -e "$a/b/odm/etc/selinux/precompiled_sepolicy"
check "port system_ext precompiled policy removed" \
    test ! -e "$a/p/system_ext/etc/selinux/precompiled_sepolicy"
check "port system precompiled policy removed" \
    test ! -e "$a/p/system/system/etc/selinux/precompiled_sepolicy"

expected_hash=$(cat "$se" "$a/p/system_ext/etc/selinux/mapping/202604.cil" | sha256sum | cut -d' ' -f1)
check "system_ext_sepolicy_and_mapping.sha256 matches cil + mapping" \
    test "$(cat "$a/p/system_ext/etc/selinux/system_ext_sepolicy_and_mapping.sha256")" = "$expected_hash"
check "helper logs the mapping used and hash update" \
    grep -q 'mapping/202604.cil' "$work/a.out"

# idempotent
before=$(sha256sum "$a/p/system/system/etc/init/hw/init.rc" \
    "$a/p/system_ext/etc/init/perfservice.rc" "$se" \
    "$a/p/system_ext/etc/selinux/system_ext_sepolicy_and_mapping.sha256" | sha256sum)
python3 "$repo/scripts/marble_parity_fix.py" "$a/b" "$a/p" > "$work/a2.out" 2>&1
after=$(sha256sum "$a/p/system/system/etc/init/hw/init.rc" \
    "$a/p/system_ext/etc/init/perfservice.rc" "$se" \
    "$a/p/system_ext/etc/selinux/system_ext_sepolicy_and_mapping.sha256" | sha256sum)
check "second run is idempotent" test "$before" = "$after"
check "second run adds no duplicate TurboSched rule" \
    test "$(grep -cF 'vendor_turbosched_prop' "$se")" -eq 10
check "second run reports already prepared/up to date" \
    bash -c "grep -Eq 'already|up to date|nothing to remove' '$work/a2.out'"

# mapping detection: plat_sepolicy_vers picks the right file even if 202604 exists
m="$work/m"
make_policy_tree "$m" 202604
printf '202704\n' > "$m/b/vendor/etc/selinux/plat_sepolicy_vers.txt"
printf 'mapping-202704\n' > "$m/p/system_ext/etc/selinux/mapping/202704.cil"
python3 "$repo/scripts/marble_parity_fix.py" "$m/b" "$m/p" > "$work/m.out" 2>&1
mse="$m/p/system_ext/etc/selinux/system_ext_sepolicy.cil"
expected_hash=$(cat "$mse" "$m/p/system_ext/etc/selinux/mapping/202704.cil" | sha256sum | cut -d' ' -f1)
check "hash uses plat_sepolicy_vers mapping (202704), not hardcoded 202604" \
    test "$(cat "$m/p/system_ext/etc/selinux/system_ext_sepolicy_and_mapping.sha256")" = "$expected_hash"
check "log names mapping/202704.cil" grep -q 'mapping/202704.cil' "$work/m.out"

# mapping detection fallback: one mapping file, no plat_sepolicy_vers.txt
f="$work/f"
make_policy_tree "$f" 202801
rm -f "$f/b/vendor/etc/selinux/plat_sepolicy_vers.txt"
python3 "$repo/scripts/marble_parity_fix.py" "$f/b" "$f/p" > "$work/f.out" 2>&1
fse="$f/p/system_ext/etc/selinux/system_ext_sepolicy.cil"
expected_hash=$(cat "$fse" "$f/p/system_ext/etc/selinux/mapping/202801.cil" | sha256sum | cut -d' ' -f1)
check "hash falls back to the only mapping file" \
    test "$(cat "$f/p/system_ext/etc/selinux/system_ext_sepolicy_and_mapping.sha256")" = "$expected_hash"

# type guard: no vendor_turbosched_prop -> no rules, precompiled policies stay
s="$work/s"
make_policy_tree "$s" 202604
sed -i '/vendor_turbosched_prop/d' "$s/b/vendor/etc/selinux/vendor_sepolicy.cil"
printf '(allow graphicsengine hwservicemanager_prop (file (read getattr map open)))\n' \
    > "$s/p/system_ext/etc/selinux/system_ext_sepolicy.cil"
python3 "$repo/scripts/marble_parity_fix.py" "$s/b" "$s/p" > "$work/s.out" 2>&1
sse="$s/p/system_ext/etc/selinux/system_ext_sepolicy.cil"
check "missing property type: no TurboSched rules" \
    bash -c "! grep -q 'vendor_turbosched_prop' '$sse'"
check "missing property type: warning logged" \
    grep -q 'vendor_turbosched_prop not declared' "$work/s.out"
check "missing property type: precompiled policy kept" \
    test -f "$s/b/vendor/etc/selinux/precompiled_sepolicy"
expected_hash=$(cat "$sse" "$s/p/system_ext/etc/selinux/mapping/202604.cil" | sha256sum | cut -d' ' -f1)
check "missing property type: hash still refreshed" \
    test "$(cat "$s/p/system_ext/etc/selinux/system_ext_sepolicy_and_mapping.sha256")" = "$expected_hash"

# missing mapping file: warn, drop stale hash, do not fail
nm="$work/nm"
make_policy_tree "$nm" 202604
rm -rf "$nm/p/system_ext/etc/selinux/mapping"
printf 'stale\n' > "$nm/p/system_ext/etc/selinux/system_ext_sepolicy_and_mapping.sha256"
if python3 "$repo/scripts/marble_parity_fix.py" "$nm/b" "$nm/p" > "$work/nm.out" 2>&1; then
    echo "ok: missing mapping still succeeds"
else
    echo "FAIL: missing mapping still succeeds"; fail=1
fi
check "missing mapping warns" grep -q 'mapping.*not found' "$work/nm.out"
check "missing mapping drops stale sha256" \
    test ! -e "$nm/p/system_ext/etc/selinux/system_ext_sepolicy_and_mapping.sha256"

# missing rc files are skipped cleanly
nr="$work/nr"
make_policy_tree "$nr" 202604
rm -f "$nr/p/system/system/etc/init/hw/init.rc" "$nr/p/system_ext/etc/init/perfservice.rc"
if python3 "$repo/scripts/marble_parity_fix.py" "$nr/b" "$nr/p" > "$work/nr.out" 2>&1; then
    echo "ok: missing rc files are skipped cleanly"
else
    echo "FAIL: missing rc files are skipped cleanly"; fail=1
fi

# ------------------------------------------------------------------ millet fallback
eval "$(sed -n '/^get_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^set_prop()/,/^}/p' "$repo/scripts/port.sh")"
is_true() { [[ ${1,,} == true || $1 == 1 || ${1,,} == yes ]]; }
SCRIPT_DIR="$repo/scripts"
export SCRIPT_DIR
# shellcheck source=../scripts/port_extras.sh
source "$repo/scripts/port_extras.sh"
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
export TARGET_DEVICE=marble

make_millet_tree() { # root
    local r=$1
    mkdir -p "$r/base/vendor" "$r/base/odm/etc" "$r/base/product/etc" \
             "$r/port/system/system" "$r/port/system_ext/etc" \
             "$r/port/product/etc" "$r/port/mi_ext/etc"
    printf 'ro.vendor.other=1\n' > "$r/base/vendor/build.prop"
    printf 'ro.millet.netlink=99\nro.product.keep=1\n' > "$r/port/product/etc/build.prop"
    printf 'ro.millet.netlink=77\n' > "$r/port/system/system/build.prop"
    printf 'ro.millet.netlink=66\n' > "$r/port/system_ext/etc/build.prop"
    printf 'ro.millet.netlink=55\n' > "$r/port/mi_ext/etc/build.prop"
}

mi="$work/mi"
make_millet_tree "$mi"
B_FS="$mi/base" P_FS="$mi/port" MILLET_FIX=true millet_fix > "$work/mi.out" 2>&1
check "missing base netlink falls back to 31" \
    test "$(get_prop "$mi/port/product/etc/build.prop" ro.millet.netlink)" = 31
check "fallback prop written once" \
    test "$(grep -c '^ro.millet.netlink=' "$mi/port/product/etc/build.prop")" -eq 1
check "fallback keeps other product props" \
    grep -qx 'ro.product.keep=1' "$mi/port/product/etc/build.prop"
check "fallback removes donor netlink from system" \
    bash -c "! grep -q '^ro.millet.netlink=' '$mi/port/system/system/build.prop'"
check "fallback removes donor netlink from system_ext" \
    bash -c "! grep -q '^ro.millet.netlink=' '$mi/port/system_ext/etc/build.prop'"
check "fallback removes donor netlink from mi_ext" \
    bash -c "! grep -q '^ro.millet.netlink=' '$mi/port/mi_ext/etc/build.prop'"
check "fallback is logged" grep -q 'Millet: ro.millet.netlink = 31' "$work/mi.out"

mv="$work/mv"
make_millet_tree "$mv"
printf 'ro.millet.netlink=88\n' > "$mv/base/vendor/build.prop"
B_FS="$mv/base" P_FS="$mv/port" MILLET_FIX=true millet_fix > "$work/mv.out" 2>&1
check "base value (88) wins over fallback" \
    test "$(get_prop "$mv/port/product/etc/build.prop" ro.millet.netlink)" = 88
check "base value removes donor netlink from system" \
    bash -c "! grep -q '^ro.millet.netlink=' '$mv/port/system/system/build.prop'"
check "base value is logged with source" \
    bash -c "grep -q 'Millet: ro.millet.netlink = 88' '$work/mv.out' && grep -q 'vendor/build.prop' '$work/mv.out'"

moff="$work/moff"
make_millet_tree "$moff"
cp "$moff/port/product/etc/build.prop" "$work/moff.before"
B_FS="$moff/base" P_FS="$moff/port" MILLET_FIX=false millet_fix > "$work/moff.out" 2>&1
check "MILLET_FIX=false leaves props untouched" \
    cmp -s "$work/moff.before" "$moff/port/product/etc/build.prop"
check "MILLET_FIX=false is logged" grep -q 'Millet: disabled' "$work/moff.out"

# ------------------------------------------------------------------ videoservice libs
libs=(libvideoservice_utils.so libvideoserviceclientimpl_vendor.so libvideoserviceutils.so)
for n in "${libs[@]}"; do
    check "bundled vendor lib $n exists" test -s "$repo/devices/marble/vendor/lib64/$n"
done
check "bundled vendor libs are ELF files" python3 - "$repo/devices/marble/vendor/lib64" "${libs[@]}" <<'PY'
import os, sys
base = sys.argv[1]
for name in sys.argv[2:]:
    with open(os.path.join(base, name), "rb") as f:
        assert f.read(4) == b"\x7fELF", name
PY

check "vendor_lib_fix.py exists" test -f "$repo/scripts/vendor_lib_fix.py"
vdev="$work/vdev"
mkdir -p "$vdev/vendor/lib64"
printf x > "$vdev/vendor/lib64/libvideoservice_utils.so"
printf x > "$vdev/vendor/lib64/libvideoserviceclientimpl_vendor.so"
vroot="$work/vroot"
mkdir -p "$vroot/config" "$vroot/vendor/etc/selinux"
cat > "$vroot/config/vendor_fs_config" <<'EOF'
/ 0 0 0755
vendor/lib64/libvideoservice_utils.so 0 0 0644
EOF
cat > "$vroot/config/vendor_file_contexts" <<'EOF'
/ u:object_r:vendor_file:s0
/vendor/lib64/libvideoservice_utils\.so u:object_r:vendor_file:s0
EOF
cat > "$vroot/vendor/etc/selinux/vendor_file_contexts" <<'EOF'
/(vendor|system/vendor)/etc/init/foo\.rc u:object_r:vendor_configs_file:s0
EOF
python3 "$repo/scripts/vendor_lib_fix.py" "$vroot" "$vdev" > "$work/v.out" 2>&1
check "existing stock fs_config entry preserved" \
    grep -qx 'vendor/lib64/libvideoservice_utils.so 0 0 0644' "$vroot/config/vendor_fs_config"
check "existing stock file_contexts entry preserved" \
    grep -qxF '/vendor/lib64/libvideoservice_utils\.so u:object_r:vendor_file:s0' "$vroot/config/vendor_file_contexts"
check "new vendor lib gets same_process_hal_file + 0755 in fs_config" \
    grep -qx 'vendor/lib64/libvideoserviceclientimpl_vendor.so 0 0 0755' "$vroot/config/vendor_fs_config"
check "new vendor lib gets same_process_hal_file in file_contexts" \
    grep -qxF '/vendor/lib64/libvideoserviceclientimpl_vendor\.so u:object_r:same_process_hal_file:s0' "$vroot/config/vendor_file_contexts"
check "new vendor lib gets runtime vendor_file_contexts" \
    grep -qxF '/(vendor|system/vendor)/lib64/libvideoserviceclientimpl_vendor\.so u:object_r:same_process_hal_file:s0' "$vroot/vendor/etc/selinux/vendor_file_contexts"

python3 "$repo/scripts/vendor_lib_fix.py" "$vroot" "$vdev" > "$work/v2.out" 2>&1
check "vendor_lib_fix second run reports prepared" grep -q 'already prepared' "$work/v2.out"
check "vendor_lib_fix does not duplicate fs_config entries" \
    test "$(grep -c '^vendor/lib64/libvideoserviceclientimpl_vendor.so ' "$vroot/config/vendor_fs_config")" -eq 1

vreal="$work/vreal"
mkdir -p "$vreal/config" "$vreal/vendor/etc/selinux"
printf '/ 0 0 0755\n' > "$vreal/config/vendor_fs_config"
printf '/ u:object_r:vendor_file:s0\n' > "$vreal/config/vendor_file_contexts"
printf '/vendor/etc/init/foo\\.rc u:object_r:vendor_configs_file:s0\n' \
    > "$vreal/vendor/etc/selinux/vendor_file_contexts"
python3 "$repo/scripts/vendor_lib_fix.py" "$vreal" "$repo/devices/marble" > "$work/vreal.out" 2>&1
for n in "${libs[@]}"; do
    esc=${n//./\\.}
    check "real tree: $n labeled in fs_config" \
        grep -qx "vendor/lib64/$n 0 0 0755" "$vreal/config/vendor_fs_config"
    check "real tree: $n labeled in file_contexts" \
        grep -qxF "/vendor/lib64/$esc u:object_r:same_process_hal_file:s0" "$vreal/config/vendor_file_contexts"
    check "real tree: $n labeled at runtime" \
        grep -qxF "/(vendor|system/vendor)/lib64/$esc u:object_r:same_process_hal_file:s0" \
        "$vreal/vendor/etc/selinux/vendor_file_contexts"
done
check "real tree: all three libs labeled" \
    test "$(grep -c '^vendor/lib64/libvideoservice' "$vreal/config/vendor_fs_config")" -eq 3

vbad="$work/vbad"
mkdir -p "$vbad"
if python3 "$repo/scripts/vendor_lib_fix.py" "$vbad" "$vdev" > "$work/vbad.out" 2>&1; then
    echo "FAIL: vendor_lib_fix missing config should fail"; fail=1
else
    echo "ok: vendor_lib_fix missing config fails"
fi
check "vendor_lib_fix error names missing config" \
    grep -q 'vendor_fs_config missing' "$work/vbad.out"

# ------------------------------------------------------------------ wiring/docs
check "port.sh defines marble_parity_fix" grep -q '^marble_parity_fix()' "$repo/scripts/port.sh"
check "port.sh calls marble_parity_fix in main" grep -q '^    marble_parity_fix' "$repo/scripts/port.sh"
check "marble_parity_fix runs after gpu_stability_fix" bash -c "
    s=\$(grep -n '^    gpu_stability_fix' '$repo/scripts/port.sh' | head -1 | cut -d: -f1)
    p=\$(grep -n '^    marble_parity_fix' '$repo/scripts/port.sh' | head -1 | cut -d: -f1)
    test -n \"\$s\" && test -n \"\$p\" && test \"\$p\" -gt \"\$s\"
"
check "port.sh passes base and port roots to marble_parity_fix.py" \
    grep -q 'marble_parity_fix.py" "$B_FS" "$P_FS"' "$repo/scripts/port.sh"
check "port.sh defines vendor_lib_fix" grep -q '^vendor_lib_fix()' "$repo/scripts/port.sh"
check "port.sh calls vendor_lib_fix in main" grep -q '^    vendor_lib_fix' "$repo/scripts/port.sh"
check "port.sh passes device files dir to vendor_lib_fix.py" \
    grep -q 'vendor_lib_fix.py" "$B_FS" "$DEVICE_FILES_DIR"' "$repo/scripts/port.sh"
check "README documents the parity fixes and videoservice libs" \
    bash -c "grep -q 'MGLRU' '$repo/README.md' && grep -q 'swapon_all' '$repo/README.md' && grep -q 'TurboSched' '$repo/README.md' && grep -q 'ro.millet.netlink' '$repo/README.md' && grep -q 'libvideoservice' '$repo/README.md'"
check "validate workflow runs this test" \
    grep -q 'tests/test_marble_parity.sh' "$repo/.github/workflows/validate.yml"

exit "$fail"
