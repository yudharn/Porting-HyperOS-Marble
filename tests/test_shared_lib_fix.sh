#!/usr/bin/env bash
# Regression test for the Android 17 multiArch shared-library fallback (issue #2).
#
# A donor APK can declare multiArch=true and a <library> but ship only 64-bit
# libs. On the 64-32 marble target Android 17 rejects the scan, so packages that
# require that library (com.android.phone -> continuity_sdk_app) lose every
# shared library. apk_shared_libs.py must find exactly those APKs and
# shared_lib_fix must write the legacy <library> mapping for A17 donors.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

root="$work/root"
mkdir -p "$root/product/app/LyraSdkSpp" "$root/product/app/Both" \
         "$root/product/app/NoMulti" "$root/system/system"
printf 'ro.build.version.sdk=37\n' > "$root/system/system/build.prop"
mkdir -p "$root/system_ext/etc/permissions" "$root/config"
printf 'extphonelib\n' > "$root/system_ext/etc/permissions/extphonelib.xml"
printf 'system_ext/etc/permissions/extphonelib.xml 0 0 0644\n' > "$root/config/system_ext_fs_config"
# configfix.py writes file_contexts keys SELinux-escaped (the "." becomes "\.")
printf '/system_ext/etc/permissions/extphonelib\\.xml u:object_r:system_ext_file:s0\n' > "$root/config/system_ext_file_contexts"

# Minimal binary AndroidManifest.xml (AXML) + APK generator.
python3 - "$root" <<'PY'
import struct, sys, zipfile, os

def strpool(strings):
    offs = []
    data = b""
    for s in strings:
        offs.append(len(data))
        b = s.encode()
        data += bytes([len(s), len(b)]) + b + b"\x00"
    hsize = 28
    total = hsize + 4 * len(strings) + len(data)
    header = struct.pack("<HHIIIIII", 1, hsize, total, len(strings), 0, 0x100,
                         hsize + 4 * len(strings), 0)
    return header + struct.pack("<%dI" % len(strings), *offs) + data

def start(strings, name, attrs):
    idx = {s: i for i, s in enumerate(strings)}
    body = b""
    for key, raw, dtype, dval in attrs:
        body += struct.pack("<III", 0xffffffff, idx[key],
                            0xffffffff if raw is None else raw)
        body += struct.pack("<HBBI", 8, 0, dtype, dval)
    size = 16 + 20 + len(body)
    header = struct.pack("<HHIII", 0x0102, 16, size, 0, 0xffffffff)
    ext = struct.pack("<IIHHHHHH", 0xffffffff, idx[name], 20, 20, len(attrs), 0, 0, 0)
    return header + ext + body

def manifest(pkg, multi, lib):
    strings = ["manifest", "package", pkg, "application", "multiArch",
               "library", "name", lib, "true"]
    chunks = strpool(strings)
    chunks += start(strings, "manifest", [("package", 2, 3, 2)])
    chunks += start(strings, "application",
                    [("multiArch", None, 0x12, 0xffffffff if multi else 0)])
    chunks += start(strings, "library", [("name", 7, 3, 7)])
    return struct.pack("<HHI", 0x0003, 8, 8 + len(chunks)) + chunks

root = sys.argv[1]
def make(folder, pkg, multi, lib, abis):
    path = os.path.join(root, folder)
    os.makedirs(path, exist_ok=True)
    apk = os.path.join(path, os.path.basename(folder) + ".apk")
    with zipfile.ZipFile(apk, "w") as z:
        z.writestr("AndroidManifest.xml", manifest(pkg, multi, lib))
        for abi in abis:
            z.writestr("lib/%s/libx.so" % abi, b"x")

make("product/app/LyraSdkSpp", "com.xiaomi.continuity.sdkapp", True,
     "continuity_sdk_app", ["arm64-v8a"])
make("product/app/Both", "com.example.both", True, "both_lib",
     ["arm64-v8a", "armeabi-v7a"])
make("product/app/NoMulti", "com.example.nomulti", False, "nomulti_lib",
     ["arm64-v8a"])
PY

out=$(python3 "$repo/scripts/apk_shared_libs.py" "$root" --abilist "arm64-v8a,armeabi-v7a,armeabi")
printf '%s\n' "$out"
check "finds the 64-bit-only multiArch library" grep -q '^continuity_sdk_app	/product/app/LyraSdkSpp/LyraSdkSpp.apk$' <<< "$out"
check "skips a multiArch APK with both ABIs" bash -c "! grep -q both_lib <<< '$out'"
check "skips a non-multiArch APK" bash -c "! grep -q nomulti_lib <<< '$out'"
check "no finding on a 64-bit-only target" bash -c "[ -z \"$(python3 "$repo/scripts/apk_shared_libs.py" "$root" --abilist arm64-v8a)\" ]"

eval "$(sed -n '/^get_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^base_abilist()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^shared_lib_fix()/,/^}/p' "$repo/scripts/port.sh")"
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die()  { printf 'DIE %s\n' "$*" >&2; exit 1; }
# this base (xiaomi.eu OS3.0.3) only has the vendor-prefixed key, not ro.product.cpu.abilist
base_hw_prop() {
    case $1 in
        ro.vendor.product.cpu.abilist) printf 'arm64-v8a,armeabi-v7a,armeabi\n' ;;
        *) printf '\n' ;;
    esac
}
# used by the eval-ed shared_lib_fix function
# shellcheck disable=SC2034
SCRIPT_DIR="$repo/scripts"
xml="$root/system_ext/etc/permissions/hyperos-port-shared-libs.xml"

check "base_abilist falls back to ro.vendor.product.cpu.abilist" \
    test "$(base_abilist)" = 'arm64-v8a,armeabi-v7a,armeabi'
base_hw_prop() {
    case $1 in
        ro.vendor.product.cpu.abilist64) printf 'arm64-v8a\n' ;;
        ro.vendor.product.cpu.abilist32) printf 'armeabi-v7a,armeabi\n' ;;
        *) printf '\n' ;;
    esac
}
check "base_abilist combines abilist64 + abilist32" \
    test "$(base_abilist)" = 'arm64-v8a,armeabi-v7a,armeabi'
base_hw_prop() {
    case $1 in
        ro.vendor.product.cpu.abilist) printf 'arm64-v8a,armeabi-v7a,armeabi\n' ;;
        *) printf '\n' ;;
    esac
}

P_FS="$root" SHARED_LIB_FIX=auto shared_lib_fix > "$work/auto.out" 2>&1
echo "--- auto A17"; cat "$work/auto.out"
check "auto A17 writes the mapping" test -f "$xml"
check "mapping has continuity_sdk_app" grep -q 'name="continuity_sdk_app"' "$xml"
check "mapping points at the donor APK" grep -q 'file="/product/app/LyraSdkSpp/LyraSdkSpp.apk"' "$xml"
check "mapping does not include the healthy APK" bash -c "! grep -q both_lib '$xml'"
check "fs_config entry added with sibling owners/mode" grep -q '^system_ext/etc/permissions/hyperos-port-shared-libs.xml 0 0 0644$' "$root/config/system_ext_fs_config"
check "file_contexts entry added with sibling label (escaped key)" \
    grep -qF '/system_ext/etc/permissions/hyperos-port-shared-libs\.xml u:object_r:system_ext_file:s0' "$root/config/system_ext_file_contexts"
check "file_contexts keeps the sibling entry" \
    grep -qF '/system_ext/etc/permissions/extphonelib\.xml u:object_r:system_ext_file:s0' "$root/config/system_ext_file_contexts"
# a later configfix pass (the repacker goes through contextpatch) must keep the label
python3 "$repo/scripts/configfix.py" normalize "$root" system_ext > "$work/normalize.out" 2>&1 || true
check "a configfix normalize pass keeps the new label" \
    grep -qF 'hyperos-port-shared-libs\.xml u:object_r:system_ext_file:s0' "$root/config/system_ext_file_contexts"

rm -f "$xml"; printf 'ro.build.version.sdk=36\n' > "$root/system/system/build.prop"
P_FS="$root" SHARED_LIB_FIX=auto shared_lib_fix > "$work/a16.out" 2>&1
echo "--- auto A16"; cat "$work/a16.out"
check "auto A16 does not write the mapping" test ! -e "$xml"
check "auto A16 says why" grep -q 'not A17' "$work/a16.out"

P_FS="$root" SHARED_LIB_FIX=true shared_lib_fix > "$work/true.out" 2>&1
check "true applies on an older donor" test -f "$xml"

rm -f "$xml"
P_FS="$root" SHARED_LIB_FIX=false shared_lib_fix > "$work/false.out" 2>&1
check "false disables the mapping" test ! -e "$xml"

if ( P_FS="$root" SHARED_LIB_FIX=bogus shared_lib_fix ) > "$work/bogus.out" 2>&1; then
    rc=0
else
    rc=$?
fi
check "invalid SHARED_LIB_FIX fails" test "$rc" != 0

# a sibling without config entries must not be silent: the new XML would get a guessed label
rm -f "$xml"
printf 'system_ext/etc/permissions/extphonelib.xml 0 0 0644\n' > "$root/config/system_ext_fs_config"
: > "$root/config/system_ext_file_contexts"
P_FS="$root" SHARED_LIB_FIX=true shared_lib_fix > "$work/nolabel.out" 2>&1
check "warns when the sibling has no file_contexts entry" grep -q 'may get a guessed' "$work/nolabel.out"

exit "$fail"
