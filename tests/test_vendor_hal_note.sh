#!/usr/bin/env bash
# Regression test for vendor_hal_note (port.sh).
#
# Issues #3/#4: an Android 16/17 donor framework waits for AIDL
# android.hardware.ir.IConsumerIr/default and android.hardware.vibrator.IVibrator/default,
# while the marble base vendor exposes HIDL ir@1.0 and IVibrator/vibratorfeature. The
# port cannot add an AIDL instance, so the build must say the feature will not work
# instead of reporting success.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

eval "$(sed -n '/^get_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^vendor_hal_note()/,/^}/p' "$repo/scripts/port.sh")"
SCRIPT_DIR="$repo/scripts"
export SCRIPT_DIR
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }

make_tree() { # root sdk
    local root=$1 sdk=$2
    mkdir -p "$root/p/system/system" "$root/b/vendor/etc/vintf/manifest" "$root/b/odm/etc/vintf"
    printf 'ro.build.version.sdk=%s\n' "$sdk" > "$root/p/system/system/build.prop"
}

# A: A17 donor, base vendor = vibratorfeature + HIDL IR -> both warnings
make_tree "$work/a" 37
cat > "$work/a/b/vendor/etc/vintf/manifest/vendor.xiaomi.hardware.vibratorfeature.service.xml" <<'EOF'
<manifest version="1.0" type="device">
    <hal format="aidl">
        <name>android.hardware.vibrator</name>
        <fqname>IVibrator/vibratorfeature</fqname>
    </hal>
    <hal format="hidl">
        <name>android.hardware.ir</name>
        <transport>hwbinder</transport>
        <version>1.0</version>
        <interface>
            <name>IConsumerIr</name>
            <instance>default</instance>
        </interface>
    </hal>
</manifest>
EOF
P_FS="$work/a/p" B_FS="$work/a/b" vendor_hal_note >"$work/a.out" 2>&1
check "vibratorfeature-only warns about vibration" grep -q 'IVibrator/vibratorfeature' "$work/a.out"
check "warning mentions issue #4" grep -q 'issue #4' "$work/a.out"
check "HIDL-only IR warns" grep -q 'hasIrEmitter' "$work/a.out"
check "IR warning mentions issue #1" grep -q 'issue #1' "$work/a.out"

# B: vendor declares IVibrator/default -> no vibration warning
make_tree "$work/b" 37
cat > "$work/b/b/vendor/etc/vintf/manifest/vibrator.xml" <<'EOF'
<manifest version="1.0" type="device">
    <hal format="aidl">
        <name>android.hardware.vibrator</name>
        <fqname>IVibrator/default</fqname>
    </hal>
</manifest>
EOF
P_FS="$work/b/p" B_FS="$work/b/b" vendor_hal_note >"$work/b.out" 2>&1
check "default present: no vibration warning" bash -c "! grep -q 'vibration stays dead' '$work/b.out'"
check "default present: logged" grep -q 'declares IVibrator/default' "$work/b.out"

# C: Android 15 donor -> nothing (the framework there still knows the vendor layout)
make_tree "$work/c" 35
cp "$work/a/b/vendor/etc/vintf/manifest/vendor.xiaomi.hardware.vibratorfeature.service.xml" \
   "$work/c/b/vendor/etc/vintf/manifest/"
P_FS="$work/c/p" B_FS="$work/c/b" vendor_hal_note >"$work/c.out" 2>&1
check "A15 donor: no output" test ! -s "$work/c.out"

# D: no VINTF manifest in the base -> one info line
make_tree "$work/d" 37
rm -rf "$work/d/b/vendor/etc/vintf/manifest"
P_FS="$work/d/p" B_FS="$work/d/b" vendor_hal_note >"$work/d.out" 2>&1
check "no manifest: logged" grep -q 'no vendor/odm VINTF manifest' "$work/d.out"

# E: AIDL IR declared -> no IR warning
make_tree "$work/e" 37
cat > "$work/e/b/vendor/etc/vintf/manifest/ir.xml" <<'EOF'
<manifest version="1.0" type="device">
    <hal format="aidl">
        <name>android.hardware.ir</name>
        <fqname>IConsumerIr/default</fqname>
    </hal>
</manifest>
EOF
P_FS="$work/e/p" B_FS="$work/e/b" vendor_hal_note >"$work/e.out" 2>&1
check "AIDL IR present: no IR warning" bash -c "! grep -q hasIrEmitter '$work/e.out'"

# F: a compatibility matrix is not a manifest -> does not count as a declaration
make_tree "$work/f" 37
cat > "$work/f/b/vendor/etc/vintf/compatibility_matrix.device.xml" <<'EOF'
<compatibility-matrix version="1.0" type="device">
    <hal format="hidl"><name>android.hardware.ir</name><version>1.0</version></hal>
</compatibility-matrix>
EOF
P_FS="$work/f/p" B_FS="$work/f/b" vendor_hal_note >"$work/f.out" 2>&1
check "matrix-only: still reports no manifest" grep -q 'no vendor/odm VINTF manifest' "$work/f.out"

exit "$fail"
