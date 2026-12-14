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
ok() { printf 'ok: %s\n' "$*"; }
log() { printf '%s\n' "$*"; }

make_tree() { # root
    local root=$1
    mkdir -p "$root/product/overlay" "$root/system/system/overlay"
    echo com.google.android.overlay.extservicesconfig \
        > "$root/product/overlay/GoogleExtServicesConfigOverlay.apk"
    echo com.google.android.overlay.modulemetadata \
        > "$root/product/overlay/ModuleMetadataGoogleOverlay.apk"
    echo com.marble.overlay.config > "$root/product/overlay/MarbleConfigOverlay.apk"
    head -c 100 /dev/zero > "$root/system/system/overlay/NotAnApk.bin" 2>/dev/null || true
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
check "run with GMS packages succeeds" test "$rc_b" = 0
check "ext.services overlay kept" test -e "$b/product/overlay/GoogleExtServicesConfigOverlay.apk"
check "modulemetadata overlay kept" test -e "$b/product/overlay/ModuleMetadataGoogleOverlay.apk"
check "keep is logged" grep -q 'GoogleExtServicesConfigOverlay kept' "$work/b.out"

# --- case C: overlay package name (not file name) identifies it
c="$work/c"; make_tree "$c"
rm -f "$c/product/overlay/GoogleExtServicesConfigOverlay.apk"
echo com.google.android.overlay.extservicesconfig > "$c/product/overlay/ExtServicesConfig.apk"
P_FS="$c" FAKE_PKGS="com.android.ext.services" \
    drop_broken_google_overlays >"$work/c.out" 2>&1
echo "--- case C"; cat "$work/c.out"
check "overlay recognized by its package name" grep -q 'ExtServicesConfig dropped' "$work/c.out"
check "unrelated overlay kept (C)" test -e "$c/product/overlay/MarbleConfigOverlay.apk"

exit "$fail"
