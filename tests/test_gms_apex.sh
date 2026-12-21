#!/usr/bin/env bash
# Regression test for GMS Core shipped in the com.google.android.gmssystem APEX
# on Android 17 global donors (issue #5).
#
# Such a donor has product/apex/com.google.android.gmssystem*.apex (PrebuiltGmsCoreVic.apk,
# package com.google.android.gms) instead of a product/priv-app GMS APK. The base A15
# GmsCore must not be copied over it, otherwise PackageManager skips the newer APEX
# package as a duplicate and GMS is downgraded.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { # test-description command...
    local d=$1; shift
    if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi
}

tools="$work/tools"
mkdir -p "$tools"
cat > "$tools/apk_index.py" <<'PY'
import os, sys
if len(sys.argv) == 3 and sys.argv[1] == "--apk":
    try:
        print(open(sys.argv[2], encoding="utf-8").readline().strip())
    except OSError:
        pass
else:
    p = os.path.join(sys.argv[1], ".fake_index")
    if os.path.isfile(p):
        sys.stdout.write(open(p, encoding="utf-8").read())
PY

make_base() { # dir
    local b=$1
    mkdir -p "$b/product/priv-app/GmsCore"
    printf 'com.google.android.gms\tproduct/priv-app/GmsCore\n' > "$b/.fake_index"
    truncate -s 12M "$b/product/priv-app/GmsCore/GmsCore.apk"
}

make_donor() { # dir with_apex(0|1)
    local d=$1 with_apex=$2
    mkdir -p "$d/product/priv-app/GmsCore" "$d/product/priv-app/GoogleServicesFramework" \
             "$d/product/priv-app/Phonesky" "$d/product/etc/permissions"
    printf 'com.google.android.gsf\tproduct/priv-app/GoogleServicesFramework\ncom.android.vending\tproduct/priv-app/Phonesky\n' > "$d/.fake_index"
    truncate -s 12M "$d/product/priv-app/Phonesky/Phonesky.apk"
    printf '<permissions><privapp-permissions package="com.android.vending"/></permissions>\n' > "$d/product/etc/permissions/test-vending.xml"
    # real donor sidecar is ~30 MB, above GMS_STUB_MAX_MB, so a base GMS copy goes to GmsCoreGoogle
    truncate -s 12M "$d/product/priv-app/GmsCore/AndroidPlatformServices.apk"
    if [[ $with_apex == 1 ]]; then
        mkdir -p "$d/product/apex"
        truncate -s 12M "$d/product/apex/com.google.android.gmssystem.prodvic.apex"
    fi
}

run_gms() { # port base workdir outfile
    local port=$1 base=$2 wd=$3 out=$4
    mkdir -p "$wd"
    (
        set -u
        SCRIPT_DIR="$tools"
        P_FS="$port"; B_FS="$base"; WORK="$wd"
        GMS_FROM_BASE=auto; GMS_SCOPE=core
        warn() { echo "warn: $*" >&2; }
        ok() { echo "ok: $*"; }
        log() { echo "$*"; }
        base_privapp_perms() { :; }
        source "$repo/scripts/port_gms.sh"
        gms_from_base
    ) > "$out" 2>&1 || true
}

# --- donor with GMS Core in APEX -> do not copy base GMS
port="$work/port_apex"; base="$work/base"; make_base "$base"; make_donor "$port" 1
run_gms "$port" "$base" "$work/w_apex" "$work/apex.out"
check "APEX GMS detected" grep -q 'GMS: donor ships GMS Core in APEX (product/apex/com.google.android.gmssystem.prodvic.apex)' "$work/apex.out"
check "donor counts as already having gms/gsf/vending" grep -q 'GMS: donor already has gms, gsf, and Play Store' "$work/apex.out"
check "verification accepts APEX GMS" grep -q 'GMS: verified: gms=product/apex/com.google.android.gmssystem.prodvic.apex' "$work/apex.out"
check "verification did not fail" bash -c "! grep -q 'GMS: verification FAILED' '$work/apex.out'"
check "base GmsCore not copied" test ! -e "$port/product/priv-app/GmsCoreGoogle"
check "donor sidecar kept" test -f "$port/product/priv-app/GmsCore/AndroidPlatformServices.apk"
check "donor APEX kept" test -f "$port/product/apex/com.google.android.gmssystem.prodvic.apex"

# --- report_google() must count the APEX GMS too (it only listed APK folders
#     before, so a perfectly healthy APEX donor got a false "gms missing" warning)
report_port="$work/report_port"; cp -a "$port" "$report_port"
mkdir -p "$work/report_work"
(
    set -u
    SCRIPT_DIR="$tools"
    P_FS="$report_port"; WORK="$work/report_work"
    log() { echo "$*"; }
    warn() { echo "warn: $*"; }
    # shellcheck disable=SC2048,SC2086  # intentional word split
    in_list() { local x=$1 i; shift; for i in $*; do [[ $i == "$x" ]] && return 0; done; return 1; }
    source "$repo/scripts/port_gms.sh"
    eval "$(sed -n '/^report_google()/,/^}/p' "$repo/scripts/port.sh")"
    report_google
) > "$work/report.out" 2>&1 || true
check "report_google does not claim APEX GMS is missing" \
    bash -c "! grep -q 'com.google.android.gms missing' '$work/report.out'"
check "report_google lists the APEX GMS" \
    grep -q 'com.google.android.gms.*product/apex/com.google.android.gmssystem.prodvic.apex' "$work/report.out"

# --- donor without APEX and without GMS -> base GMS still copied (existing behaviour)
port2="$work/port_noapex"; make_donor "$port2" 0
run_gms "$port2" "$base" "$work/w_noapex" "$work/noapex.out"
check "no APEX: base GMS copied under GmsCoreGoogle" test -f "$port2/product/priv-app/GmsCoreGoogle/GmsCore.apk"

# --- suffixed .capex names are recognized too
capex="$work/capex_root"; mkdir -p "$capex/product/apex"
: > "$capex/product/apex/com.google.android.gmssystem_compressed.capex"
(
    set -u
    SCRIPT_DIR="$tools"
    log() { :; }
    source "$repo/scripts/port_gms.sh"
    gms_add_apex_entries "$capex" "$work/capex.idx"
)
check "capex GMS APEX recognized" grep -qxF $'com.google.android.gms\tproduct/apex/com.google.android.gmssystem_compressed.capex' "$work/capex.idx"

exit "$fail"
