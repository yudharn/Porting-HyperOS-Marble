#!/usr/bin/env bash
# Regression test for the HyperOSCustFeatureResolve SELinux fix:
# scripts/cust_feature_resolve_fix.py adds service_manager find rules for the
# platform/vendor domains that hit "denied { find }" and removes stale
# precompiled policies so init compiles the updated system_ext CIL.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

domains=(
    mediaprovider
    mediaprovider_app
    network_stack
    secure_element
    cameramind_app
    mosey_app
    rkpdapp
    vendor_qti_embmssl_app
    vendor_wlc_app
    vendor_qtidataservices_app
    vendor_qcc_app
    vendor_qti_poweroffalarm_app
    vendor_timeservice_app
    vendor_location_app
    vendor_powermodule_app
    vendor_xpanprovider_app
)

root="$work/b"
mkdir -p "$root/system_ext/etc/selinux" "$root/vendor/etc/selinux" "$root/odm/etc/selinux"
cat > "$root/system_ext/etc/selinux/system_ext_sepolicy.cil" <<'EOF'
(type hyperos_cust_feature_resolve_service)
(roletype object_r hyperos_cust_feature_resolve_service)
(allow untrusted_app_all hyperos_cust_feature_resolve_service (service_manager (find)))
EOF
touch "$root/vendor/etc/selinux/precompiled_sepolicy" \
      "$root/vendor/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256" \
      "$root/odm/etc/selinux/precompiled_sepolicy" \
      "$root/odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"

python3 "$repo/scripts/cust_feature_resolve_fix.py" "$root" >"$work/first.out" 2>&1
check "helper succeeds" test -s "$work/first.out"

for d in "${domains[@]}"; do
    check "$d find rule added" \
        grep -qxF "(allow $d hyperos_cust_feature_resolve_service (service_manager (find)))" \
        "$root/system_ext/etc/selinux/system_ext_sepolicy.cil"
done
check "existing untrusted_app_all rule kept" \
    grep -qxF '(allow untrusted_app_all hyperos_cust_feature_resolve_service (service_manager (find)))' \
    "$root/system_ext/etc/selinux/system_ext_sepolicy.cil"
check "vendor precompiled policy removed" \
    test ! -e "$root/vendor/etc/selinux/precompiled_sepolicy"
check "vendor precompiled sha marker removed" \
    test ! -e "$root/vendor/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"
check "odm precompiled policy removed" \
    test ! -e "$root/odm/etc/selinux/precompiled_sepolicy"
check "odm precompiled sha marker removed" \
    test ! -e "$root/odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"

# idempotent: a second run adds nothing and does not duplicate rules
python3 "$repo/scripts/cust_feature_resolve_fix.py" "$root" >"$work/second.out" 2>&1
check "second run reports already prepared" grep -q 'already prepared' "$work/second.out"
check "rule count unchanged on second run" \
    test "$(grep -cF "hyperos_cust_feature_resolve_service (service_manager (find))" "$root/system_ext/etc/selinux/system_ext_sepolicy.cil")" -eq 17

# a policy without the service type is skipped cleanly
root2="$work/c"
mkdir -p "$root2/system_ext/etc/selinux"
printf '(type vendor_something)\n' > "$root2/system_ext/etc/selinux/system_ext_sepolicy.cil"
cp "$root2/system_ext/etc/selinux/system_ext_sepolicy.cil" "$work/plain.cil"
check "missing service type is skipped cleanly" \
    python3 "$repo/scripts/cust_feature_resolve_fix.py" "$root2"
check "missing service type leaves policy untouched" \
    cmp -s "$work/plain.cil" "$root2/system_ext/etc/selinux/system_ext_sepolicy.cil"

# a missing system_ext policy is skipped cleanly
root3="$work/d"
mkdir -p "$root3"
check "missing system_ext policy is skipped cleanly" \
    python3 "$repo/scripts/cust_feature_resolve_fix.py" "$root3"

exit "$fail"
