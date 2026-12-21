#!/usr/bin/env bash
# Regression test for fix_miui_idmap_policy (port_extras.sh).
#
# Android 17 libmiui_runtime.so builds zygote static idmaps for a hardcoded list of
# MIUI framework overlays with the policy public+product+signature (0x19), while
# OverlayManagerService expects public+product (0x09) for overlays re-signed with the
# port test key (signer != framework-ext-res.apk). OMS then rewrites the idmap after
# zygote, AssetManager.isUpToDate() becomes false and WebView/GMS fail with
# "Package not found: com.google.android.webview".
#
# fix_miui_idmap_policy patches the "signature" policy string in libmiui_runtime.so to
# "public" (idempotent) and force re-signs the overlays from that hardcoded list with
# the port test key, even when they already carry a valid platform v2/v3 signature.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { # test-description command...
    local d=$1; shift
    if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi
}

for t in python3 keytool java apksigner zipalign sha256sum; do
    if ! command -v "$t" >/dev/null 2>&1; then
        echo "skip: $t not available"
        exit 0
    fi
done

# Minimal APK with a valid binary AndroidManifest.xml (package + uses-sdk), enough
# for apksigner/zipalign.
gen_apk() { # file package
    python3 - "$1" "$2" <<'PY'
import struct, sys, zipfile


def strpool(strings):
    offs, data = [], b""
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


def manifest(pkg):
    strings = ["manifest", "package", pkg, "uses-sdk", "minSdkVersion", "targetSdkVersion"]
    chunks = strpool(strings)
    chunks += start(strings, "manifest", [("package", 2, 3, 2)])
    chunks += start(strings, "uses-sdk",
                    [("minSdkVersion", None, 0x10, 34),
                     ("targetSdkVersion", None, 0x10, 34)])
    return struct.pack("<HHI", 0x0003, 8, 8 + len(chunks)) + chunks


path, pkg = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(path, "w") as z:
    z.writestr("AndroidManifest.xml", manifest(pkg))
    z.writestr("resources.arsc", b"\x02\x00\x0c\x00" + b"\x00" * 100)
PY
}

has_v23() { # file -> verified with a v2 or v3 signature
    apksigner verify -v --min-sdk-version 24 "$1" 2>/dev/null \
        | grep -qE 'Verified using v(2|3) scheme .*: true'
}

cert_sha() { # file -> signer #1 SHA-256
    apksigner verify --print-certs "$1" 2>/dev/null \
        | sed -n 's/^Signer #1 certificate SHA-256 digest: //p' | head -n1
}

has_public_policy() { # fake lib -> old policy gone, padded public policy present
    python3 - "$1" <<'PY'
import sys
data = open(sys.argv[1], "rb").read()
ok = b"\x00signature\x00" not in data and b"\x00public\x00\x00\x00\x00" in data
raise SystemExit(0 if ok else 1)
PY
}

write_fake_lib() { # file [count]
    python3 - "$1" "${2:-1}" <<'PY'
import sys
path, count = sys.argv[1], int(sys.argv[2])
body = b"\x7fELF\x02\x01\x01" + b"FAKE-CODE"
body += (b"\x00signature\x00" + b"getName\x00") * count
body += bytes(range(256))
with open(path, "wb") as fh:
    fh.write(body)
PY
}

port="$work/port"
mkdir -p "$port/product/overlay" "$port/mi_ext/product/overlay" \
         "$port/system_ext/lib64" "$port/system_ext/lib" "$work/work" "$work/fixture"

gen_apk "$work/fixture/raw.apk" com.example.overlay
keytool -genkeypair -keystore "$work/old.jks" -storepass android -keypass android \
    -alias old -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=old" >/dev/null 2>&1

# platform-like v2/v3-signed copy of a hardcoded MIUI overlay: must be force re-signed
apksigner sign --ks "$work/old.jks" --ks-pass pass:android --key-pass pass:android \
    --out "$port/product/overlay/MiuiFrameworkTelephonyResOverlay.apk" \
    "$work/fixture/raw.apk" >/dev/null 2>&1
# unsigned merged overlay from apktool in mi_ext: must be signed too
cp "$work/fixture/raw.apk" "$port/mi_ext/product/overlay/MiuiFrameworkResOverlay.apk"
# unrelated v3-signed overlay: must stay byte-identical
apksigner sign --ks "$work/old.jks" --ks-pass pass:android --key-pass pass:android \
    --out "$port/product/overlay/OtherOverlay.apk" \
    "$work/fixture/raw.apk" >/dev/null 2>&1
rm -f "$port/product/overlay"/*.idsig
cp "$port/product/overlay/OtherOverlay.apk" "$work/other.before"
old_tele_cert=$(cert_sha "$port/product/overlay/MiuiFrameworkTelephonyResOverlay.apk")

write_fake_lib "$port/system_ext/lib64/libmiui_runtime.so"
write_fake_lib "$port/system_ext/lib/libmiui_runtime.so"

run_fix() { # port outfile
    local pfs=$1 out=$2
    (
        set -u
        P_FS="$pfs"; WORK="$work/work"; SCRIPT_DIR="$repo/scripts"
        warn() { echo "WARN $*" >&2; }
        ok()   { echo "OK $*"; }
        log()  { echo "LOG $*"; }
        source "$repo/scripts/port_extras.sh"
        fix_miui_idmap_policy
    ) > "$out" 2>&1
}

run_fix "$port" "$work/out1"

check "lib64: signature policy patched to public" \
    has_public_policy "$port/system_ext/lib64/libmiui_runtime.so"
check "lib32: signature policy patched to public" \
    has_public_policy "$port/system_ext/lib/libmiui_runtime.so"
check "lib64 patch is logged" \
    grep -q 'idmap: system_ext/lib64/libmiui_runtime.so policy signature -> public' "$work/out1"
check "hardcoded v3-signed MIUI overlay re-signed (cert changed)" \
    bash -c "test \"\$(apksigner verify --print-certs '$port/product/overlay/MiuiFrameworkTelephonyResOverlay.apk' 2>/dev/null | sed -n 's/^Signer #1 certificate SHA-256 digest: //p' | head -n1)\" != '$old_tele_cert'"
check "hardcoded v3-signed MIUI overlay now has v2/v3" \
    has_v23 "$port/product/overlay/MiuiFrameworkTelephonyResOverlay.apk"
check "unsigned merged MIUI overlay signed with v2/v3" \
    has_v23 "$port/mi_ext/product/overlay/MiuiFrameworkResOverlay.apk"
check "both MIUI overlays use the same test key" \
    bash -c "test \"\$(apksigner verify --print-certs '$port/product/overlay/MiuiFrameworkTelephonyResOverlay.apk' 2>/dev/null | sed -n 's/^Signer #1 certificate SHA-256 digest: //p' | head -n1)\" = \"\$(apksigner verify --print-certs '$port/mi_ext/product/overlay/MiuiFrameworkResOverlay.apk' 2>/dev/null | sed -n 's/^Signer #1 certificate SHA-256 digest: //p' | head -n1)\""
check "unrelated v3 overlay left byte-identical" \
    cmp -s "$work/other.before" "$port/product/overlay/OtherOverlay.apk"
check "no .idsig sidecars left behind" \
    bash -c "! find '$port' -name '*.idsig' -print -quit | grep -q ."
check "summary counts 2 forced overlays" \
    grep -q 'idmap: 2 MIUI framework overlay(s) re-signed' "$work/out1"

# second run: already-patched lib is left alone, forced overlays are re-signed again
h64=$(sha256sum "$port/system_ext/lib64/libmiui_runtime.so" | cut -d' ' -f1)
h32=$(sha256sum "$port/system_ext/lib/libmiui_runtime.so" | cut -d' ' -f1)
run_fix "$port" "$work/out2"
check "second run logs already patched" \
    grep -q 'idmap: system_ext/lib64/libmiui_runtime.so already patched' "$work/out2"
check "second run leaves lib64 bytes unchanged" \
    test "$h64" = "$(sha256sum "$port/system_ext/lib64/libmiui_runtime.so" | cut -d' ' -f1)"
check "second run leaves lib32 bytes unchanged" \
    test "$h32" = "$(sha256sum "$port/system_ext/lib/libmiui_runtime.so" | cut -d' ' -f1)"

# ambiguous lib (more than one policy string) -> warning, file untouched
bad="$work/bad"
mkdir -p "$bad/system_ext/lib64"
write_fake_lib "$bad/system_ext/lib64/libmiui_runtime.so" 2
cp "$bad/system_ext/lib64/libmiui_runtime.so" "$work/bad.before"
run_fix "$bad" "$work/outbad"
check "ambiguous lib left unchanged" \
    cmp -s "$work/bad.before" "$bad/system_ext/lib64/libmiui_runtime.so"
check "ambiguous lib logs warning" \
    grep -q 'WARN idmap: system_ext/lib64/libmiui_runtime.so not patched (unexpected signature=2 public=0)' "$work/outbad"

# port without libmiui_runtime / overlays -> skipped, no failure
mkdir -p "$work/empty"
run_fix "$work/empty" "$work/outempty"
check "missing lib logs skipped" \
    grep -q 'idmap: libmiui_runtime.so not in the port, skipped' "$work/outempty"
check "no overlays logs skipped" \
    grep -q 'idmap: no MIUI framework overlay from the libmiui_runtime list in the port' "$work/outempty"

exit "$fail"
