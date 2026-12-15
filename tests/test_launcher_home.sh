#!/usr/bin/env bash
# Regression test for the launcher/Recents fix (issue #2).
#
# The donor system_ext init.miui.ext.rc sets ro.miui.product.home from the BASE
# brand: with the marble base (POCO) it takes the POCO branch and sets
# com.mi.android.globallauncher, but the assembled image only ships the donor
# launcher (com.miui.home). SystemUI then treats home as a third-party launcher
# ("switch task by recents on 3p home") and Recents/overview does not open.
# launcher_home_fix must rewrite every rc setprop line and every existing
# build.prop value to the launcher that is actually installed, in both directions.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

eval "$(sed -n '/^get_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^set_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^launcher_package()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^launcher_home_fix()/,/^}/p' "$repo/scripts/port.sh")"
# shellcheck disable=SC2034
SCRIPT_DIR="$repo/scripts"
log() { :; }
ok() { :; }
warn() { printf 'WARN %s\n' "$*" >&2; }

# Minimal binary AndroidManifest.xml (AXML) with only the package attribute,
# enough for apk_index.py (the same parser debloat uses).
mk_apk() { # file package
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
    strings = ["manifest", "package", pkg]
    chunks = strpool(strings) + start(strings, "manifest", [("package", 2, 3, 2)])
    return struct.pack("<HHI", 0x0003, 8, 8 + len(chunks)) + chunks

path, pkg = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(path, "w") as z:
    z.writestr("AndroidManifest.xml", manifest(pkg))
PY
}

# build a fake assembled image: P_FS (donor) + B_FS (base vendor/odm)
mkcase() { # dir launcher-package-or-empty
    local d=$1 lp=$2 folder
    P_FS="$d/p"
    B_FS="$d/b"
    mkdir -p "$P_FS/product/priv-app" "$P_FS/product/etc" "$P_FS/system_ext/etc/init" \
             "$P_FS/mi_ext/etc" "$B_FS/vendor/etc/init" "$B_FS/odm/etc"
    if [[ -n $lp ]]; then
        case $lp in
            com.miui.home) folder=MiuiHome ;;
            *) folder=GlobalLauncher ;;
        esac
        mkdir -p "$P_FS/product/priv-app/$folder"
        mk_apk "$P_FS/product/priv-app/$folder/$folder.apk" "$lp"
    fi
    cat > "$P_FS/system_ext/etc/init/init.miui.ext.rc" <<'EOF'
# ODM-HQ ADD
on init && property:ro.product.brand=POCO
    setprop ro.miui.product.home com.mi.android.globallauncher
on init && property:ro.product.brand=Xiaomi
    setprop ro.miui.product.home com.miui.home
on init
    setprop ro.keep.me 1
EOF
    printf 'ro.miui.product.home=com.mi.android.globallauncher\n' > "$P_FS/system_ext/etc/build.prop"
    printf 'ro.product.test=1\n' > "$P_FS/product/etc/build.prop"
    printf 'ro.mi_ext.test=1\n' > "$P_FS/mi_ext/etc/build.prop"
    printf 'ro.miui.product.home=com.mi.android.globallauncher\nro.other.prop=1\n' > "$B_FS/vendor/build.prop"
    printf 'on init\n    setprop ro.miui.product.home com.mi.android.globallauncher\n    setprop ro.keep.me 1\n' \
        > "$B_FS/vendor/etc/init/init.miui.rc"
}

# 1. POCO base + Xiaomi/Redmi donor: MiuiHome is the only launcher
mkcase "$work/c1" com.miui.home
launcher_home_fix
rc1="$P_FS/system_ext/etc/init/init.miui.ext.rc"
check "POCO branch rewritten to the installed launcher" \
    grep -q '^    setprop ro.miui.product.home com.miui.home$' "$rc1"
check "no globallauncher left in the donor rc" bash -c "! grep -q globallauncher '$rc1'"
check "both brand branches set the installed launcher" \
    test "$(grep -c 'setprop ro.miui.product.home com.miui.home' "$rc1")" -eq 2
check "unrelated setprop lines untouched" grep -q 'setprop ro.keep.me 1' "$rc1"
check "base vendor rc rewritten too" \
    grep -q '^    setprop ro.miui.product.home com.miui.home$' "$B_FS/vendor/etc/init/init.miui.rc"
check "base vendor build.prop rewritten" \
    grep -q '^ro.miui.product.home=com.miui.home$' "$B_FS/vendor/build.prop"
check "other vendor props untouched" grep -q '^ro.other.prop=1$' "$B_FS/vendor/build.prop"
check "system_ext build.prop rewritten" \
    grep -q '^ro.miui.product.home=com.miui.home$' "$P_FS/system_ext/etc/build.prop"
check "product build.prop gets the override (reference-port style)" \
    grep -q '^ro.miui.product.home=com.miui.home$' "$P_FS/product/etc/build.prop"
check "other product props untouched" grep -q '^ro.product.test=1$' "$P_FS/product/etc/build.prop"
check "mi_ext build.prop left alone when product already carries the key" \
    bash -c "! grep -q 'ro.miui.product.home' '$P_FS/mi_ext/etc/build.prop'"

# 2. Xiaomi/Redmi base + POCO donor: globallauncher is the only launcher
mkcase "$work/c2" com.mi.android.globallauncher
launcher_home_fix
rc2="$P_FS/system_ext/etc/init/init.miui.ext.rc"
check "reverse direction picks globallauncher" \
    test "$(grep -c 'setprop ro.miui.product.home com.mi.android.globallauncher' "$rc2")" -eq 2
check "reverse direction keeps no com.miui.home in the rc" bash -c "! grep -q 'product.home com.miui.home' '$rc2'"

# 3. unknown launcher: leave everything alone and say so
mkcase "$work/c3" ""
cp "$P_FS/system_ext/etc/init/init.miui.ext.rc" "$work/c3.rc.before"
if launcher_home_fix > "$work/c3.out" 2>&1; then rc=0; else rc=$?; fi
check "unknown launcher does not fail the build" test "$rc" -eq 0
check "unknown launcher warns" grep -q 'no known MIUI/HyperOS launcher' "$work/c3.out"
check "unknown launcher leaves the rc unchanged" cmp -s "$work/c3.rc.before" "$P_FS/system_ext/etc/init/init.miui.ext.rc"

# 4. both launchers installed: keep the donor's own choice when it is installed
mkcase "$work/c4" com.miui.home
mkdir -p "$P_FS/product/app/GlobalLauncher"
mk_apk "$P_FS/product/app/GlobalLauncher/GlobalLauncher.apk" com.mi.android.globallauncher
printf 'ro.miui.product.home=com.mi.android.globallauncher\n' > "$P_FS/mi_ext/etc/build.prop"
launcher_home_fix
check "both launchers: keeps the donor's installed choice" \
    test "$(grep -c 'setprop ro.miui.product.home com.mi.android.globallauncher' "$P_FS/system_ext/etc/init/init.miui.ext.rc")" -eq 2
check "both launchers: product build.prop gets the donor's choice" \
    grep -q '^ro.miui.product.home=com.mi.android.globallauncher$' "$P_FS/product/etc/build.prop"

# 5. build.prop without a trailing newline: the appended key must not merge into
# the last line and drop that property
mkcase "$work/c5" com.miui.home
printf '%s' 'ro.product.last=1' > "$P_FS/product/etc/build.prop"
launcher_home_fix
check "no trailing newline: last line kept intact" \
    grep -q '^ro.product.last=1$' "$P_FS/product/etc/build.prop"
check "no trailing newline: key added on its own line" \
    grep -q '^ro.miui.product.home=com.miui.home$' "$P_FS/product/etc/build.prop"

exit "$fail"
