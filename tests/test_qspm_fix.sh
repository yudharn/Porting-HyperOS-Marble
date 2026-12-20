#!/usr/bin/env bash
# Regression test for the QSPM HIDL client fix:
# scripts/qspm_fix.py adds the A17 gmscore_app domain to the base vendor's
# vendor_hal_qspmhal_client attribute so libadreno_app_profiles can reach the
# stock QSPM HIDL HAL, and removes the stale precompiled policy.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

root="$work/b"
mkdir -p "$root/vendor/etc/selinux" "$root/odm/etc/selinux"
cat > "$root/vendor/etc/selinux/vendor_sepolicy.cil" <<'EOF'
(typeattributeset vendor_hal_qspmhal_client (bluetooth_32_0 platform_app_32_0 untrusted_app_32_0))
(dontaudit gmscore_app_32_0 vendor_hal_qspmhal_hwservice (hwservice_manager (find)))
EOF
touch "$root/odm/etc/selinux/precompiled_sepolicy" \
      "$root/odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"

python3 "$repo/scripts/qspm_fix.py" "$root" >"$work/first.out" 2>&1
check "helper succeeds" test -s "$work/first.out"
check "gmscore_app_32_0 added to qspmhal HIDL client attribute" \
    grep -qxF '(typeattributeset vendor_hal_qspmhal_client (bluetooth_32_0 platform_app_32_0 untrusted_app_32_0 gmscore_app_32_0))' \
    "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "existing harmlessly kept rules untouched" \
    grep -qxF '(dontaudit gmscore_app_32_0 vendor_hal_qspmhal_hwservice (hwservice_manager (find)))' \
    "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "precompiled policy removed so init compiles CIL" \
    test ! -e "$root/odm/etc/selinux/precompiled_sepolicy"
check "precompiled sha marker removed" \
    test ! -e "$root/odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"

# idempotent: a second run does not duplicate the client entry
python3 "$repo/scripts/qspm_fix.py" "$root" >"$work/second.out" 2>&1
check "second run reports prepared" grep -q 'already prepared' "$work/second.out"
check "client entry not duplicated" \
    test "$(grep -c 'gmscore_app_32_0' "$root/vendor/etc/selinux/vendor_sepolicy.cil")" -eq 2

# a policy without the qspmhal client attribute is skipped, not broken
root2="$work/c"
mkdir -p "$root2/vendor/etc/selinux"
printf '(type vendor_hal_qspmhal_default)\n' > "$root2/vendor/etc/selinux/vendor_sepolicy.cil"
check "missing client attribute is skipped cleanly" \
    python3 "$repo/scripts/qspm_fix.py" "$root2"

exit "$fail"
