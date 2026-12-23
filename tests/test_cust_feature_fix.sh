#!/usr/bin/env bash
# Regression test for the HyperOSCustFeatureResolve SELinux fix:
# scripts/cust_feature_resolve_fix.py adds service_manager find rules only for
# domains actually declared in the policy CIL (base vendor/odm + port
# system/system_ext/product), skips unknown domains so the policy still
# compiles on a different donor, and removes stale precompiled policies from
# both the base and port trees.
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
port_domains=(mediaprovider mediaprovider_app network_stack secure_element
              cameramind_app mosey_app rkpdapp)
vendor_domains=(vendor_qti_embmssl_app vendor_wlc_app vendor_qtidataservices_app
                vendor_qcc_app vendor_qti_poweroffalarm_app vendor_timeservice_app
                vendor_location_app vendor_powermodule_app vendor_xpanprovider_app)

base="$work/b"
port="$work/p"
mkdir -p "$base/vendor/etc/selinux" "$base/odm/etc/selinux" \
         "$port/system_ext/etc/selinux" "$port/system/system/etc/selinux" \
         "$port/product/etc/selinux"
{
    printf '(type hyperos_cust_feature_resolve_service)\n'
    printf '(roletype object_r hyperos_cust_feature_resolve_service)\n'
    for d in "${port_domains[@]}"; do printf '(type %s)\n' "$d"; done
    printf '(allow untrusted_app_all hyperos_cust_feature_resolve_service (service_manager (find)))\n'
} > "$port/system_ext/etc/selinux/system_ext_sepolicy.cil"
{
    for d in "${vendor_domains[@]}"; do printf '(type %s)\n' "$d"; done
} > "$base/vendor/etc/selinux/vendor_sepolicy.cil"
printf '(type another_declared_domain)\n' \
    > "$port/product/etc/selinux/product_sepolicy.cil"
touch "$base/vendor/etc/selinux/precompiled_sepolicy" \
      "$base/vendor/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256" \
      "$base/odm/etc/selinux/precompiled_sepolicy" \
      "$base/odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256" \
      "$port/system_ext/etc/selinux/precompiled_sepolicy" \
      "$port/system/system/etc/selinux/precompiled_sepolicy"

python3 "$repo/scripts/cust_feature_resolve_fix.py" "$base" "$port" >"$work/first.out" 2>&1
check "helper succeeds" test -s "$work/first.out"

for d in "${domains[@]}"; do
    check "$d find rule added" \
        grep -qxF "(allow $d hyperos_cust_feature_resolve_service (service_manager (find)))" \
        "$port/system_ext/etc/selinux/system_ext_sepolicy.cil"
done
check "existing untrusted_app_all rule kept" \
    grep -qxF '(allow untrusted_app_all hyperos_cust_feature_resolve_service (service_manager (find)))' \
    "$port/system_ext/etc/selinux/system_ext_sepolicy.cil"
check "base vendor precompiled policy removed" \
    test ! -e "$base/vendor/etc/selinux/precompiled_sepolicy"
check "base vendor precompiled sha marker removed" \
    test ! -e "$base/vendor/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"
check "base odm precompiled policy removed" \
    test ! -e "$base/odm/etc/selinux/precompiled_sepolicy"
check "base odm precompiled sha marker removed" \
    test ! -e "$base/odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"
check "port system_ext precompiled policy removed" \
    test ! -e "$port/system_ext/etc/selinux/precompiled_sepolicy"
check "port system precompiled policy removed" \
    test ! -e "$port/system/system/etc/selinux/precompiled_sepolicy"

# idempotent: a second run adds nothing and does not duplicate rules
python3 "$repo/scripts/cust_feature_resolve_fix.py" "$base" "$port" >"$work/second.out" 2>&1
check "second run reports already prepared" grep -q 'already prepared' "$work/second.out"
check "rule count unchanged on second run" \
    test "$(grep -cF "hyperos_cust_feature_resolve_service (service_manager (find))" "$port/system_ext/etc/selinux/system_ext_sepolicy.cil")" -eq 17

# unknown domains are omitted instead of making the CIL fail to compile
base2="$work/b2"
port2="$work/p2"
mkdir -p "$base2/vendor/etc/selinux" "$base2/odm/etc/selinux" \
         "$port2/system_ext/etc/selinux" "$port2/system/system/etc/selinux"
cat > "$port2/system_ext/etc/selinux/system_ext_sepolicy.cil" <<'EOF'
(type hyperos_cust_feature_resolve_service)
(type mediaprovider)
(allow untrusted_app_all hyperos_cust_feature_resolve_service (service_manager (find)))
EOF
printf '(type vendor_wlc_app)\n' > "$base2/vendor/etc/selinux/vendor_sepolicy.cil"
python3 "$repo/scripts/cust_feature_resolve_fix.py" "$base2" "$port2" >"$work/partial.out" 2>&1
check "helper succeeds with partially declared domains" \
    grep -q 'omitted 14 domain(s) not declared in the policy' "$work/partial.out"
check "declared platform domain gets a rule" \
    grep -qxF '(allow mediaprovider hyperos_cust_feature_resolve_service (service_manager (find)))' \
    "$port2/system_ext/etc/selinux/system_ext_sepolicy.cil"
check "declared vendor domain gets a rule" \
    grep -qxF '(allow vendor_wlc_app hyperos_cust_feature_resolve_service (service_manager (find)))' \
    "$port2/system_ext/etc/selinux/system_ext_sepolicy.cil"
check "undeclared domain is omitted" \
    bash -c "! grep -q '(allow mediaprovider_app ' '$port2/system_ext/etc/selinux/system_ext_sepolicy.cil'"
check "undeclared vendor domain is omitted" \
    bash -c "! grep -q '(allow vendor_qcc_app ' '$port2/system_ext/etc/selinux/system_ext_sepolicy.cil'"
check "only declared domains added" \
    test "$(grep -cF "hyperos_cust_feature_resolve_service (service_manager (find))" "$port2/system_ext/etc/selinux/system_ext_sepolicy.cil")" -eq 3

# a policy without the service type is skipped cleanly
base3="$work/b3"
port3="$work/p3"
mkdir -p "$base3" "$port3/system_ext/etc/selinux"
printf '(type vendor_something)\n' > "$port3/system_ext/etc/selinux/system_ext_sepolicy.cil"
cp "$port3/system_ext/etc/selinux/system_ext_sepolicy.cil" "$work/plain.cil"
check "missing service type is skipped cleanly" \
    python3 "$repo/scripts/cust_feature_resolve_fix.py" "$base3" "$port3"
check "missing service type leaves policy untouched" \
    cmp -s "$work/plain.cil" "$port3/system_ext/etc/selinux/system_ext_sepolicy.cil"

# a missing system_ext policy is skipped cleanly
base4="$work/b4"
port4="$work/p4"
mkdir -p "$base4" "$port4"
check "missing system_ext policy is skipped cleanly" \
    python3 "$repo/scripts/cust_feature_resolve_fix.py" "$base4" "$port4"

check "port.sh passes both base and port roots" \
    grep -q 'cust_feature_resolve_fix.py" "$B_FS" "$P_FS"' "$repo/scripts/port.sh"

exit "$fail"
