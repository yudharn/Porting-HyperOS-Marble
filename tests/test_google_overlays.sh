#!/usr/bin/env bash
# Regression test for drop_broken_google_overlays (port.sh).
#
# Issue #2 (A17 donor): product/overlay/GoogleExtServicesConfigOverlay.apk and
# ModuleMetadataGoogleOverlay.apk are static overlays that point framework
# config_* at com.google.android.ext.services / com.google.android.modulemetadata.
# When the donor only ships the sminus variants, system_server dies before
# zygote. The build must drop those overlays when the target package is missing
# and keep them when it is installed.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

# fake apk_index.py: the package name is the first line of the APK file, so the
# test does not need real APKs (the function only reads package names). The
# installed package list comes from FAKE_PKGS.
mkdir -p "$work/tools"
cat > "$work/tools/apk_index.py" <<'PY'
import os, sys
if len(sys.argv) == 3 and sys.argv[1] == "--apk":
    try:
        with open(sys.argv[2], encoding="utf-8", errors="replace") as f:
            print(f.readline().strip())
    except OSError:
        pass
else:
    for pkg in os.environ.get("FAKE_PKGS", "").split():
        print(pkg + "\tproduct/app/Some")
PY

eval "$(sed -n '/^drop_broken_google_overlays()/,/^}/p' "$repo/scripts/port.sh")"
# used by the eval'd function
# shellcheck disable=SC2034
SCRIPT_DIR="$work/tools"
ln -s "$repo/scripts/overlay_config_clean.py" "$work/tools/overlay_config_clean.py"
ok() { printf 'ok: %s\n' "$*"; }
log() { printf '%s\n' "$*"; }

make_tree() { # root
    local root=$1
    mkdir -p "$root/product/overlay/config" "$root/system/system/overlay"
    echo com.google.android.overlay.extservicesconfig \
        > "$root/product/overlay/GoogleExtServicesConfigOverlay.apk"
    echo com.google.android.overlay.modulemetadata \
        > "$root/product/overlay/ModuleMetadataGoogleOverlay.apk"
    echo com.marble.overlay.config > "$root/product/overlay/MarbleConfigOverlay.apk"
    head -c 100 /dev/zero > "$root/system/system/overlay/NotAnApk.bin" 2>/dev/null || true
    cat > "$root/product/overlay/config/config.xml" <<'XML'
<config>
    <merge path="merged.xml" />
    <overlay package="com.google.android.overlay.extservicesconfig" mutable="false" enabled="true" />
    <overlay package="com.google.android.overlay.modulemetadata"
             mutable="false" enabled="true" />
    <overlay package="com.marble.overlay.config" />
</config>
XML
    # the reporter's ROM kept the other entry in a <merge>d file
    cat > "$root/product/overlay/config/merged.xml" <<'XML'
<config>
    <overlay package="com.google.android.overlay.extservicesconfig" enabled="true" />
</config>
XML
}

# --- case A: donor without the Google packages -> both overlays dropped
a="$work/a"; make_tree "$a"
P_FS="$a" FAKE_PKGS="com.android.ext.services com.android.modulemetadata" \
    drop_broken_google_overlays >"$work/a.out" 2>&1
rc_a=0

# --- case B: GMS donor has both packages -> overlays kept
b="$work/b"; make_tree "$b"
P_FS="$b" FAKE_PKGS="com.google.android.ext.services com.google.android.modulemetadata" \
    drop_broken_google_overlays >"$work/b.out" 2>&1
rc_b=0

echo "--- case A"; cat "$work/a.out"
echo "--- case B"; cat "$work/b.out"

check "run without GMS packages succeeds" test "$rc_a" = 0
check "ext.services overlay dropped" test ! -e "$a/product/overlay/GoogleExtServicesConfigOverlay.apk"
check "modulemetadata overlay dropped" test ! -e "$a/product/overlay/ModuleMetadataGoogleOverlay.apk"
check "unrelated overlay kept (A)" test -e "$a/product/overlay/MarbleConfigOverlay.apk"
check "drop is logged" grep -q 'GoogleExtServicesConfigOverlay dropped' "$work/a.out"
check "reason names the missing package" grep -q 'com.google.android.ext.services is not in the ROM' "$work/a.out"
check "config entry removed (config.xml)" bash -c "! grep -q 'modulemetadata' '$a/product/overlay/config/config.xml'"
check "config entry removed (merged.xml)" bash -c "! grep -q 'extservicesconfig' '$a/product/overlay/config/merged.xml'"
check "unrelated config entry kept" grep -q 'com.marble.overlay.config' "$a/product/overlay/config/config.xml"
check "config cleanup is logged" grep -q 'overlay config:.*removed' "$work/a.out"
check "run with GMS packages succeeds" test "$rc_b" = 0
check "ext.services overlay kept" test -e "$b/product/overlay/GoogleExtServicesConfigOverlay.apk"
check "modulemetadata overlay kept" test -e "$b/product/overlay/ModuleMetadataGoogleOverlay.apk"
check "keep is logged" grep -q 'GoogleExtServicesConfigOverlay kept' "$work/b.out"
check "config entry kept with GMS" grep -q 'com.google.android.overlay.extservicesconfig' "$b/product/overlay/config/config.xml"

# --- case C: overlay package name (not file name) identifies it
c="$work/c"; make_tree "$c"
rm -f "$c/product/overlay/GoogleExtServicesConfigOverlay.apk"
echo com.google.android.overlay.extservicesconfig > "$c/product/overlay/ExtServicesConfig.apk"
P_FS="$c" FAKE_PKGS="com.android.ext.services" \
    drop_broken_google_overlays >"$work/c.out" 2>&1
echo "--- case C"; cat "$work/c.out"
check "overlay recognized by its package name" grep -q 'ExtServicesConfig dropped' "$work/c.out"
check "unrelated overlay kept (C)" test -e "$c/product/overlay/MarbleConfigOverlay.apk"
check "its config entry is removed too" bash -c "! grep -q 'extservicesconfig' '$c/product/overlay/config/config.xml'"

# --- case D: the Google package comes from an APEX -> overlay kept
d="$work/d"; make_tree "$d"
mkdir -p "$d/system/system/apex"
: > "$d/system/system/apex/com.google.android.extservices.apex"
P_FS="$d" FAKE_PKGS="com.android.ext.services com.android.modulemetadata" \
    drop_broken_google_overlays >"$work/d.out" 2>&1
echo "--- case D"; cat "$work/d.out"
check "Google ExtServices APEX keeps the overlay" test -e "$d/product/overlay/GoogleExtServicesConfigOverlay.apk"
check "APEX keep is logged" grep -q 'GoogleExtServicesConfigOverlay kept' "$work/d.out"

# --- case E: the sminus APEX must not count as the Google package
e="$work/e"; make_tree "$e"
mkdir -p "$e/system/system/apex"
: > "$e/system/system/apex/com.android.extservices.apex"
P_FS="$e" FAKE_PKGS="com.android.ext.services com.android.modulemetadata" \
    drop_broken_google_overlays >"$work/e.out" 2>&1
echo "--- case E"; cat "$work/e.out"
check "sminus APEX does not keep the Google overlay" test ! -e "$e/product/overlay/GoogleExtServicesConfigOverlay.apk"
check "sminus APEX case drops with a reason" grep -q 'com.google.android.ext.services is not in the ROM' "$work/e.out"

# --- case F: suffixed/variant APEX names (XFRMIXM ships *_tplus_compressed.apex) -> overlays kept
f="$work/f"; make_tree "$f"
mkdir -p "$f/system/system/apex"
: > "$f/system/system/apex/com.google.android.extservices_tplus_compressed.apex"
: > "$f/system/system/apex/com.google.android.modulemetadata_tplus_compressed.apex"
P_FS="$f" FAKE_PKGS="com.android.ext.services com.android.modulemetadata" \
    drop_broken_google_overlays >"$work/f.out" 2>&1
echo "--- case F"; cat "$work/f.out"
check "suffixed ExtServices APEX keeps the overlay" test -e "$f/product/overlay/GoogleExtServicesConfigOverlay.apk"
check "suffixed ModuleMetadata APEX keeps its overlay" test -e "$f/product/overlay/ModuleMetadataGoogleOverlay.apk"
check "suffixed APEX keep is logged" grep -q 'GoogleExtServicesConfigOverlay kept' "$work/f.out"
check "suffixed APEX modulemetadata keep is logged" grep -q 'ModuleMetadataGoogleOverlay kept' "$work/f.out"

exit "$fail"
