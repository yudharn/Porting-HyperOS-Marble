#!/usr/bin/env bash
# Regression test for the always-installed MIUISystemUIPlugin APK:
# HyperOS 3 donors get the bundled HyperOS 3 APK, HyperOS 4 donors get the
# bundled HyperOS 4 APK, with no workflow input/option. The selection uses only
# donor build.prop values (with an Android SDK fallback) and fails loudly when
# the donor version cannot be determined.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

APK3="$repo/prebuilts/MIUISystemUIPlugin/HyperOS3-MIUISystemUIPlugin.apk"
APK4="$repo/prebuilts/MIUISystemUIPlugin/HyperOS4-MIUISystemUIPlugin.apk"
SHA3="722e545fd2c74f7a6efb6195abe54a4abea49b5ab2f20074a7e81bb6c88b7b23"
SHA4="391ffbc9e89158fc41ebc38c4f5767ce1d3bb6c2a7b440d34988b5b0f37d3904"

check "bundled HyperOS 3 plugin APK present" test -s "$APK3"
check "bundled HyperOS 4 plugin APK present" test -s "$APK4"
check "bundled HyperOS 3 plugin is byte-identical to supplied APK" \
    test "$(sha256sum "$APK3" | cut -d' ' -f1)" = "$SHA3"
check "bundled HyperOS 4 plugin is byte-identical to supplied APK" \
    test "$(sha256sum "$APK4" | cut -d' ' -f1)" = "$SHA4"
check "bundled HyperOS 3 plugin package is miui.systemui.plugin" \
    test "$(python3 "$repo/scripts/apk_index.py" --apk "$APK3")" = "miui.systemui.plugin"
check "bundled HyperOS 4 plugin package is miui.systemui.plugin" \
    test "$(python3 "$repo/scripts/apk_index.py" --apk "$APK4")" = "miui.systemui.plugin"

# Fake APK with package miui.systemui.plugin for the post-install package check
python3 - "$work/fake_plugin.apk" <<'PY'
import struct, sys, zipfile

def spool(strings):
    data, offs = b"", []
    for s in strings:
        offs.append(len(data))
        b = s.encode()
        data += bytes([len(s), len(b)]) + b + b"\x00"
    hsize = 28
    total = hsize + 4 * len(strings) + len(data)
    head = struct.pack("<HHIIIIII", 0x0001, hsize, total, len(strings), 0, 0x100,
                       hsize + 4 * len(strings), 0)
    return head + struct.pack("<%dI" % len(strings), *offs) + data

pool = spool(["manifest", "package", "miui.systemui.plugin"])
# <manifest package="miui.systemui.plugin">
attr = struct.pack("<IIIHBBI", 0xffffffff, 1, 2, 8, 0, 3, 2)
ext = struct.pack("<IIHHHHHH", 0xffffffff, 0, 20, 20, 1, 0, 0, 0)
node = struct.pack("<II", 1, 0)
elem = struct.pack("<HHI", 0x0102, 16, 8 + len(node) + len(ext) + len(attr)) + node + ext + attr
manifest = struct.pack("<HHI", 0x0003, 8, 8 + len(pool) + len(elem)) + pool + elem
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("AndroidManifest.xml", manifest)
PY

get_prop() { [[ -f $1 ]] || return 0; grep -E "^$2=" "$1" 2>/dev/null | tail -n1 | cut -d= -f2- || true; }
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die()  { printf 'DIE %s\n' "$*" >&2; exit 1; }
SCRIPT_DIR="$repo/scripts"
export SCRIPT_DIR
# shellcheck source=../scripts/port_apps.sh
source "$repo/scripts/port_apps.sh"

make_fs() { # root
    local root=$1
    rm -rf "$root"
    mkdir -p "$root/mi_ext/etc" "$root/product/etc" "$root/system/system" "$root/system_ext/etc"
    P_FS="$root"
    WORK="$root/work"
    mkdir -p "$WORK"
}

# Selection: donor properties only, HyperOS 3 vs HyperOS 4, and SDK fallback
make_fs "$work/s1"
printf 'ro.mi.os.version.incremental=OS3.0.5.0.VMRCNXM\n' > "$work/s1/mi_ext/etc/build.prop"
check "OS3 incremental selects HyperOS 3" \
    test "$(donor_hyperos_major)" = "3|mi_ext/etc/build.prop ro.mi.os.version.incremental=OS3.0.5.0.VMRCNXM"

make_fs "$work/s2"
printf 'ro.mi.os.version.incremental=OS4.0.27.0.XFRCNXM\n' > "$work/s2/product/etc/build.prop"
check "OS4 incremental in product selects HyperOS 4" \
    test "$(donor_hyperos_major)" = "4|product/etc/build.prop ro.mi.os.version.incremental=OS4.0.27.0.XFRCNXM"

make_fs "$work/s3"
printf 'ro.mi.os.version.name=HyperOS 4.0\n' > "$work/s3/system_ext/etc/build.prop"
check "HyperOS 4 version name selects HyperOS 4" \
    test "$(donor_hyperos_major)" = "4|system_ext/etc/build.prop ro.mi.os.version.name=HyperOS 4.0"

make_fs "$work/s4"
printf 'ro.miui.ui.version.name=OS3.0\n' > "$work/s4/system/system/build.prop"
check "OS3 os version name in system selects HyperOS 3" \
    test "$(donor_hyperos_major)" = "3|system/system/build.prop ro.miui.ui.version.name=OS3.0"

make_fs "$work/s5"
printf 'ro.build.version.sdk=37\n' > "$work/s5/system/system/build.prop"
check "SDK 37 fallback selects HyperOS 4" \
    test "$(donor_hyperos_major)" = "4|system/system/build.prop ro.build.version.sdk=37 (fallback; donor OS version prop missing)"

make_fs "$work/s6"
printf 'ro.build.version.sdk=36\n' > "$work/s6/system/system/build.prop"
check "SDK 36 fallback selects HyperOS 3" \
    test "$(donor_hyperos_major)" = "3|system/system/build.prop ro.build.version.sdk=36 (fallback; donor OS version prop missing)"

make_fs "$work/s7"
check "missing version and SDK fails selection" \
    bash -c "! P_FS='$work/s7' bash -c 'get_prop(){ [[ -f \$1 ]] || return 0; grep -E \"^\$2=\" \"\$1\" 2>/dev/null | tail -n1 | cut -d= -f2- || true; }; source \"$repo/scripts/port_apps.sh\"; donor_hyperos_major'"

# Stub apps_install: record arguments and place the fake APK at the requested folder
apps_install() {
    printf 'INSTALL %s|%s|%s|%s\n' "$1" "$2" "$3" "$4"
    mkdir -p "$P_FS/$4"
    cp "$work/fake_plugin.apk" "$P_FS/$4/MIUISystemUIPlugin.apk"
}
# Stub allowlist generator: the plugin shares android.uid.system, so it needs one
apps_privapp_allowlist() {
    printf 'ALLOWLIST %s|%s|%s\n' "$1" "$2" "$3"
}

# OS3 donor -> HyperOS 3 APK, independent of APPS_FROM_URL
make_fs "$work/i3"
printf 'ro.mi.os.version.incremental=OS3.0.5.0.VMRCNXM\n' > "$work/i3/mi_ext/etc/build.prop"
APPS_FROM_URL=false systemui_plugin_install > "$work/i3.out" 2>&1
check "OS3 donor installs HyperOS 3 APK by default" \
    grep -qxF "INSTALL systemui_plugin|miui.systemui.plugin|$APK3|product/app/MIUISystemUIPlugin" "$work/i3.out"
check "OS3 donor installation logged" \
    grep -q 'MIUISystemUIPlugin: donor HyperOS 3 (mi_ext/etc/build.prop ro.mi.os.version.incremental=OS3.0.5.0.VMRCNXM) -> HyperOS3-MIUISystemUIPlugin.apk' "$work/i3.out"
check "OS3 donor success logged with installed folder" \
    grep -q 'MIUISystemUIPlugin: HyperOS 3 plugin installed at product/app/MIUISystemUIPlugin' "$work/i3.out"
check "OS3 donor generates the privileged permission allowlist" \
    grep -qxF "ALLOWLIST $APK3|miui.systemui.plugin|product/app/MIUISystemUIPlugin" "$work/i3.out"
check "plugin install ignores APPS_FROM_URL=false" \
    bash -c "! grep -q 'APPS_FROM_URL' '$work/i3.out'"

# OS4 donor -> HyperOS 4 APK
make_fs "$work/i4"
printf 'ro.mi.os.version.incremental=OS4.0.27.0.XFRCNXM\n' > "$work/i4/product/etc/build.prop"
systemui_plugin_install > "$work/i4.out" 2>&1
check "OS4 donor installs HyperOS 4 APK by default" \
    grep -qxF "INSTALL systemui_plugin|miui.systemui.plugin|$APK4|product/app/MIUISystemUIPlugin" "$work/i4.out"
check "OS4 donor installation logged" \
    grep -q 'MIUISystemUIPlugin: donor HyperOS 4 (product/etc/build.prop ro.mi.os.version.incremental=OS4.0.27.0.XFRCNXM) -> HyperOS4-MIUISystemUIPlugin.apk' "$work/i4.out"
check "OS4 donor generates the privileged permission allowlist" \
    grep -qxF "ALLOWLIST $APK4|miui.systemui.plugin|product/app/MIUISystemUIPlugin" "$work/i4.out"

# Unknown donor version -> fails loudly, no install call
make_fs "$work/i5"
if ( systemui_plugin_install ) > "$work/i5.out" 2>&1; then rc=0; else rc=$?; fi
check "unknown donor version fails the build" test "$rc" -ne 0
check "unknown donor version logs refusal" \
    grep -q 'MIUISystemUIPlugin: cannot determine donor HyperOS version.*refusing to install the wrong plugin' "$work/i5.out"
check "unknown donor version skips install" bash -c "! grep -q '^INSTALL ' '$work/i5.out'"

# Workflow: no plugin option, input cap <=25
python3 - "$repo/.github/workflows/port-hyperos.yml" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
block = text.split("  workflow_dispatch:", 1)[1].split("\npermissions:", 1)[0]
names = re.findall(r"^      ([A-Za-z0-9_-]+):\s*$", block, re.M)
assert len(names) <= 25, "workflow_dispatch inputs = %d (>25): %s" % (len(names), names)
for bad in ("systemui", "plugin", "miuiplugin"):
    assert not any(bad in n.lower() for n in names), (bad, names)
assert "inputs.systemui" not in text.lower() and "inputs.plugin" not in text.lower()
print("ok: no MIUISystemUIPlugin workflow option, %d inputs" % len(names))
PY
check "workflow has no plugin option and respects input cap" true

# port.sh calls the plugin install unconditionally and README credits the authors
check "port.sh calls systemui_plugin_install unconditionally" \
    grep -qE '^[[:space:]]+systemui_plugin_install[[:space:]]*#' "$repo/scripts/port.sh"
check "README credits @kashis_cringey_stuffs for the plugin" \
    grep -q '@kashis_cringey_stuffs' "$repo/README.md"
check "README credits Mebey for the plugin" \
    grep -q 'Mebey' "$repo/README.md"

exit "$fail"
