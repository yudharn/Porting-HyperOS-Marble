#!/usr/bin/env bash
# Regression test for the bundled CorePatch APK install.
#
# CorePatch (org.lsposed.corepatch) is an Xposed/libxposed module. The build
# installs it unprivileged in product/app/CorePatch, verifies the package and
# that it requests no permissions, and warns when LSPosed/libxposed is absent
# so the ROM never claims CorePatch is active without a runtime.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

APK="$repo/prebuilts/CorePatch/CorePatch.apk"
check "bundled CorePatch APK present" test -s "$APK"
check "bundled CorePatch package is org.lsposed.corepatch" \
    test "$(python3 "$repo/scripts/apk_index.py" --apk "$APK")" = "org.lsposed.corepatch"
check "bundled CorePatch requests no permissions" \
    test -z "$(python3 "$repo/scripts/apk_perms.py" "$APK")"
check "bundled CorePatch has Xposed module metadata" \
    python3 - "$APK" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    prop = z.read("META-INF/xposed/module.prop").decode()
    scope = z.read("META-INF/xposed/scope.list").decode().strip()
assert "minApiVersion=101" in prop and "targetApiVersion=101" in prop
assert scope == "system", scope
PY

SCRIPT_DIR="$repo/scripts"
export SCRIPT_DIR
# shellcheck source=../scripts/port_extras.sh
source "$repo/scripts/port_extras.sh"
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die()  { printf 'DIE %s\n' "$*"; exit 1; }

make_fs() {
    local root=$1
    rm -rf "$root"
    mkdir -p "$root/product/app" "$root/product/priv-app" "$root/system/system/framework" \
             "$root/system_ext" "$root/work"
    # shellcheck disable=SC2034  # consumed by the sourced corepatch_install()
    P_FS="$root"
    # shellcheck disable=SC2034
    WORK="$root/work"
}

# A: absent LSPosed/libxposed -> APK still installed, inactive warning (no fake activation)
make_fs "$work/a"
corepatch_install > "$work/a.out" 2>&1
dst="$work/a/product/app/CorePatch/CorePatch.apk"
check "APK installed at product/app/CorePatch/CorePatch.apk" test -s "$dst"
check "installed APK is byte-identical to bundled APK" cmp -s "$APK" "$dst"
check "installed APK mode is 0644" test "$(stat -c %a "$dst")" = "644"
check "no priv-app/allowlist side effects" bash -c "test ! -e '$work/a/product/priv-app/CorePatch' && test -z \"\$(find '$work/a/product' -name 'privapp-permissions*')\""
check "success logged as unprivileged, 0 permissions" \
    grep -q 'CorePatch: org.lsposed.corepatch -> product/app/CorePatch/CorePatch.apk (unprivileged, 0 permissions)' "$work/a.out"
check "absent runtime warns clearly and does not claim activation" \
    grep -q 'no LSPosed/libxposed runtime detected.*APK installed but inactive.*does not enable system-app install/downgrade/update without LSPosed' "$work/a.out"
check "absent runtime no runtime-detected success line" \
    bash -c "! grep -q 'CorePatch: LSPosed/libxposed runtime detected' '$work/a.out'"

# B: duplicate package copies are removed before installing
make_fs "$work/b"
mkdir -p "$work/b/product/priv-app/OldCorePatch" "$work/b/system_ext/app/OtherCorePatch"
cp "$APK" "$work/b/product/priv-app/OldCorePatch/CorePatch.apk"
cp "$APK" "$work/b/system_ext/app/OtherCorePatch/CorePatch.apk"
corepatch_install > "$work/b.out" 2>&1
check "duplicate product/priv-app copy removed" test ! -e "$work/b/product/priv-app/OldCorePatch"
check "duplicate system_ext/app copy removed" test ! -e "$work/b/system_ext/app/OtherCorePatch"
check "duplicate removal logged" grep -q 'CorePatch: duplicate copy in .* removed' "$work/b.out"
check "single installed copy remains" test -s "$work/b/product/app/CorePatch/CorePatch.apk"

# C: LSPosed/libxposed runtime detected -> no inactive warning
make_fs "$work/c"
mkdir -p "$work/c/system/system/framework"
printf 'x' > "$work/c/system/system/framework/XposedBridge.jar"
corepatch_install > "$work/c.out" 2>&1
check "runtime detection logged" \
    grep -q 'LSPosed/libxposed runtime detected (system/system/framework/XposedBridge.jar)' "$work/c.out"
check "runtime present: no inactive warning" bash -c "! grep -q 'inactive' '$work/c.out'"

# D: product partition missing -> explicit warning, no success
make_fs "$work/d"
rmdir "$work/d/product/app" "$work/d/product/priv-app" "$work/d/product"
corepatch_install > "$work/d.out" 2>&1
check "missing product partition warns skipped" grep -q 'CorePatch: product partition missing -> CorePatch skipped' "$work/d.out"
check "missing product partition no success log" bash -c "! grep -q 'CorePatch: org.lsposed.corepatch' '$work/d.out'"

# E: port.sh calls corepatch_install unconditionally, no workflow option
check "port.sh calls corepatch_install" grep -qE '^[[:space:]]+corepatch_install[[:space:]]*#' "$repo/scripts/port.sh"
python3 - "$repo/.github/workflows/port-hyperos.yml" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
block = text.split("  workflow_dispatch:", 1)[1].split("\npermissions:", 1)[0]
names = re.findall(r"^      ([A-Za-z0-9_-]+):\s*$", block, re.M)
assert len(names) <= 25, (len(names), names)
assert not any("corepatch" in n.lower() or "xposed" in n.lower() for n in names), names
print("ok: no CorePatch workflow toggle, %d inputs" % len(names))
PY
check "no CorePatch workflow option, input cap respected" true

exit "$fail"
