#!/usr/bin/env bash
# Regression test for the BaSO4X base-overlay patches:
# - MiuiFrameworkResOverlay.apk gets integer green_mountain_eyecare_version=4
# - AospFrameworkResOverlay.apk points the credential provider at
#   com.miui.passwords when that package is installed in the port
# scripts/overlay_resource_patch.py performs the decoded-resource edits and
# port_extras.sh patch_base_overlays rebuilds the overlay through apk_tool.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

OLD='com.miui.contentcatcher/com.miui.credential.provider.XiaomiCredentialProviderService'
NEW='com.miui.passwords/com.miui.passwords.credential.provider.XiaomiCredentialProviderService'

make_credential_dec() {
    local d=$1
    mkdir -p "$d/res/values"
    cat > "$d/res/values/strings.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string name="config_defaultCredentialManagerHybridService">$OLD</string>
    <string name="unrelated_string">keep-me</string>
</resources>
EOF
    cat > "$d/res/values/arrays.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string-array name="config_enabledCredentialProviderService">
        <item>$OLD</item>
        <item>com.google.android.gms/.auth.api.credentials.credman.service.PasswordAndPasskeyService</item>
    </string-array>
    <string-array name="config_primaryCredentialProviderService">
        <item>$OLD</item>
    </string-array>
    <string-array name="unrelated_array">
        <item>$OLD</item>
    </string-array>
</resources>
EOF
    cat > "$d/res/values/public.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <public type="string" name="config_defaultCredentialManagerHybridService" id="0x7f070002" />
</resources>
EOF
}

cdir="$work/credential"
make_credential_dec "$cdir"
cp "$cdir/res/values/public.xml" "$work/public.before"
python3 "$repo/scripts/overlay_resource_patch.py" credential "$cdir" > "$work/cred.out" 2>&1
check "credential patch reports 3 replacements" grep -q '^changed=3 ' "$work/cred.out"
check "credential string patched" grep -q "<string name=\"config_defaultCredentialManagerHybridService\">$NEW</string>" "$cdir/res/values/strings.xml"
check "credential enabled array patched" bash -c "grep -q '<item>$NEW</item>' '$cdir/res/values/arrays.xml'"
check "credential Google provider item kept" grep -q 'com.google.android.gms/.auth.api.credentials.credman.service.PasswordAndPasskeyService' "$cdir/res/values/arrays.xml"
check "credential unrelated array untouched" bash -c "test \"\$(grep -c '<item>$OLD</item>' '$cdir/res/values/arrays.xml')\" -eq 1"
check "credential old provider only remains in unrelated array" bash -c "test \"\$(grep -c '$OLD' '$cdir/res/values/strings.xml' '$cdir/res/values/arrays.xml' | awk -F: '{s+=\$2} END{print s}')\" -eq 1"
check "credential public.xml unchanged" cmp -s "$work/public.before" "$cdir/res/values/public.xml"

cp "$cdir/res/values/strings.xml" "$work/cred.strings"
cp "$cdir/res/values/arrays.xml" "$work/cred.arrays"
python3 "$repo/scripts/overlay_resource_patch.py" credential "$cdir" > "$work/cred2.out" 2>&1
check "credential second run is idempotent" grep -q '^changed=0 ' "$work/cred2.out"
check "credential second run leaves files unchanged" \
    bash -c "cmp -s '$work/cred.strings' '$cdir/res/values/strings.xml' && cmp -s '$work/cred.arrays' '$cdir/res/values/arrays.xml'"

bad="$work/credential_bad"
mkdir -p "$bad/res/values"
cp "$cdir/res/values/strings.xml" "$bad/res/values/strings.xml"
cp "$bad/res/values/strings.xml" "$work/bad.before"
check "credential patch fails when expected arrays are missing" \
    bash -c "! python3 '$repo/scripts/overlay_resource_patch.py' credential '$bad' > '$work/bad.out' 2>&1"
check "credential missing-resource failure leaves files untouched" cmp -s "$work/bad.before" "$bad/res/values/strings.xml"

edir="$work/eyecare"
mkdir -p "$edir/res/values"
cat > "$edir/res/values/integers.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <integer name="config_slow_ratio">12</integer>
    <integer name="green_mountain_eyecare_version">3</integer>
</resources>
EOF
cat > "$edir/res/values/public.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <public type="integer" name="green_mountain_eyecare_version" id="0x7f040016" />
</resources>
EOF
cp "$edir/res/values/public.xml" "$work/eye_public.before"
python3 "$repo/scripts/overlay_resource_patch.py" eyecare "$edir" > "$work/eye.out" 2>&1
check "eyecare patch reports one change" grep -q '^changed=1 ' "$work/eye.out"
check "eyecare integer set to 4" grep -q '<integer name="green_mountain_eyecare_version">4</integer>' "$edir/res/values/integers.xml"
check "unrelated integer kept" grep -q '<integer name="config_slow_ratio">12</integer>' "$edir/res/values/integers.xml"
check "eyecare public.xml unchanged" cmp -s "$work/eye_public.before" "$edir/res/values/public.xml"
python3 "$repo/scripts/overlay_resource_patch.py" eyecare "$edir" > "$work/eye2.out" 2>&1
check "eyecare second run is idempotent" grep -q '^changed=0 ' "$work/eye2.out"

add="$work/eyecare_add"
mkdir -p "$add/res/values"
cat > "$add/res/values/integers.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <integer name="config_slow_ratio">12</integer>
</resources>
EOF
python3 "$repo/scripts/overlay_resource_patch.py" eyecare "$add" > "$work/eyeadd.out" 2>&1
check "missing eyecare integer added as 4" grep -q '<integer name="green_mountain_eyecare_version">4</integer>' "$add/res/values/integers.xml"
check "existing integer kept when adding" grep -q '<integer name="config_slow_ratio">12</integer>' "$add/res/values/integers.xml"
check "no public.xml created when adding" test ! -e "$add/res/values/public.xml"

fresh="$work/eyecare_fresh"
mkdir -p "$fresh"
python3 "$repo/scripts/overlay_resource_patch.py" eyecare "$fresh" > "$work/eyefresh.out" 2>&1
check "missing integers.xml created with eyecare 4" \
    grep -q '<integer name="green_mountain_eyecare_version">4</integer>' "$fresh/res/values/integers.xml"

# ---------------- shell integration through patch_base_overlays (fake apk_tool)
mkdir -p "$work/work"
make_credential_dec "$work/aosp_dec"
mkdir -p "$work/miui_dec/res/values"
cat > "$work/miui_dec/res/values/integers.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <integer name="green_mountain_eyecare_version">3</integer>
</resources>
EOF

fake_apk_tool() {
    local mode=$1 in=$2 out=$3
    case $mode in
        d)
            rm -rf "$out"
            if [[ $(basename "$in") == MiuiFrameworkResOverlay.apk ]]; then
                cp -a "$work/miui_dec" "$out"
            else
                cp -a "$work/aosp_dec" "$out"
            fi
            ;;
        b)
            {
                echo "rebuilt-from=$in"
                grep -q 'green_mountain_eyecare_version">4<' "$in/res/values/integers.xml" 2>/dev/null && echo EYECARE4
                grep -q "$NEW" "$in/res/values/strings.xml" 2>/dev/null && echo CREDNEW
                grep -q "$OLD" "$in/res/values/strings.xml" 2>/dev/null && echo CREDOLD
            } > "$out"
            return 0
            ;;
        *) return 1 ;;
    esac
}

# fake APK whose binary AndroidManifest.xml reports com.miui.passwords
gen_apk() { # file package
    python3 - "$1" "$2" <<'PY'
import struct, sys, zipfile


def manifest(pkg):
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

    strings = ["manifest", "package", pkg]
    pool = spool(strings)
    attr = struct.pack("<IIIHBBI", 0xffffffff, 1, 2, 8, 0, 3, 2)
    ext = struct.pack("<IIHHHHHH", 0xffffffff, 0, 20, 20, 1, 0, 0, 0)
    node = struct.pack("<II", 1, 0)
    elem = struct.pack("<HHI", 0x0102, 16, 8 + len(node) + len(ext) + len(attr)) + node + ext + attr
    return struct.pack("<HHI", 0x0003, 8, 8 + len(pool) + len(elem)) + pool + elem


with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("AndroidManifest.xml", manifest(sys.argv[2]))
PY
}

run_patch() { # port outfile
    local pfs=$1 out=$2
    (
        set -u
        # shellcheck disable=SC2034  # used by port_extras functions
        P_FS="$pfs"
        # shellcheck disable=SC2034
        WORK="$work/work"
        # shellcheck disable=SC2034
        SCRIPT_DIR="$repo/scripts"
        log() { echo "LOG $*"; }
        ok() { echo "OK $*"; }
        warn() { echo "WARN $*"; }
        die() { echo "DIE $*"; exit 1; }
        source "$repo/scripts/port_extras.sh"
        apk_tool() { fake_apk_tool "$@"; }
        patch_base_overlays
    ) > "$out" 2>&1
}

port="$work/port"
mkdir -p "$port/product/overlay" "$port/product/app/Passwords"
printf 'miui-original\n' > "$port/product/overlay/MiuiFrameworkResOverlay.apk"
printf 'aosp-original\n' > "$port/product/overlay/AospFrameworkResOverlay.apk"
printf 'stale-idsig\n' > "$port/product/overlay/MiuiFrameworkResOverlay.apk.idsig"
gen_apk "$port/product/app/Passwords/Passwords.apk" com.miui.passwords
run_patch "$port" "$work/patch1.out"

check "eyecare overlay rebuilt with integer 4" grep -q '^EYECARE4$' "$port/product/overlay/MiuiFrameworkResOverlay.apk"
check "credential overlay rebuilt with new provider" grep -q '^CREDNEW$' "$port/product/overlay/AospFrameworkResOverlay.apk"
check "credential overlay has no old provider" bash -c "! grep -q '^CREDOLD$' '$port/product/overlay/AospFrameworkResOverlay.apk'"
check "eyecare stale idsig removed" test ! -e "$port/product/overlay/MiuiFrameworkResOverlay.apk.idsig"
check "patch logs eyecare rebuild" grep -q 'OK overlay patch: MiuiFrameworkResOverlay.apk changed=1' "$work/patch1.out"
check "patch logs credential rebuild" grep -q 'OK overlay patch: AospFrameworkResOverlay.apk changed=3' "$work/patch1.out"

port2="$work/port2"
mkdir -p "$port2/product/overlay"
printf 'miui-original\n' > "$port2/product/overlay/MiuiFrameworkResOverlay.apk"
printf 'aosp-original\n' > "$port2/product/overlay/AospFrameworkResOverlay.apk"
cp "$port2/product/overlay/AospFrameworkResOverlay.apk" "$work/aosp2.before"
run_patch "$port2" "$work/patch2.out"
check "eyecare still patched without com.miui.passwords" grep -q '^EYECARE4$' "$port2/product/overlay/MiuiFrameworkResOverlay.apk"
check "aosp overlay untouched without com.miui.passwords" cmp -s "$work/aosp2.before" "$port2/product/overlay/AospFrameworkResOverlay.apk"
check "credential gate logged when package missing" grep -q 'com.miui.passwords not in the port' "$work/patch2.out"

port3="$work/port3"
mkdir -p "$port3"
run_patch "$port3" "$work/patch3.out"
check "missing overlays are skipped cleanly" grep -q 'MiuiFrameworkResOverlay.apk not in the port' "$work/patch3.out"
check "missing aosp overlay is skipped cleanly" grep -q 'AospFrameworkResOverlay.apk not in the port' "$work/patch3.out"

check "port.sh calls patch_base_overlays in main" grep -q '^    patch_base_overlays' "$repo/scripts/port.sh"
apply_line=$(grep -n '^    apply_device_files$' "$repo/scripts/port.sh" | cut -d: -f1)
patch_line=$(grep -n '^    patch_base_overlays' "$repo/scripts/port.sh" | cut -d: -f1)
idmap_line=$(grep -n '^    fix_miui_idmap_policy' "$repo/scripts/port.sh" | cut -d: -f1)
check "patch_base_overlays runs after apply_device_files" test "${patch_line:-0}" -gt "${apply_line:-0}"
check "patch_base_overlays runs before MIUI idmap re-signing" test "${patch_line:-0}" -lt "${idmap_line:-0}"

exit "$fail"
