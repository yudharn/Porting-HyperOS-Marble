#!/usr/bin/env bash
# Regression test for fix_provision_pai_overlay (port_extras.sh).
#
# SetupWizard loads its flow scripts from com.android.provision
# (Provision.apk, res/raw/wizard_script_*.xml), not from its own APK. Play Store's
# Play Setup final hold (PlaySetupServiceV2.runFinalHold -> VpaService) installs
# the PAI/VPA preload apps when the wizard reaches finish_restore / final_hold.
# fix_provision_pai_overlay builds a static RRO (com.magicporter.paifix, target
# com.android.provision, targetSdk 37) that drops only the wizard:uri attribute
# from those WizardAction tags, so the actions become no-ops while GoogleRestore
# stays installed and the system APKs are not modified.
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

# apktool.jar carries prebuilt/linux/aapt2 and prebuilt/android-framework.jar.
jar=${APKTOOL_JAR:-}
if [[ -z $jar || ! -f $jar ]]; then
    for c in "$repo/../bin/fwtools/apktool.jar" "$repo/../bin/apktool/apktool.jar" \
             /media/sf_marble-porting/bin/fwtools/apktool.jar; do
        if [[ -f $c ]]; then jar=$c; break; fi
    done
fi
if [[ -z $jar || ! -f $jar ]]; then
    echo "skip: apktool.jar not available (set APKTOOL_JAR)"
    exit 0
fi

have_sign=1
for t in apksigner zipalign keytool java; do
    command -v "$t" >/dev/null 2>&1 || have_sign=0
done

# ------------------------------------------------------------------ fixtures
raw="$work/raw_src"
mkdir -p "$raw"

cat > "$raw/wizard_script_quick_start_restore_flow.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<WizardScript xmlns:wizard="http://schemas.android.com/apk/res-auto">
    <!-- <WizardAction id="finish_restore"
        wizard:uri="intent:#Intent;action=commented;end" /> -->
    <WizardAction id="esim_setup_final_hold"
        wizard:uri="intent:#Intent;action=com.google.android.setupwizard.ESIM_SETUP;end" />
    <WizardAction id="start_restore"
        wizard:uri="intent:#Intent;action=com.google.android.setupwizard.ACTION_START_RESTORE;end" />
    <WizardAction id="finish_restore"
        wizard:uri="intent:#Intent;package=com.google.android.setupwizard;action=com.google.android.setupwizard.ACTION_FINISH_RESTORE;end">
        <result wizard:action="load_launcher_layout" />
    </WizardAction>
</WizardScript>
EOF

cat > "$raw/wizard_script_post_account_flow.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<WizardScript xmlns:wizard="http://schemas.android.com/apk/res-auto">
    <WizardAction id="finish_restore"
        wizard:script="android.resource://com.android.provision/raw/wizard_script_finish_cloud_restore_flow">
        <result wizard:action="load_work_account_intent" />
    </WizardAction>
    <WizardAction id="usb_migration_final_hold"
        wizard:uri="intent:#Intent;package=com.google.android.setupwizard;action=com.google.android.setupwizard.USB_MIGRATION_FINAL_HOLD;end">
        <result wizard:action="final_hold" />
    </WizardAction>
    <WizardAction id="final_hold"
        wizard:uri="intent:#Intent;package=com.google.android.setupwizard;action=com.google.android.setupwizard.FINAL_HOLD;end" />
</WizardScript>
EOF

cat > "$raw/wizard_script_no_account_flow.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<WizardScript xmlns:wizard="http://schemas.android.com/apk/res-auto">
    <WizardAction id="final_hold"
        wizard:uri="intent:#Intent;package=com.google.android.setupwizard;action=com.google.android.setupwizard.FINAL_HOLD;end" />
</WizardScript>
EOF

cat > "$raw/wizard_script_finish_cloud_restore_flow.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<WizardScript xmlns:wizard="http://schemas.android.com/apk/res-auto">
    <WizardAction id="final_hold"
        wizard:uri="intent:#Intent;package=com.google.android.setupwizard;action=com.google.android.setupwizard.FINAL_HOLD;end" >
        <result wizard:action="next" />
    </WizardAction>
    <WizardAction id="final_hold_before_work_setup"
        wizard:uri="intent:#Intent;package=com.google.android.setupwizard;action=com.google.android.setupwizard.FINAL_HOLD;B.is_work_profile_setup=true;end" />
</WizardScript>
EOF

cat > "$raw/wizard_script_user_account_flow.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<WizardScript xmlns:wizard="http://schemas.android.com/apk/res-auto">
    <WizardAction id="final_hold" wizard:ifFlow="UserAccountFlow"
        wizard:uri="intent:#Intent;package=com.google.android.setupwizard;action=com.google.android.setupwizard.FINAL_HOLD;end" />
</WizardScript>
EOF

# Provision.apk fixture: binary manifest with a package name + raw scripts.
gen_provision() { # out package raw_dir
    python3 - "$1" "$2" "$3" <<'PY'
import os, struct, sys, zipfile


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


out, pkg, raw_dir = sys.argv[1], sys.argv[2], sys.argv[3]
with zipfile.ZipFile(out, "w") as z:
    z.writestr("AndroidManifest.xml", manifest(pkg))
    for fn in sorted(os.listdir(raw_dir)):
        with open(os.path.join(raw_dir, fn), "rb") as fh:
            z.writestr("res/raw/" + fn, fh.read())
PY
}

gen_provision "$work/Provision.apk" com.android.provision "$raw"

# apktool.jar in a fake TOOLS_DIR (as in the port toolkit layout)
mkdir -p "$work/tools/bin/apktool"
ln -s "$jar" "$work/tools/bin/apktool/apktool.jar"

# aapt2 for inspecting the built manifest (extracted from the same jar)
python3 - "$jar" "$work/aapt2" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    with open(sys.argv[2], "wb") as fh:
        fh.write(z.read("prebuilt/linux/aapt2"))
PY
chmod +x "$work/aapt2"

# ------------------------------------------------------------------ run
port="$work/port"
mkdir -p "$port/system_ext/priv-app/Provision" "$port/product/overlay" "$work/work"
cp "$work/Provision.apk" "$port/system_ext/priv-app/Provision/Provision.apk"
printf 'stale overlay\n' > "$port/product/overlay/ProvisionPaiFix.apk"
printf 'stale sidecar\n' > "$port/product/overlay/ProvisionPaiFix.apk.idsig"

run_fix() { # port outfile
    local pfs=$1 out=$2
    (
        set -u
        P_FS="$pfs"; WORK="$work/work"; SCRIPT_DIR="$repo/scripts"; TOOLS_DIR="$work/tools"
        warn() { echo "WARN $*" >&2; }
        ok()   { echo "OK $*"; }
        log()  { echo "LOG $*"; }
        source "$repo/scripts/port_extras.sh"
        fix_provision_pai_overlay
    ) > "$out" 2>&1
}

run_fix "$port" "$work/out1"
apk="$port/product/overlay/ProvisionPaiFix.apk"

check "overlay APK built into product/overlay" test -s "$apk"
check "stale overlay replaced" bash -c "! grep -qx 'stale overlay' '$apk'"
check "no .idsig sidecar next to the overlay" test ! -e "$apk.idsig"
check "log reports package and target" \
    grep -q 'provision PAI: product/overlay/ProvisionPaiFix.apk (com.magicporter.paifix -> com.android.provision; dropped 7 wizard:uri action(s) in 5 raw script(s))' "$work/out1"

"$work/aapt2" dump xmltree "$apk" --file AndroidManifest.xml > "$work/manifest.txt" 2>/dev/null || true
check "manifest package is com.magicporter.paifix" \
    grep -q 'package="com.magicporter.paifix"' "$work/manifest.txt"
check "manifest overlay target is com.android.provision" \
    grep -q 'targetPackage(0x01010021)="com.android.provision"' "$work/manifest.txt"
check "manifest overlay is static" \
    grep -q 'isStatic(0x0101055a)=true' "$work/manifest.txt"
check "manifest priority is 100" \
    grep -q 'priority(0x0101001c)=100' "$work/manifest.txt"
check "manifest targetSdkVersion is 37" \
    grep -q 'targetSdkVersion(0x01010270)=37' "$work/manifest.txt"
check "manifest hasCode=false" \
    grep -q 'hasCode(0x0101000c)=false' "$work/manifest.txt"
check "old overlay package is not in the manifest" \
    bash -c "! grep -q 'com.marble.provision.paifix' '$work/manifest.txt'"

out_raw="$work/out_raw"
mkdir -p "$out_raw"
python3 - "$apk" "$out_raw" <<'PY'
import os, sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    for n in z.namelist():
        if n.startswith("res/raw/") and n.endswith(".xml"):
            with open(os.path.join(sys.argv[2], os.path.basename(n)), "wb") as fh:
                fh.write(z.read(n))
PY
check "all 5 patched raw scripts are in the overlay" \
    test "$(find "$out_raw" -type f -name '*.xml' | wc -l)" -eq 5
check "quick_start_restore finish_restore uri dropped" \
    bash -c "grep -q '<WizardAction id=\"finish_restore\">' '$out_raw/wizard_script_quick_start_restore_flow.xml' && ! grep -q ACTION_FINISH_RESTORE '$out_raw/wizard_script_quick_start_restore_flow.xml'"
check "quick_start_restore result kept" \
    grep -q '<result wizard:action="load_launcher_layout" />' "$out_raw/wizard_script_quick_start_restore_flow.xml"
check "non-target esim_setup_final_hold uri kept" \
    grep -q 'com.google.android.setupwizard.ESIM_SETUP' "$out_raw/wizard_script_quick_start_restore_flow.xml"
check "non-target start_restore uri kept" \
    grep -q 'com.google.android.setupwizard.ACTION_START_RESTORE' "$out_raw/wizard_script_quick_start_restore_flow.xml"
check "commented-out WizardAction left untouched" \
    grep -q 'action=commented' "$out_raw/wizard_script_quick_start_restore_flow.xml"
check "post_account finish_restore wizard:script kept" \
    grep -q 'wizard:script="android.resource://com.android.provision/raw/wizard_script_finish_cloud_restore_flow"' "$out_raw/wizard_script_post_account_flow.xml"
check "post_account usb_migration_final_hold uri dropped" \
    bash -c "! grep -q USB_MIGRATION_FINAL_HOLD '$out_raw/wizard_script_post_account_flow.xml'"
check "post_account final_hold uri dropped" \
    bash -c "grep -q '<WizardAction id=\"final_hold\" />' '$out_raw/wizard_script_post_account_flow.xml' && ! grep -q 'setupwizard.FINAL_HOLD' '$out_raw/wizard_script_post_account_flow.xml'"
check "no_account final_hold uri dropped" \
    bash -c "! grep -q 'setupwizard.FINAL_HOLD' '$out_raw/wizard_script_no_account_flow.xml'"
check "finish_cloud_restore final_hold uri dropped, body kept" \
    bash -c "! grep -q 'setupwizard.FINAL_HOLD' '$out_raw/wizard_script_finish_cloud_restore_flow.xml' && grep -q '<WizardAction id=\"final_hold\" >' '$out_raw/wizard_script_finish_cloud_restore_flow.xml' && grep -q '<result wizard:action=\"next\" />' '$out_raw/wizard_script_finish_cloud_restore_flow.xml'"
check "user_account final_hold uri dropped, ifFlow kept" \
    bash -c "! grep -q 'setupwizard.FINAL_HOLD' '$out_raw/wizard_script_user_account_flow.xml' && grep -q '<WizardAction id=\"final_hold\" wizard:ifFlow=\"UserAccountFlow\" />' '$out_raw/wizard_script_user_account_flow.xml'"

if [[ $have_sign -eq 1 ]]; then
    check "overlay has a v2/v3 APK signature" \
        bash -c "apksigner verify -v --min-sdk-version 28 '$apk' 2>/dev/null | grep -qE 'Verified using v(2|3) scheme .*: true'"
fi

# B: no Provision.apk in the port -> skipped, no failure
port2="$work/port2"
mkdir -p "$port2/product/overlay"
run_fix "$port2" "$work/out2"
check "missing Provision.apk: skipped" \
    grep -q 'provision PAI: Provision.apk (com.android.provision) not in the port, skipped' "$work/out2"
check "missing Provision.apk: no overlay written" \
    test ! -e "$port2/product/overlay/ProvisionPaiFix.apk"

# C: disabled -> nothing written
port3="$work/port3"
mkdir -p "$port3/system_ext/priv-app/Provision" "$port3/product/overlay"
cp "$work/Provision.apk" "$port3/system_ext/priv-app/Provision/Provision.apk"
(
    set -u
    P_FS="$port3"; WORK="$work/work"; SCRIPT_DIR="$repo/scripts"; TOOLS_DIR="$work/tools"
    warn() { echo "WARN $*" >&2; }
    ok()   { echo "OK $*"; }
    log()  { echo "LOG $*"; }
    source "$repo/scripts/port_extras.sh"
    PROVISION_PAI_FIX=false fix_provision_pai_overlay
) > "$work/out3" 2>&1
check "disabled: skipped" grep -q 'provision PAI: disabled' "$work/out3"
check "disabled: no overlay written" \
    test ! -e "$port3/product/overlay/ProvisionPaiFix.apk"

# D: a Provision.apk with another package is rejected
port4="$work/port4"
mkdir -p "$port4/system_ext/priv-app/Provision" "$port4/product/overlay"
gen_provision "$work/Other.apk" com.example.other "$raw"
cp "$work/Other.apk" "$port4/system_ext/priv-app/Provision/Provision.apk"
run_fix "$port4" "$work/out4"
check "wrong package: skipped with warning" \
    grep -q 'is not com.android.provision, skipped' "$work/out4"
check "wrong package: no overlay written" \
    test ! -e "$port4/product/overlay/ProvisionPaiFix.apk"

exit "$fail"
