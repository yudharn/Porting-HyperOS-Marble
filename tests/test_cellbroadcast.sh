#!/usr/bin/env bash
# Regression test for cellbroadcast_from_base (port_extras.sh).
#
# Issue #8: a donor that only ships com.android.cellbroadcastservice (no
# com.android.cellbroadcastreceiver) makes MiuiPhoneUtils throw
# "IllegalArgumentException: Unknown component" and emergency alerts cannot arrive.
# auto must copy the receiver from the base (with its privapp allowlist), and do
# nothing when the donor already has it or when there is no cell broadcast stack.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

SCRIPT_DIR="$repo/scripts"
export SCRIPT_DIR
# shellcheck source=../scripts/port_extras.sh
source "$repo/scripts/port_extras.sh"
eval "$(sed -n '/^base_privapp_perms()/,/^}/p' "$repo/scripts/port.sh")"
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
export TARGET_DEVICE=marble

# Minimal binary AndroidManifest.xml (AXML) with only the package attribute, enough
# for scripts/apk_index.py (the same parser the debloat uses).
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

# donor: cell broadcast service only; base: system receiver + its allowlist
make_tree() { # dir [with-receiver] [with-service] [base-receiver]
    local d=$1 recv=${2:-0} svc=${3:-1} brecv=${4:-1}
    P_FS="$d/p"
    B_FS="$d/b"
    WORK="$d/work"
    mkdir -p "$P_FS/product/priv-app/CellBroadcastService" "$B_FS/system/priv-app" \
             "$B_FS/system/etc/permissions" "$WORK"
    if [[ $svc -eq 1 ]]; then
        mk_apk "$P_FS/product/priv-app/CellBroadcastService/CellBroadcastService.apk" \
            com.android.cellbroadcastservice
    fi
    if [[ $recv -eq 1 ]]; then
        mkdir -p "$P_FS/system/priv-app/CellBroadcastApp"
        mk_apk "$P_FS/system/priv-app/CellBroadcastApp/CellBroadcastApp.apk" \
            com.android.cellbroadcastreceiver
    fi
    if [[ $brecv -eq 1 ]]; then
        mkdir -p "$B_FS/system/priv-app/CellBroadcastApp"
        mk_apk "$B_FS/system/priv-app/CellBroadcastApp/CellBroadcastApp.apk" \
            com.android.cellbroadcastreceiver
        cat > "$B_FS/system/etc/permissions/privapp-permissions-platform.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<permissions>
    <privapp-permissions package="com.android.cellbroadcastreceiver">
        <permission name="android.permission.MODIFY_PHONE_STATE"/>
        <permission name="android.permission.RECEIVE_EMERGENCY_BROADCAST"/>
    </privapp-permissions>
</permissions>
EOF
    fi
}

# A: donor has the service, base has the receiver -> copy + allowlist
make_tree "$work/a" 0 1 1
CELLBROADCAST_FROM_BASE=auto cellbroadcast_from_base >"$work/a.out" 2>&1
check "receiver copied from the base" test -f "$P_FS/system/priv-app/CellBroadcastApp/CellBroadcastApp.apk"
check "copied package readable" \
    test "$(python3 "$SCRIPT_DIR/apk_index.py" --apk "$P_FS/system/priv-app/CellBroadcastApp/CellBroadcastApp.apk")" = com.android.cellbroadcastreceiver
check "privapp allowlist copied" \
    grep -q 'MODIFY_PHONE_STATE' "$P_FS/system/etc/permissions/privapp-permissions-marble-base-com_android_cellbroadcastreceiver.xml"
check "log says where it came from" grep -q 'from the base' "$work/a.out"

# B: donor already has the receiver -> untouched
make_tree "$work/b" 1 1 1
cp "$P_FS/system/priv-app/CellBroadcastApp/CellBroadcastApp.apk" "$work/b.before"
CELLBROADCAST_FROM_BASE=auto cellbroadcast_from_base >"$work/b.out" 2>&1
check "existing receiver kept" cmp -s "$work/b.before" "$P_FS/system/priv-app/CellBroadcastApp/CellBroadcastApp.apk"
check "existing receiver logged" grep -q 'donor ships com.android.cellbroadcastreceiver' "$work/b.out"

# C: no cell broadcast stack at all -> warn, no copy
make_tree "$work/c" 0 0 1
CELLBROADCAST_FROM_BASE=auto cellbroadcast_from_base >"$work/c.out" 2>&1
check "no stack: nothing copied" test ! -d "$P_FS/system/priv-app/CellBroadcastApp"
check "no stack: warns" grep -q 'no cell broadcast stack' "$work/c.out"

# D: disabled -> nothing
make_tree "$work/d" 0 1 1
CELLBROADCAST_FROM_BASE=false cellbroadcast_from_base >"$work/d.out" 2>&1
check "disabled: nothing copied" test ! -d "$P_FS/system/priv-app/CellBroadcastApp"
check "disabled: logged" grep -q 'disabled' "$work/d.out"

# E: base has no receiver either -> warn, nothing copied
make_tree "$work/e" 0 1 0
CELLBROADCAST_FROM_BASE=auto cellbroadcast_from_base >"$work/e.out" 2>&1
check "base without receiver: nothing copied" test ! -d "$P_FS/system/priv-app/CellBroadcastApp"
check "base without receiver: reports" grep -q 'base ROM has none' "$work/e.out"
check "base without receiver: no warning annotation" bash -c "! grep -q '^WARN' '$work/e.out'"

# F: the donor has its own receiver under another package name -> no duplicate copy
make_tree "$work/f" 0 1 1
mkdir -p "$P_FS/product/priv-app/GoogleCellBroadcast"
mk_apk "$P_FS/product/priv-app/GoogleCellBroadcast/GoogleCellBroadcast.apk" \
    com.google.android.cellbroadcastreceiver
CELLBROADCAST_FROM_BASE=auto cellbroadcast_from_base >"$work/f.out" 2>&1
check "other receiver: AOSP one not copied" test ! -d "$P_FS/system/priv-app/CellBroadcastApp"
check "other receiver: warns about the duplicate" grep -q 'instead of com.android.cellbroadcastreceiver' "$work/f.out"

# G: forced copy still happens when asked for explicitly
CELLBROADCAST_FROM_BASE=true cellbroadcast_from_base >"$work/g.out" 2>&1
check "forced: AOSP receiver copied" test -f "$P_FS/system/priv-app/CellBroadcastApp/CellBroadcastApp.apk"

exit "$fail"
