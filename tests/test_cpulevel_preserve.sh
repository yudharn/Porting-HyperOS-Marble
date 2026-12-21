#!/usr/bin/env bash
# Regression test: persist.sys.computility.cpulevel and .gpulevel must always
# keep the donor values. prop_merge.py must not copy base product values over
# them (or add them when the donor has none), and props_effective() in port.sh
# must not drop donor partition lines for those keys.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

# --- prop_merge: donor 6 stays 6, base key only in base is not added
cat > "$work/base.prop" <<'P'
ro.product.test=base
persist.sys.computility.cpulevel=4
persist.sys.computility.gpulevel=4
P
cat > "$work/port.prop" <<'P'
ro.product.test=donor
persist.sys.computility.cpulevel=6
persist.sys.computility.gpulevel=6
P
python3 "$repo/scripts/prop_merge.py" "$work/base.prop" "$work/port.prop" > "$work/merge.out"
check "prop_merge still merges ordinary device props" \
    grep -qx 'ro.product.test=base' "$work/port.prop"
check "prop_merge keeps donor cpulevel 6" \
    grep -qx 'persist.sys.computility.cpulevel=6' "$work/port.prop"
check "prop_merge keeps donor gpulevel 6" \
    grep -qx 'persist.sys.computility.gpulevel=6' "$work/port.prop"
check "prop_merge does not duplicate cpulevel" \
    test "$(grep -c '^persist.sys.computility.cpulevel=' "$work/port.prop")" -eq 1
check "prop_merge log reports the change only for ordinary props" \
    bash -c "grep -q 'ro.product.test' '$work/merge.out' && ! grep -q 'computility' '$work/merge.out'"

cat > "$work/base2.prop" <<'P'
persist.sys.computility.cpulevel=4
persist.sys.computility.gpulevel=4
P
printf 'ro.product.test=donor\n' > "$work/port2.prop"
python3 "$repo/scripts/prop_merge.py" "$work/base2.prop" "$work/port2.prop" > "$work/merge2.out"
check "prop_merge does not add base cpulevel when donor has none" \
    bash -c "! grep -q '^persist.sys.computility.cpulevel=' '$work/port2.prop'"
check "prop_merge does not add base gpulevel when donor has none" \
    bash -c "! grep -q '^persist.sys.computility.gpulevel=' '$work/port2.prop'"

# --- props_effective: preserve protected keys from donor product/mi_ext while
#     still dropping ordinary donor overrides of base vendor/odm props
eval "$(sed -n '/^get_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^set_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^is_donor_preserved_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^props_effective()/,/^}/p' "$repo/scripts/port.sh")"
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die()  { printf 'DIE %s\n' "$*" >&2; exit 1; }
# shellcheck disable=SC2034  # used by the eval'd props_effective
PROPS_HW_FIXED="ro.product.board ro.board.platform ro.vndk.version"
PROPS_DONOR_PRESERVED=${PROPS_DONOR_PRESERVED:-"persist.sys.computility.cpulevel persist.sys.computility.gpulevel"}
# shellcheck disable=SC2034  # used by the eval'd props_effective
TARGET_DEVICE=marble
# shellcheck disable=SC2034  # used by the eval'd props_effective
SCRIPT_DIR="$repo/scripts"
WORK="$work/effective"
mkdir -p "$WORK"
B_FS="$work/base_fs"
P_FS="$work/port_fs"
mkdir -p "$B_FS/vendor" "$B_FS/odm/etc" "$B_FS/product/etc" \
         "$P_FS/system/system" "$P_FS/system_ext/etc" "$P_FS/product/etc" "$P_FS/mi_ext/etc"
cat > "$B_FS/vendor/build.prop" <<'P'
ro.vendor.build.fingerprint=base
persist.sys.computility.cpulevel=4
persist.sys.computility.gpulevel=4
aaudio.mmap_policy=base-vendor
P
cat > "$B_FS/odm/etc/build.prop" <<'P'
ro.odm.build.fingerprint=base
P
cat > "$B_FS/product/etc/build.prop" <<'P'
ro.product.product.device=marble
P
: > "$P_FS/system/system/build.prop"
: > "$P_FS/system_ext/etc/build.prop"
cat > "$P_FS/product/etc/build.prop" <<'P'
ro.product.product.device=donor
ro.vendor.build.fingerprint=donor
persist.sys.computility.cpulevel=6
persist.sys.computility.gpulevel=6
aaudio.mmap_policy=donor-product
P
cat > "$P_FS/mi_ext/etc/build.prop" <<'P'
persist.sys.computility.cpulevel=6
persist.sys.computility.gpulevel=6
P
props_effective > "$work/effective.out" 2>&1 || true
check "props_effective preserves donor cpulevel in product" \
    grep -qx 'persist.sys.computility.cpulevel=6' "$P_FS/product/etc/build.prop"
check "props_effective preserves donor gpulevel in mi_ext" \
    grep -qx 'persist.sys.computility.gpulevel=6' "$P_FS/mi_ext/etc/build.prop"
check "props_effective still drops ordinary donor override of base vendor prop" \
    bash -c "! grep -q '^aaudio.mmap_policy=' '$P_FS/product/etc/build.prop'"
check "props_effective still drops donor vendor fingerprint override" \
    bash -c "! grep -q '^ro.vendor.build.fingerprint=' '$P_FS/product/etc/build.prop'"

# Also test separate donor values: cpulevel from product, gpulevel from mi_ext,
# and base vendor/odm values never replacing them in the donor files.
cat > "$P_FS/product/etc/build.prop" <<'P'
persist.sys.computility.cpulevel=7
aaudio.mmap_policy=donor-product
P
cat > "$P_FS/mi_ext/etc/build.prop" <<'P'
persist.sys.computility.gpulevel=8
P
props_effective > "$work/effective2.out" 2>&1 || true
check "props_effective keeps donor cpulevel=7" \
    grep -qx 'persist.sys.computility.cpulevel=7' "$P_FS/product/etc/build.prop"
check "props_effective keeps donor gpulevel=8" \
    grep -qx 'persist.sys.computility.gpulevel=8' "$P_FS/mi_ext/etc/build.prop"

# The build log must show the final values, otherwise "no line" is indistinguishable
# from "not applied".
check "prop_effective log shows donor cpulevel=7" \
    grep -qE '^KEY +persist\.sys\.computility\.cpulevel +7 ' "$WORK/prop_effective.log"
check "prop_effective log shows donor gpulevel=8" \
    grep -qE '^KEY +persist\.sys\.computility\.gpulevel +8 ' "$WORK/prop_effective.log"
check "build log prints the cpulevel/gpulevel lines" \
    bash -c "grep -q 'persist.sys.computility.cpulevel' '$work/effective2.out' && grep -q 'persist.sys.computility.gpulevel' '$work/effective2.out'"

# --- no other port.sh processing step writes these keys over the donor
check "port.sh does not set cpulevel/gpulevel anywhere" \
    bash -c "! grep -nE 'set_prop.*(cpulevel|gpulevel)|sed.*(cpulevel|gpulevel)' '$repo/scripts/port.sh' '$repo/scripts/port_extras.sh'"

exit "$fail"
