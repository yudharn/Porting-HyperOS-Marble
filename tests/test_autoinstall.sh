#!/usr/bin/env bash
# Regression test for drop_autoinstall_packages (port_extras.sh).
#
# Play Auto Install (PAI/VPA): the donor product ships PlayAutoInstallStubApp
# (package android.autoinstalls.config.Xiaomi.model). Play Store replaces it during
# setup with a config APK whose requiredPreload apps (Files, Google Pay, Find My
# Device, ...) are then installed even if the PAI wizard screen is hidden via
# setupwizard.feature.show_pai_screen_in_main_flow=0. drop_autoinstall_packages
# removes every android.autoinstalls.config.* package folder and any leftover
# PlayAutoInstallStubApp folder from the port.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

if ! command -v python3 >/dev/null 2>&1; then
    echo "skip: python3 not available"
    exit 0
fi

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
PY
}

make_dir_apk() { # dir package
    mkdir -p "$1"
    gen_apk "$1/$(basename "$1").apk" "$2"
}

port="$work/port"
mkdir -p "$work/work"
make_dir_apk "$port/product/app/PlayAutoInstallStubApp" android.autoinstalls.config.Xiaomi.model
make_dir_apk "$port/system/app/OtherAutoInstall" android.autoinstalls.config.Other
make_dir_apk "$port/product/app/KeepApp" com.example.keep
make_dir_apk "$port/product/priv-app/KeepPriv" com.example.priv
mkdir -p "$port/system_ext/app/PlayAutoInstallStubApp"
printf 'not an apk\n' > "$port/system_ext/app/PlayAutoInstallStubApp/PlayAutoInstallStubApp.apk"

run_fix() { # port outfile
    local pfs=$1 out=$2
    (
        set -u
        P_FS="$pfs"; WORK="$work/work"; SCRIPT_DIR="$repo/scripts"
        warn() { echo "WARN $*" >&2; }
        ok()   { echo "OK $*"; }
        log()  { echo "LOG $*"; }
        source "$repo/scripts/port_extras.sh"
        drop_autoinstall_packages
    ) > "$out" 2>&1
}

run_fix "$port" "$work/out1"

check "PlayAutoInstallStubApp package folder removed" \
    test ! -e "$port/product/app/PlayAutoInstallStubApp"
check "other android.autoinstalls.config.* folder removed" \
    test ! -e "$port/system/app/OtherAutoInstall"
check "unreadable PlayAutoInstallStubApp fallback folder removed" \
    test ! -e "$port/system_ext/app/PlayAutoInstallStubApp"
check "unrelated product app kept" \
    test -f "$port/product/app/KeepApp/KeepApp.apk"
check "unrelated priv-app kept" \
    test -f "$port/product/priv-app/KeepPriv/KeepPriv.apk"
check "removal logged per package folder" \
    grep -q 'autoinstall: dropped product/app/PlayAutoInstallStubApp' "$work/out1"
check "fallback folder logged" \
    grep -q 'autoinstall: dropped system_ext/app/PlayAutoInstallStubApp (Play Auto Install stub, unreadable manifest)' "$work/out1"
check "summary counts 3 removed packages" \
    grep -q 'autoinstall: 3 Play Auto Install package(s) removed' "$work/out1"

mkdir -p "$work/empty"
run_fix "$work/empty" "$work/out2"
check "port without autoinstall packages: skipped, no failure" \
    grep -q 'autoinstall: no android.autoinstalls.config.* / PlayAutoInstallStubApp package in the port' "$work/out2"

exit "$fail"
