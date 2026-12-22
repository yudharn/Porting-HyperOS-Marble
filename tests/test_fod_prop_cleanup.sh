#!/usr/bin/env bash
# Regression test for the donor fingerprint-on-display prop cleanup:
# scripts/fod_prop_cleanup.py strips the BaSO4X FOD keys from the ported
# donor build.props (system/system, system_ext, product, mi_ext) so marble's
# stock vendor fingerprint settings are used instead of the donor coordinates
# and FOD flags.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

root="$work/root"
mkdir -p "$root/system/system" "$root/system_ext/etc" "$root/product/etc" "$root/mi_ext/etc" \
         "$root/vendor" "$root/odm/etc"
cat > "$root/system/system/build.prop" <<'EOF'
# donor system props
ro.build.version.sdk=37
ro.hardware.fp.fod=true
ro.hardware.fp.fod.c=true
ro.hardware.fp.fod.touch.ctl.version=2.0
ro.hardware.fp.tddi=true
ro.hardware.fp.other=keep
# ro.hardware.fp.fod=true (comment kept)
EOF
cat > "$root/system_ext/etc/build.prop" <<'EOF'
ro.product.first_api_level=36
persist.vendor.sys.fp.fod.location.X_Y=486,1741
persist.vendor.sys.fp.fod.size.width_height=149,149
EOF
cat > "$root/product/etc/build.prop" <<'EOF'
ro.product.marketname=Donor
persist.vendor.sys.fp.fod.us.target=477,1725,643,1907
persist.vendor.sys.fp.fod.slide=true
EOF
cat > "$root/mi_ext/etc/build.prop" <<'EOF'
ro.mi.os.version.name=OS4
ro.hardware.fp.fod=true
EOF
cat > "$root/vendor/build.prop" <<'EOF'
ro.hardware.fp.fod=true
EOF
cat > "$root/odm/etc/build.prop" <<'EOF'
ro.hardware.fp.fod=true
EOF

cp "$root/vendor/build.prop" "$work/vendor.before"
cp "$root/odm/etc/build.prop" "$work/odm.before"

python3 "$repo/scripts/fod_prop_cleanup.py" "$root" > "$work/first.out" 2>&1

for key in ro.hardware.fp.fod ro.hardware.fp.fod.c \
           ro.hardware.fp.fod.touch.ctl.version ro.hardware.fp.tddi \
           persist.vendor.sys.fp.fod.location.X_Y persist.vendor.sys.fp.fod.size.width_height \
           persist.vendor.sys.fp.fod.us.target persist.vendor.sys.fp.fod.slide; do
    check "FOD key removed from donor build.props: $key" \
        bash -c "! grep -qE '^${key//./\\.}=' '$root'/system/system/build.prop '$root'/system_ext/etc/build.prop '$root'/product/etc/build.prop '$root'/mi_ext/etc/build.prop"
done
check "unrelated system prop kept" grep -qx 'ro.build.version.sdk=37' "$root/system/system/build.prop"
check "similar hardware key kept" grep -qx 'ro.hardware.fp.other=keep' "$root/system/system/build.prop"
check "commented FOD key kept" grep -qx '# ro.hardware.fp.fod=true (comment kept)' "$root/system/system/build.prop"
check "unrelated system_ext prop kept" grep -qx 'ro.product.first_api_level=36' "$root/system_ext/etc/build.prop"
check "unrelated product prop kept" grep -qx 'ro.product.marketname=Donor' "$root/product/etc/build.prop"
check "unrelated mi_ext prop kept" grep -qx 'ro.mi.os.version.name=OS4' "$root/mi_ext/etc/build.prop"
check "removal is logged" grep -q 'fod-prop: removed ro.hardware.fp.fod from system/system/build.prop' "$work/first.out"
check "summary counts 9 removals" grep -q 'fod-prop: removed 9 donor FOD prop(s)' "$work/first.out"
check "base vendor build.prop untouched" cmp -s "$work/vendor.before" "$root/vendor/build.prop"
check "base odm build.prop untouched" cmp -s "$work/odm.before" "$root/odm/etc/build.prop"

# Idempotent second run
cp "$root/system/system/build.prop" "$work/system.after"
python3 "$repo/scripts/fod_prop_cleanup.py" "$root" > "$work/second.out" 2>&1
check "second run reports nothing to remove" grep -q 'no donor FOD properties to remove' "$work/second.out"
check "second run leaves build.prop unchanged" cmp -s "$work/system.after" "$root/system/system/build.prop"

# Missing build.props are fine
mkdir -p "$root/empty"
check "missing donor build.props skipped cleanly" \
    python3 "$repo/scripts/fod_prop_cleanup.py" "$root/empty"

# port.sh wiring: helper function cleans $P_FS and logs its output
eval "$(sed -n '/^fod_prop_cleanup()/,/^}/p' "$repo/scripts/port.sh")"
fnroot="$work/fn"
mkdir -p "$fnroot/system/system" "$fnroot/product/etc" "$work/fnwork"
printf 'ro.hardware.fp.fod=true\nro.hardware.fp.tddi=true\n' > "$fnroot/system/system/build.prop"
printf 'persist.vendor.sys.fp.fod.slide=true\n' > "$fnroot/product/etc/build.prop"
(
    # shellcheck disable=SC2034  # used by the eval'd port.sh function
    P_FS="$fnroot"
    # shellcheck disable=SC2034
    WORK="$work/fnwork"
    # shellcheck disable=SC2034
    SCRIPT_DIR="$repo/scripts"
    log() { echo "LOG $*"; }
    ok() { echo "OK $*"; }
    warn() { echo "WARN $*"; }
    die() { echo "DIE $*"; exit 1; }
    fod_prop_cleanup
) > "$work/fn.out" 2>&1
check "port.sh fod_prop_cleanup removes donor keys" test ! -s "$fnroot/product/etc/build.prop"
check "port.sh fod_prop_cleanup logs cleanup" grep -q 'LOG fod-prop: removed 3 donor FOD prop(s)' "$work/fn.out"
check "port.sh fod_prop_cleanup reports ok" grep -q 'OK fod-prop:' "$work/fn.out"
check "port.sh invokes fod_prop_cleanup in main" \
    grep -q '^    fod_prop_cleanup' "$repo/scripts/port.sh"

exit "$fail"
