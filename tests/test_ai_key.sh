#!/usr/bin/env bash
# Regression test for hide_ai_key (port_extras.sh).
#
# Issue #6: Settings lists an "AI button" row that is only removed when
# SettingsFeatures.SUPPORT_AI_KEY_FUNCTION is false. The flag comes from the donor
# mi_ext cust feature input_shortcut_support_ai_key (true there). marble (POCO F5) has
# no AI key. AI_KEY_FIX=auto must set it to false for marble only, keep the sibling
# cust XML files untouched, and never fail the build.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

eval "$(sed -n '/^get_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^set_prop()/,/^}/p' "$repo/scripts/port.sh")"
SCRIPT_DIR="$repo/scripts"
export SCRIPT_DIR
# shellcheck source=../scripts/port_extras.sh
source "$repo/scripts/port_extras.sh"
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
export TARGET_DEVICE=marble

make_tree() { # root
    local root=$1
    mkdir -p "$root/mi_ext/product/etc/cust_features"
    cat > "$root/mi_ext/product/etc/cust_features/device_features.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<!-- donor mi_ext cust features -->
<features>
    <bool name="input_shortcut_support_ai_key">true</bool>
    <bool name="support_something_else">true</bool>
</features>
EOF
    cat > "$root/mi_ext/product/etc/cust_features/cust_features.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<features>
    <string name="region_test">cn</string>
</features>
EOF
}

# A: marble + auto -> false, only device_features.xml touched
make_tree "$work/a"
P_FS="$work/a" AI_KEY_FIX=auto hide_ai_key >"$work/a.out" 2>&1
check "AI key set to false" \
    grep -q '<bool name="input_shortcut_support_ai_key">false</bool>' \
    "$work/a/mi_ext/product/etc/cust_features/device_features.xml"
check "other feature untouched" \
    grep -q '<bool name="support_something_else">true</bool>' \
    "$work/a/mi_ext/product/etc/cust_features/device_features.xml"
check "comment preserved" grep -q 'donor mi_ext cust features' "$work/a/mi_ext/product/etc/cust_features/device_features.xml"
check "sibling cust_features.xml untouched" \
    bash -c "! grep -q input_shortcut_support_ai_key '$work/a/mi_ext/product/etc/cust_features/cust_features.xml'"
check "log says what it changed" grep -q 'input_shortcut_support_ai_key=false' "$work/a.out"

# B: disabled -> unchanged
make_tree "$work/b"
cp "$work/b/mi_ext/product/etc/cust_features/device_features.xml" "$work/b.before"
P_FS="$work/b" AI_KEY_FIX=false hide_ai_key >"$work/b.out" 2>&1
check "disabled leaves the file alone" cmp -s "$work/b.before" "$work/b/mi_ext/product/etc/cust_features/device_features.xml"

# C: another target device -> auto does nothing
make_tree "$work/c"
cp "$work/c/mi_ext/product/etc/cust_features/device_features.xml" "$work/c.before"
P_FS="$work/c" TARGET_DEVICE=moon AI_KEY_FIX=auto hide_ai_key >"$work/c.out" 2>&1
check "other device: untouched" cmp -s "$work/c.before" "$work/c/mi_ext/product/etc/cust_features/device_features.xml"
check "other device: logged" grep -q 'only applies to marble' "$work/c.out"

# D: donor without the file -> log, no failure
mkdir -p "$work/d/mi_ext"
P_FS="$work/d" AI_KEY_FIX=auto hide_ai_key >"$work/d.out" 2>&1
check "no file: does not fail" test "$?" -eq 0
check "no file: logged" grep -q 'no cust_features/device_features.xml' "$work/d.out"

# E: already false -> stays false, no duplicate element
make_tree "$work/e"
sed -i 's/>true</>false</' "$work/e/mi_ext/product/etc/cust_features/device_features.xml"
P_FS="$work/e" AI_KEY_FIX=auto hide_ai_key >"$work/e.out" 2>&1
check "already false: value kept" \
    grep -q '<bool name="input_shortcut_support_ai_key">false</bool>' \
    "$work/e/mi_ext/product/etc/cust_features/device_features.xml"
check "already false: single element" \
    test "$(grep -c 'name="input_shortcut_support_ai_key"' "$work/e/mi_ext/product/etc/cust_features/device_features.xml")" -eq 1

# F: self-closing element has no value text -> gets a body with false
mkdir -p "$work/f/mi_ext/product/etc/cust_features"
cat > "$work/f/mi_ext/product/etc/cust_features/device_features.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<features>
    <bool name="input_shortcut_support_ai_key"/>
</features>
EOF
P_FS="$work/f" AI_KEY_FIX=auto hide_ai_key >"$work/f.out" 2>&1
check "self-closing element gets false" \
    grep -q '<bool name="input_shortcut_support_ai_key">false</bool>' \
    "$work/f/mi_ext/product/etc/cust_features/device_features.xml"
check "self-closing element logged as done" grep -q 'input_shortcut_support_ai_key=false' "$work/f.out"

# G: the name exists with another type -> helper skips, the step must warn (not ok)
mkdir -p "$work/g/mi_ext/product/etc/cust_features"
cat > "$work/g/mi_ext/product/etc/cust_features/device_features.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<features>
    <string name="input_shortcut_support_ai_key">true</string>
</features>
EOF
cp "$work/g/mi_ext/product/etc/cust_features/device_features.xml" "$work/g.before"
P_FS="$work/g" AI_KEY_FIX=auto hide_ai_key >"$work/g.out" 2>&1
check "other type: file left unchanged" cmp -s "$work/g.before" "$work/g/mi_ext/product/etc/cust_features/device_features.xml"
check "other type: reports instead of claiming success" grep -q 'still does not set input_shortcut_support_ai_key=false' "$work/g.out"
check "other type: no warning annotation" bash -c "! grep -q '^WARN' '$work/g.out'"
check "other type: no ok line for that file" bash -c "! grep -q '^OK ai key' '$work/g.out'"

exit "$fail"
