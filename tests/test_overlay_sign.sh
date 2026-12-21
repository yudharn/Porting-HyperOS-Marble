#!/usr/bin/env bash
# Regression test for fix_rro_signatures (port_extras.sh).
#
# Issue #5: Android 16/17 PackageManager rejects static overlays that are
# unsigned or carry only a v1 signature ("No APK Signature Scheme v2 signature").
# The base A15 marble MiuiFrameworkResOverlay.apk is v1-only and the donor's
# mi_ext/product/overlay/AICoreConfigOverlay-release-unsigned.apk is unsigned.
# Preinstalled system/product overlays may use the port test key (only
# non-preloaded overlays are checked against the target certificate), so
# fix_rro_signatures re-signs the overlays without an APK Signing Block and
# leaves already v2/v3-signed overlays untouched.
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

port="$work/port"
mkdir -p "$port/product/overlay" "$port/mi_ext/product/overlay" "$work/work" "$work/fixture"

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

gen_apk "$work/fixture/raw_v1.apk" com.example.v1
gen_apk "$work/fixture/raw_donor.apk" com.example.donor
gen_apk "$work/fixture/raw_unsigned.apk" com.example.unsigned

keytool -genkeypair -keystore "$work/old.jks" -storepass android -keypass android \
    -alias old -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=old" >/dev/null 2>&1

# Product overlay from the A15 base: v1-only (no APK Signing Block)
apksigner sign --ks "$work/old.jks" --ks-pass pass:android --key-pass pass:android \
    --min-sdk-version 21 --v1-signing-enabled true --v2-signing-enabled false \
    --v3-signing-enabled false --out "$port/product/overlay/BaseV1Overlay.apk" \
    "$work/fixture/raw_v1.apk" >/dev/null 2>&1
# Donor overlay: already v2/v3 signed
apksigner sign --ks "$work/old.jks" --ks-pass pass:android --key-pass pass:android \
    --out "$port/product/overlay/DonorV3Overlay.apk" \
    "$work/fixture/raw_donor.apk" >/dev/null 2>&1
# The fixture signing also writes v4 .idsig sidecars; keep the port clean here.
rm -f "$port/product/overlay/BaseV1Overlay.apk.idsig" \
      "$port/product/overlay/DonorV3Overlay.apk.idsig"
# Donor mi_ext overlay: shipped unsigned
cp "$work/fixture/raw_unsigned.apk" \
    "$port/mi_ext/product/overlay/AICoreConfigOverlay-release-unsigned.apk"
printf 'not an apk\n' > "$port/product/overlay/notes.txt"
# stale v4 sidecar from an earlier signing run must be removed too
printf 'stale idsig\n' > "$port/product/overlay/StaleOverlay.apk.idsig"

cp "$port/product/overlay/DonorV3Overlay.apk" "$work/donor.before"

run_fix() { # port outfile
    local pfs=$1 out=$2
    (
        set -u
        P_FS="$pfs"; WORK="$work/work"; SCRIPT_DIR="$repo/scripts"
        warn() { echo "WARN $*" >&2; }
        ok()   { echo "OK $*"; }
        log()  { echo "LOG $*"; }
        source "$repo/scripts/port_extras.sh"
        fix_rro_signatures
    ) > "$out" 2>&1
}

has_v23() { # file -> verified with a v2 or v3 signature
    apksigner verify -v --min-sdk-version 24 "$1" 2>/dev/null \
        | grep -qE 'Verified using v(2|3) scheme .*: true'
}

run_fix "$port" "$work/out1"

check "v1-only product overlay re-signed with v2/v3" \
    has_v23 "$port/product/overlay/BaseV1Overlay.apk"
check "unsigned mi_ext overlay re-signed with v2/v3" \
    has_v23 "$port/mi_ext/product/overlay/AICoreConfigOverlay-release-unsigned.apk"
check "already v3-signed donor overlay left untouched" \
    cmp -s "$work/donor.before" "$port/product/overlay/DonorV3Overlay.apk"
check "non-APK file left untouched" grep -qx 'not an apk' "$port/product/overlay/notes.txt"
check "log names the v1-only overlay" \
    grep -q 'overlay sign: product/overlay/BaseV1Overlay.apk has no v2/v3 signature' "$work/out1"
check "log names the unsigned overlay" \
    grep -q 'overlay sign: mi_ext/product/overlay/AICoreConfigOverlay-release-unsigned.apk has no v2/v3 signature' "$work/out1"
check "already signed overlay not touched or logged" \
    bash -c "! grep -q 'DonorV3Overlay' '$work/out1'"
check "stale .idsig sidecar removed" \
    test ! -e "$port/product/overlay/StaleOverlay.apk.idsig"
check "sidecar removal is logged" \
    grep -q 'overlay sign: removed sidecar product/overlay/StaleOverlay.apk.idsig' "$work/out1"
check "signing leaves no .idsig sidecars anywhere" \
    bash -c "! find '$port' -name '*.idsig' -print -quit | grep -q ."
check "summary counts 2 of 3 overlays re-signed" \
    grep -q 'overlay sign: 2/3 static overlay(s) re-signed' "$work/out1"

# second run: everything now has a signature -> nothing is re-signed
b1=$(sha256sum "$port/product/overlay/BaseV1Overlay.apk" | cut -d' ' -f1)
b2=$(sha256sum "$port/mi_ext/product/overlay/AICoreConfigOverlay-release-unsigned.apk" | cut -d' ' -f1)
run_fix "$port" "$work/out2"
check "second run re-signs nothing" \
    grep -q 'overlay sign: all 3 static overlay(s) already have v2/v3 signatures' "$work/out2"
check "second run leaves the signed overlays unchanged" \
    test "$b1" = "$(sha256sum "$port/product/overlay/BaseV1Overlay.apk" | cut -d' ' -f1)"
check "second run leaves the unsigned overlay file unchanged" \
    test "$b2" = "$(sha256sum "$port/mi_ext/product/overlay/AICoreConfigOverlay-release-unsigned.apk" | cut -d' ' -f1)"

# port tree without any overlay directories -> no failure
mkdir -p "$work/empty"
run_fix "$work/empty" "$work/out3"
check "no overlay directories: no failure" \
    grep -q 'overlay sign: all 0 static overlay(s) already have v2/v3 signatures' "$work/out3"

exit "$fail"
