#!/usr/bin/env bash
# =============================================================================
#  port_extras.sh - extras for scripts/port.sh (sourced, functions only)
#
#  Uses helpers and variables from port.sh:
#    log ok warn die is_true get_prop set_prop
#    P_FS B_FS TOOLS_DIR WORK SCRIPT_DIR
#
#  Fungsi:
#    fix_aod_overlay            DevicesAndroidOverlay -> SystemUI DozeService (when the donor has no com.miui.aod)
#    fix_rro_signatures         re-sign v1-only/unsigned static overlays (Android 16+ requires v2/v3), issue #5
#    fix_miui_idmap_policy      patch libmiui_runtime idmap policy + force re-sign the MIUI framework overlays
#    millet_fix                 set ro.millet.netlink to the marble value
#    unlock_device_features     enable extra features in product/etc/device_features/*.xml
#    material_props             HyperOS 4 material props (Advanced textures / Visual style), issue #5
#    disable_setupwizard_pai    skip the Google SetupWizard "More apps" (Play VPA/PAI) step
#    fix_provision_pai_overlay  static RRO on com.android.provision: no Play final hold / PAI-VPA installs
#    extra_props                optional extra reference props, issue #9 (EXTRA_PROPS=off default)
#    hide_ai_key                hide the donor "AI button" Settings entry, issue #6
#    drop_rear_screen           drop the donor rear-screen payload, issue #7
#    drop_autoinstall_packages  drop Play Auto Install (PAI/VPA) stubs and configs (android.autoinstalls.config.*)
#    cellbroadcast_from_base    donor without the cell broadcast receiver -> take the base one, issue #8
#    files_from_base            bootanimation (prebuilts/bootanimation), VoiceTrigger (base A15), light props (HyperOS-Port-Python)
#    rom_branding               "by xiaomi.eu" / "by %s" in About phone -> "by $ROM_AUTHOR" (RRO overlay)
#    ydos_branding              always-on "HyperYDOS" About phone logo (RRO)
#    framework_sigpatch_install  build-time APK signature bypass patch for framework.jar/services.jar/miui-services.jar
# =============================================================================

AOD_FIX=${AOD_FIX:-auto}            # auto | true | false
MILLET_FIX=${MILLET_FIX:-true}
# UNLOCK_FEATURES (default and format) is declared in the port.sh config block.

# ------------------------------------------------------------------ helper APK
# apk_tool d|b <input> <output>  (apktool from the toolkit, then apktool in PATH, then APKEditor.jar)
apk_tool() {
    local mode=$1 in=$2 out=$3 at="$TOOLS_DIR/bin/apktool"
    if [[ -f $at/apktool ]]; then
        chmod +x "$at/apktool" 2>/dev/null || true
        "$at/apktool" "$mode" "$in" -o "$out" -f > "$WORK/apktool.log" 2>&1
    elif command -v apktool >/dev/null; then
        apktool "$mode" "$in" -o "$out" -f > "$WORK/apktool.log" 2>&1
    elif [[ -f $at/APKEditor.jar ]]; then
        java -jar "$at/APKEditor.jar" "$mode" -i "$in" -o "$out" -f > "$WORK/apktool.log" 2>&1
    else
        echo "apktool/APKEditor not found in $at or PATH" > "$WORK/apktool.log"
        return 127
    fi
}

# apk_sign <apk>: zipalign + sign with a test key (in place). A preinstalled
# overlay on system/product does not need the same signature as the target
# (that check applies only to non-preloaded overlays), but Android 16+ rejects
# an overlay that has no v2/v3 signature ("No APK Signature Scheme v2 signature").
# apksigner also writes a v4 sidecar <apk>.idsig; it must NOT be shipped next to a
# system overlay: PackageManager then tries APK Signature Scheme v4, fs-verity fails
# on the image (EACCES) and the whole overlay scan fails.
apk_sign() {
    local apk=$1 ks="$WORK/port_test.jks"
    if ! command -v apksigner >/dev/null; then
        warn "sign: apksigner not found, $(basename "$apk") not signed (overlay may be rejected by PackageManager)"
        return 0
    fi
    if command -v zipalign >/dev/null; then
        zipalign -f -p 4 "$apk" "$apk.al" && mv -f "$apk.al" "$apk" || true
    fi
    if [[ ! -f $ks ]]; then
        keytool -genkeypair -keystore "$ks" -storepass android -keypass android -alias port \
            -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=port" >/dev/null 2>&1 \
            || { warn "sign: keytool failed to create the test key"; return 0; }
    fi
    if apksigner sign --ks "$ks" --ks-pass pass:android --key-pass pass:android \
            --v2-signing-enabled true --v3-signing-enabled true "$apk" >/dev/null 2>&1; then
        rm -f "$apk.idsig"
        ok "sign: $(basename "$apk") signed (test key)"
    else
        rm -f "$apk.idsig"
        warn "sign: apksigner failed for $(basename "$apk")"
    fi
}

# apk_has_sig_block <apk>: 0 when the APK has an APK Signing Block (v2/v3/v3.1).
# Fast check without starting Java: read the EOCD, then the 16 bytes right before
# the central directory (the magic sits at the end of the APK Signing Block).
apk_has_sig_block() {
    python3 - "$1" <<'PY'
import struct, sys
try:
    with open(sys.argv[1], "rb") as fh:
        fh.seek(0, 2)
        size = fh.tell()
        tail_len = min(size, 65557)
        fh.seek(size - tail_len)
        tail = fh.read(tail_len)
        i = tail.rfind(b"PK\x05\x06")
        if i < 0 or i + 22 > len(tail):
            sys.exit(1)
        cd_off = struct.unpack_from("<I", tail, i + 16)[0]
        if cd_off == 0xFFFFFFFF:
            # zip64: the Zip64 EOCD locator sits right before the EOCD
            j = tail.rfind(b"PK\x06\x07", 0, i)
            if j < 0 or j + 20 > len(tail):
                sys.exit(1)
            z_off = struct.unpack_from("<Q", tail, j + 8)[0]
            if z_off + 56 > size:
                sys.exit(1)
            fh.seek(z_off)
            z = fh.read(56)
            if len(z) < 56 or z[:4] != b"PK\x06\x06":
                sys.exit(1)
            cd_off = struct.unpack_from("<Q", z, 48)[0]
        if cd_off < 16 or cd_off > size:
            sys.exit(1)
        fh.seek(cd_off - 16)
        sys.exit(0 if fh.read(16) == b"APK Sig Block 42" else 1)
except OSError:
    sys.exit(1)
PY
}

# ------------------------------------------------------------------ RRO value merge
# merge_overlay_values_from_base <donor_apk> <base_apk> <label>
# Keep the donor APK as the shell (its manifest and resources.arsc structure match the
# A17 framework target), but replace every resource value present in the base overlay
# with the base value, and append base-only resources. Donor-only resources are kept.
# This preserves all base values (including ones unknown in A17) without shipping the
# base A16 resource table as the active RRO.
merge_overlay_values_from_base() {
    local donor=$1 base=$2 label=${3:-overlay}
    local dir="$WORK/overlay_merge_$label" summary
    rm -rf "$dir"
    mkdir -p "$dir"
    if ! apk_tool d "$donor" "$dir/donor"; then
        warn "overlay merge: $label donor decode failed, donor copy kept"; return 0
    fi
    if ! apk_tool d "$base" "$dir/base"; then
        warn "overlay merge: $label base decode failed, donor copy kept"; return 0
    fi
    if ! summary=$(python3 - "$dir/base" "$dir/donor" <<'PY'
import copy
import glob
import os
import sys
import xml.etree.ElementTree as ET

base_dir, donor_dir = sys.argv[1], sys.argv[2]
SKIP = {'public', 'public-group', 'java-symbol', 'add-resource', 'skip', 'eat-comment'}

def values_files(root):
    out = []
    res = os.path.join(root, 'res')
    if not os.path.isdir(res):
        return out
    for d in sorted(glob.glob(os.path.join(res, 'values*'))):
        if os.path.isdir(d):
            for fn in sorted(glob.glob(os.path.join(d, '*.xml'))):
                out.append(fn)
    return out

def key_of(el):
    name = el.get('name')
    if not name or el.tag in SKIP:
        return None
    if el.tag == 'item':
        typ = el.get('type')
        if typ:
            return (typ, name)
    return (el.tag, name)

base_values = {}
for fn in values_files(base_dir):
    try:
        tree = ET.parse(fn)
    except Exception:
        continue
    root = tree.getroot()
    if root.tag != 'resources':
        continue
    for el in list(root):
        key = key_of(el)
        if key is not None:
            base_values[key] = el

found = set()
replaced = 0
for fn in values_files(donor_dir):
    if os.path.basename(fn) == 'public.xml':
        continue
    try:
        tree = ET.parse(fn)
    except Exception:
        continue
    root = tree.getroot()
    if root.tag != 'resources':
        continue
    changed = False
    for idx, el in enumerate(list(root)):
        key = key_of(el)
        if key is None:
            continue
        found.add(key)
        src = base_values.get(key)
        if src is None:
            continue
        new_el = copy.deepcopy(src)
        new_el.tail = el.tail
        root[idx] = new_el
        replaced += 1
        changed = True
    if changed:
        tree.write(fn, encoding='utf-8', xml_declaration=True)

added_keys = [k for k in base_values if k not in found]
if added_keys:
    out = os.path.join(donor_dir, 'res', 'values', 'zz_base_overlay_values.xml')
    os.makedirs(os.path.dirname(out), exist_ok=True)
    if os.path.exists(out):
        tree = ET.parse(out)
        root = tree.getroot()
    else:
        root = ET.Element('resources')
        tree = ET.ElementTree(root)
    for key in added_keys:
        root.append(copy.deepcopy(base_values[key]))
    tree.write(out, encoding='utf-8', xml_declaration=True)

donor_only = len(found - set(base_values))
print(f"replaced={replaced} added={len(added_keys)} donor_only={donor_only}")
PY
); then
        warn "overlay merge: $label value merge failed, donor copy kept"; return 0
    fi
    rm -rf "$dir/donor/original"
    if ! apk_tool b "$dir/donor" "$dir/merged.apk"; then
        warn "overlay merge: $label rebuild failed, donor copy kept"; return 0
    fi
    cp -f "$dir/merged.apk" "$donor"
    ok "overlay merge: $label donor shell + base values ($summary)"
}

# ------------------------------------------------------------------ base overlay value patches
# BaSO4X overlay tweaks applied after overlays_from_base / apply_device_files:
# - MiuiFrameworkResOverlay.apk: set integer green_mountain_eyecare_version=4
#   (the HyperOS 4 eye-care version; the merged base value is 3).
# - AospFrameworkResOverlay.apk: when the port ships com.miui.passwords, point
#   the framework credential provider string/arrays at
#   com.miui.passwords/com.miui.passwords.credential.provider.XiaomiCredentialProviderService
#   instead of the old com.miui.contentcatcher provider.
# Rebuilds the APK with apk_tool; the later idmap/sign steps re-sign it.
patch_base_overlays() {
    local apk dec="$WORK/overlay_patch_dec" out="$WORK/overlay_patch_out.apk" summary logf
    apk=$(find "$P_FS/product" -type f -name "MiuiFrameworkResOverlay.apk" 2>/dev/null | head -n1 || true)
    if [[ -z $apk ]]; then
        log "overlay patch: MiuiFrameworkResOverlay.apk not in the port, eye-care version skipped"
    else
        rm -rf "$dec" "$out"
        logf="$WORK/overlay_patch_eyecare.log"
        if ! apk_tool d "$apk" "$dec"; then
            warn "overlay patch: MiuiFrameworkResOverlay.apk decode failed, overlay kept"
        elif ! summary=$(python3 "$SCRIPT_DIR/overlay_resource_patch.py" eyecare "$dec" 2>"$logf"); then
            warn "overlay patch: $(cat "$logf" 2>/dev/null) (MiuiFrameworkResOverlay.apk kept)"
        elif [[ $summary == changed=0* ]]; then
            ok "overlay patch: $summary"
        else
            rm -rf "$dec/original"
            if ! apk_tool b "$dec" "$out"; then
                warn "overlay patch: MiuiFrameworkResOverlay.apk rebuild failed, overlay kept"
            else
                rm -f "$apk.idsig"
                cp -f "$out" "$apk"
                chmod 0644 "$apk"
                ok "overlay patch: MiuiFrameworkResOverlay.apk $summary"
            fi
        fi
    fi

    apk=$(find "$P_FS/product" -type f -name "AospFrameworkResOverlay.apk" 2>/dev/null | head -n1 || true)
    if [[ -z $apk ]]; then
        log "overlay patch: AospFrameworkResOverlay.apk not in the port, credential provider skipped"
        return 0
    fi
    if ! python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" 2>/dev/null | cut -f1 | grep -qxF com.miui.passwords; then
        log "overlay patch: com.miui.passwords not in the port, AospFrameworkResOverlay credential provider unchanged"
        return 0
    fi
    rm -rf "$dec" "$out"
    logf="$WORK/overlay_patch_credential.log"
    if ! apk_tool d "$apk" "$dec"; then
        warn "overlay patch: AospFrameworkResOverlay.apk decode failed, overlay kept"
    elif ! summary=$(python3 "$SCRIPT_DIR/overlay_resource_patch.py" credential "$dec" 2>"$logf"); then
        warn "overlay patch: $(cat "$logf" 2>/dev/null) (AospFrameworkResOverlay.apk kept)"
    elif [[ $summary == changed=0* ]]; then
        ok "overlay patch: $summary"
    else
        rm -rf "$dec/original"
        if ! apk_tool b "$dec" "$out"; then
            warn "overlay patch: AospFrameworkResOverlay.apk rebuild failed, overlay kept"
        else
            rm -f "$apk.idsig"
            cp -f "$out" "$apk"
            chmod 0644 "$apk"
            ok "overlay patch: AospFrameworkResOverlay.apk $summary"
        fi
    fi
}

# ------------------------------------------------------------------ static RRO signatures
# Android 16/17 PackageManager rejects static overlays that are unsigned or carry
# only a v1 signature: "No APK Signature Scheme v2 signature" (issue #5). The base
# A15 marble overlays copied by overlays_from_base are v1-only, and some donor
# overlays are shipped unsigned (e.g. mi_ext/product/overlay/AICoreConfigOverlay-
# release-unsigned.apk). Preinstalled system/product overlays may use a foreign key
# (only non-preloaded overlays are checked against the target certificate), so any
# overlay lacking an APK Signing Block is re-signed with the port test key.
fix_rro_signatures() {
    local f d n=0 signed=0
    for d in "$P_FS/product/overlay" "$P_FS/mi_ext/product/overlay" "$P_FS/mi_ext/overlay" \
             "$P_FS/system_ext/overlay" "$P_FS/system/overlay" "$P_FS/system/system/overlay"; do
        [[ -d $d ]] || continue
        # a shipped .idsig sidecar makes SystemServer try v4/fs-verity, fail and drop the overlay
        while IFS= read -r -d '' f; do
            rm -f "$f"
            log "overlay sign: removed sidecar ${f#"$P_FS"/}"
        done < <(find "$d" -maxdepth 1 -type f -name '*.idsig' -print0 2>/dev/null)
        while IFS= read -r -d '' f; do
            n=$((n + 1))
            if apk_has_sig_block "$f"; then continue; fi
            log "overlay sign: ${f#"$P_FS"/} has no v2/v3 signature -> signing with the test key"
            apk_sign "$f"
            signed=$((signed + 1))
        done < <(find "$d" -maxdepth 1 -type f -name '*.apk' -print0 2>/dev/null)
    done
    if [[ $signed -eq 0 ]]; then
        log "overlay sign: all $n static overlay(s) already have v2/v3 signatures"
    else
        ok "overlay sign: $signed/$n static overlay(s) re-signed (Android 16+ requires v2/v3)"
    fi
}

# ------------------------------------------------------------------ MIUI idmap policy (Android 17 WebView/GMS)
# libmiui_runtime.so makes zygote build static idmaps for a hardcoded list of MIUI
# overlays with idmap2 policies public+product+signature (0x19). OverlayManagerService
# calculates the fulfilled policy itself: public+product+signature only when the overlay
# signer matches the target framework-ext-res.apk, otherwise public+product (0x09).
# The base framework overlays are re-signed with the port test key (different from the
# Xiaomi framework key), so for them OMS expects 0x09 while zygote created 0x19. OMS
# then rewrites the idmap later in boot; AssetManager.isUpToDate() turns false,
# ResourcesManager logs "Skip appending shared library asset paths..." and WebView/GMS
# die with "Package not found: com.google.android.webview".
#
# Two halves keep zygote and OMS in agreement:
#  1. patch the "signature" idmap2 policy argument in libmiui_runtime.so to "public"
#     (same length, idempotent), so the zygote idmap carries policy 0x09;
#  2. force re-sign the overlays named in libmiui_runtime's hardcoded list with the port
#     test key, so OMS also expects 0x09 even when the shipped copy already had a valid
#     platform v2/v3 signature (e.g. the base MiuiFrameworkTelephonyResOverlay.apk).
# framework-ext-res.apk itself is NOT touched: it is the target and needs its signature
# permissions.
fix_miui_idmap_policy() {
    local f out n=0 resigned=0
    for f in "$P_FS/system_ext/lib64/libmiui_runtime.so" "$P_FS/system_ext/lib/libmiui_runtime.so"; do
        [[ -f $f ]] || continue
        if ! out=$(python3 - "$f" <<'PY'
import sys

path = sys.argv[1]
with open(path, "rb") as fh:
    data = fh.read()
old = b"\x00signature\x00"
new = b"\x00public\x00\x00\x00\x00"
olds = data.count(old)
news = data.count(new)
if olds == 1:
    data = data.replace(old, new, 1)
    with open(path, "wb") as fh:
        fh.write(data)
    print("patched")
elif olds == 0 and news >= 1:
    print("already")
else:
    print(f"unexpected signature={olds} public={news}")
    raise SystemExit(1)
PY
); then
            warn "idmap: ${f#"$P_FS"/} not patched ($out)"
            continue
        fi
        if [[ $out == patched ]]; then
            ok "idmap: ${f#"$P_FS"/} policy signature -> public (matches OMS for test-signed overlays)"
        else
            log "idmap: ${f#"$P_FS"/} already patched"
        fi
        n=$((n + 1))
    done
    [[ $n -gt 0 ]] || log "idmap: libmiui_runtime.so not in the port, skipped"

    local d base
    while IFS= read -r -d '' f; do
        base=$(basename "$f")
        case $base in
            MiuiFrameworkResOverlay.apk|MiuiFrameworkTelephonyResOverlay.apk|\
            MiuiDefaultConfigOverlay.apk|CcmMiuiFrameworkResOverlay.apk|\
            FrameworkExtResCustomizedRegionOverlay.apk|MiuiProcessResOverlay.apk) ;;
            *) continue ;;
        esac
        log "idmap: forcing port test-key re-sign of ${f#"$P_FS"/} (in libmiui_runtime idmap list)"
        apk_sign "$f"
        resigned=$((resigned + 1))
    done < <(
        for d in "$P_FS/product/overlay" "$P_FS/mi_ext/product/overlay" "$P_FS/mi_ext/overlay" \
                 "$P_FS/system_ext/overlay" "$P_FS/system/overlay" "$P_FS/system/system/overlay"; do
            [[ -d $d ]] || continue
            find "$d" -maxdepth 1 -type f -name '*.apk' -print0 2>/dev/null
        done
    )
    if [[ $resigned -gt 0 ]]; then
        ok "idmap: $resigned MIUI framework overlay(s) re-signed with the port test key"
    else
        log "idmap: no MIUI framework overlay from the libmiui_runtime list in the port"
    fi
}

# ------------------------------------------------------------------ AOD
# The marble DevicesAndroidOverlay points to com.miui.aod/...DozeService. If the donor ROM
# does not ship com.miui.aod, that component is missing -> AOD/doze breaks. Toraidl switches
# to the SystemUI DozeService. Auto mode: patch only when needed.
fix_aod_overlay() {
    local apk pkgs dec out n=0 f
    if [[ $AOD_FIX == false ]]; then log "AOD: disabled (AOD_FIX=false)"; return 0; fi
    apk=$(find "$P_FS/product" -type f -name DevicesAndroidOverlay.apk 2>/dev/null | head -n1 || true)
    if [[ -z $apk ]]; then log "AOD: DevicesAndroidOverlay.apk not in the port, skipped"; return 0; fi

    if ! python3 - "$apk" 2>/dev/null <<'PY'
import sys, zipfile
needle = "com.miui.aod.doze.DozeService"
data = zipfile.ZipFile(sys.argv[1]).read("resources.arsc")
sys.exit(0 if needle.encode() in data or needle.encode("utf-16-le") in data else 1)
PY
    then
        log "AOD: overlay does not reference the com.miui.aod DozeService, no patch needed"
        return 0
    fi

    if [[ $AOD_FIX == auto ]]; then
        pkgs=$(python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" | cut -f1 || true)
        if grep -qx 'com.miui.aod' <<< "$pkgs"; then
            ok "AOD: donor has com.miui.aod, the marble overlay is used as-is (AOD_FIX=true to force a patch)"
            return 0
        fi
        log "AOD: donor has no com.miui.aod -> overlay pointed at the SystemUI DozeService"
    fi

    # HyperOS 2/3: doze lives in SystemUI as com.android.keyguard.doze.MiuiDozeService
    # (HyperOS-Port-Python); older SystemUI: com.android.systemui.doze.DozeService (hyperos_port)
    local target=com.android.systemui/com.android.systemui.doze.DozeService sui
    sui=$(find "$P_FS/system_ext" "$P_FS/product" -type f \( -name 'MiuiSystemUI.apk' -o -name 'SystemUI.apk' \) 2>/dev/null | head -n1 || true)
    if [[ -n $sui ]] && python3 - "$sui" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
sys.exit(0 if any(b"Lcom/android/keyguard/doze/MiuiDozeService;" in z.read(n) for n in z.namelist() if n.endswith(".dex")) else 1)
PY
    then target=com.android.systemui/com.android.keyguard.doze.MiuiDozeService; fi
    log "AOD: doze target = $target"
    dec="$WORK/aod_overlay"; out="$WORK/DevicesAndroidOverlay.patched.apk"
    rm -rf "$dec" "$out"
    if ! apk_tool d "$apk" "$dec"; then
        tail -n 15 "$WORK/apktool.log" >&2
        warn "AOD: overlay decode failed, marble overlay kept"; return 0
    fi
    while IFS= read -r f; do
        sed -i "s|com\.miui\.aod/com\.miui\.aod\.doze\.DozeService|$target|g" "$f"
        n=$((n + 1))
    done < <(grep -rlF 'com.miui.aod.doze.DozeService' "$dec" --include='*.xml' 2>/dev/null || true)
    if [[ $n -eq 0 ]]; then
        warn "AOD: DozeService string not found in the decoded XML, overlay kept"; return 0
    fi
    if ! apk_tool b "$dec" "$out"; then
        tail -n 15 "$WORK/apktool.log" >&2
        warn "AOD: overlay rebuild failed, marble overlay kept"; return 0
    fi
    apk_sign "$out"
    cp -f "$out" "$apk"
    ok "AOD: $(basename "$apk") patched ($n XML files), DozeService -> $target"
}

# ------------------------------------------------------------------ Millet
# ro.millet.netlink = the netlink number the kernel registers for Millet (app freezing).
# Must match the kernel in use. Set to the marble value, and removed from other donor
# partitions so nothing overrides it (load order: system -> system_ext -> vendor -> odm -> product -> mi_ext).
# The marble base normally defines it; if it is missing, fall back to 31 like
# BaSO4X/marble_rom_build instead of keeping the donor value.
millet_fix() {
    local key=ro.millet.netlink val="" src="" f old fallback=false
    is_true "$MILLET_FIX" || { log "Millet: disabled (MILLET_FIX=false)"; return 0; }
    for f in "$B_FS/product/etc/build.prop" "$B_FS/vendor/build.prop" "$B_FS"/odm/etc/*build.prop; do
        [[ -f $f ]] || continue
        val=$(get_prop "$f" "$key")
        if [[ -n $val ]]; then src=${f#"$B_FS"/}; break; fi
    done
    if [[ -z $val ]]; then
        val=31
        fallback=true
    fi
    old=$(cat "$P_FS/system/system/build.prop" "$P_FS/system_ext/etc/build.prop" \
              "$P_FS/product/etc/build.prop" "$P_FS/mi_ext/etc/build.prop" 2>/dev/null \
          | sed -n "s/^${key//./\\.}=//p" | tail -n1 || true)
    for f in "$P_FS/system/system/build.prop" "$P_FS/system_ext/etc/build.prop" "$P_FS/mi_ext/etc/build.prop"; do
        if [[ -f $f ]]; then sed -i "/^${key//./\\.}=/d" "$f"; fi
    done
    set_prop "$P_FS/product/etc/build.prop" "$key" "$val"
    if [[ $fallback == true ]]; then
        ok "Millet: $key = $val (fallback default; not in the marble base product/vendor/odm; donor: ${old:-empty})"
    else
        ok "Millet: $key = $val (from base $src; donor: ${old:-empty})"
    fi
    log "Millet: with a custom BOOT_IMG kernel, this value must match the netlink that kernel registers"
}

# ------------------------------------------------------------------ device_features
unlock_device_features() {
    local d="$P_FS/product/etc/device_features" out
    local feats=${UNLOCK_FEATURES:-}
    case ${feats,,} in
        ""|none|off|false) log "device_features: UNLOCK_FEATURES=${feats:-empty}, skipped"; return 0 ;;
    esac
    if [[ ! -d $d ]]; then warn "device_features: $d does not exist, skipped"; return 0; fi
    # shellcheck disable=SC2086  # the spec list is intentionally split
    if ! out=$(python3 "$SCRIPT_DIR/device_features_unlock.py" "$d" $feats 2>&1); then
        printf '    %s\n' "$out" >&2
        warn "device_features: unlock failed, files left unchanged"
        return 0
    fi
    while IFS= read -r f; do printf '    %s\n' "$f"; done <<< "$out"
    ok "device_features: unlock done (UNLOCK_FEATURES)"
}

# ------------------------------------------------------------------ material UI (issue #5)
# HyperOS 4 Settings only shows "Advanced textures" when
# persist.sys.background_blur_supported=true, and "Visual style" when
# persist.sys.bionic_material_supported=true; miuix HyperMaterialUtils also reads
# background_blur_status_default / background_blur_version / advanced_visual_release.
# The donor ROM does not ship these props, so both toggles are missing. They are
# persist.* props: the build.prop value applies on a clean /data and is stored in
# /data/property afterwards, so an update keeps the value it already had.
MATERIAL_PROPS=${MATERIAL_PROPS:-auto}     # auto = Android 16+ donor with a blur-capable base | true | false
SETUPWIZARD_PAI_FIX=${SETUPWIZARD_PAI_FIX:-true}  # true | false: hide the SetupWizard "More apps" (Play VPA/PAI) step
PROVISION_PAI_FIX=${PROVISION_PAI_FIX:-true}      # true | false: static RRO on com.android.provision (no Play final hold / PAI-VPA installs)
AI_KEY_FIX=${AI_KEY_FIX:-auto}             # auto = marble only: hide the donor "AI button" Settings entry
CELLBROADCAST_FROM_BASE=${CELLBROADCAST_FROM_BASE:-auto}  # auto = donor without the cell broadcast receiver -> take the base one
EXTRA_PROPS=${EXTRA_PROPS:-off}            # off (default) | true: append the optional extra props (issue #9)

# set_port_prop KEY VALUE [TARGET]: write KEY=VALUE into TARGET (default
# product/etc/build.prop) and keep every other build.prop that already carries KEY in
# sync. ro.* and persist.* props are write-once, so a stale value in an earlier
# partition would otherwise win.
set_port_prop() {
    local key=$1 val=$2 target=${3:-$P_FS/product/etc/build.prop} ek ev f rel n=0 roots
    ek=${key//./\\.}
    ev=${val//\\/\\\\}; ev=${ev//&/\\&}; ev=${ev//|/\\|}
    roots=("$P_FS/system" "$P_FS/system_ext" "$P_FS/product" "$P_FS/mi_ext")
    if [[ -n ${B_FS:-} ]]; then roots+=("$B_FS/vendor" "$B_FS/odm"); fi
    while IFS= read -r -d '' f; do
        grep -qE "^[[:space:]]*${ek}=" "$f" || continue
        [[ $(get_prop "$f" "$key") == "$val" ]] && continue
        sed -i -E "s|^[[:space:]]*${ek}=.*|$key=$ev|" "$f"
        rel=${f#"$P_FS"/}
        if [[ -n ${B_FS:-} ]]; then rel=${rel#"$B_FS"/}; fi
        ok "prop: $key=$val in $rel"
        n=$((n + 1))
    done < <(find "${roots[@]}" -type f -name '*build.prop' -print0 2>/dev/null)
    if [[ -f $target && $(get_prop "$target" "$key") != "$val" ]]; then
        set_prop "$target" "$key" "$val"
        rel=${target#"$P_FS"/}
        if [[ -n ${B_FS:-} ]]; then rel=${rel#"$B_FS"/}; fi
        ok "prop: $key=$val in $rel"
        n=$((n + 1))
    fi
    [[ $n -gt 0 ]] || log "prop: $key is already $val"
}

# sync_security_patch: the framework (system) and the vendor blobs show one
# security patch date. The vendor comes from the base, so
# ro.vendor.build.security_patch would keep the base date while
# ro.build.version.security_patch shows the donor's. Copy the donor value into
# every build.prop that defines the vendor key.
sync_security_patch() {
    local val target
    val=$(get_prop "$P_FS/product/etc/build.prop" ro.build.version.security_patch)
    [[ -n $val ]] || val=$(get_prop "$P_FS/system/system/build.prop" ro.build.version.security_patch)
    if [[ -z $val ]]; then
        warn "security patch: ro.build.version.security_patch not found -> vendor date left as is"
        return 0
    fi
    target="$P_FS/vendor/build.prop"
    [[ -f $target ]] || target="$B_FS/vendor/build.prop"
    set_port_prop ro.vendor.build.security_patch "$val" "$target"
    ok "security patch: vendor date -> $val (same as ro.build.version.security_patch)"
}

# ------------------------------------------------------------------ SetupWizard "More apps" (PAI/VPA)
# During the first setup Google SetupWizard (com.google.android.setupwizard) runs its
# PaiWrapper step: it binds Play Store's Play Setup service and launches
# com.android.vending/com.google.android.finsky.setupui.VpaSelectionOptionalStepActivity
# ("More apps" / "Apps will be downloaded over Wi-Fi", strings come from Phonesky).
# The app list is not stored in the ROM: it is a Google Play virtual-preload (VPA)
# response for the device fingerprint (POCO/marble_id/marble), cached by Play Store in
# /data/data/com.android.vending/files/finsky/shared/pai_response_valuestore.pb.
# PaiWrapper checks the flag show_pai_screen_in_main_flow (default true). It reads the
# SetupWizard "phenotype" prefs string first and, when absent (the normal clean /data
# case), falls back to SystemProperties setupwizard.feature.<flag>; the
# SuggestedActionsActivity check uses the same flag. Setting the property to 0 makes
# SetupWizard skip the step, so the screen never appears and nothing is offered for
# download. No ro./persist. prefix is needed: the property is loaded from build.prop
# on every boot (like the other setupwizard.feature.* props in mi_ext/etc/build.prop).
# Hiding the screen alone does NOT stop Play Store: see fix_provision_pai_overlay.
disable_setupwizard_pai() {
    local mode=${SETUPWIZARD_PAI_FIX,,} key=setupwizard.feature.show_pai_screen_in_main_flow
    case $mode in
        ""|true|1|yes|on) ;;
        false|0|no|off)
            log "setupwizard PAI: disabled (SETUPWIZARD_PAI_FIX=$SETUPWIZARD_PAI_FIX)"
            return 0 ;;
        *)
            warn "setupwizard PAI: SETUPWIZARD_PAI_FIX '$SETUPWIZARD_PAI_FIX' unknown (true|false), skipped"
            return 0 ;;
    esac
    if [[ ! -f $P_FS/product/etc/build.prop ]]; then
        warn "setupwizard PAI: $P_FS/product/etc/build.prop does not exist, skipped"
        return 0
    fi
    set_port_prop "$key" 0
    ok "setupwizard PAI: hidden ($key=0: no \"More apps\" VPA/PAI screen during setup)"
}

# ------------------------------------------------------------------ Provision PAI/VPA overlay
# The real SetupWizard flow scripts live in com.android.provision (Provision.apk,
# res/raw/wizard_script_*.xml), NOT in com.google.android.setupwizard: WizardManager
# loads them through PackageManager.getResourcesForApplication("com.android.provision")
# (scriptUri=android.resource://com.android.provision/raw/wizard_script_*), so an RRO
# on SetupWizard does nothing.
# Play Store's "required preload" apps (Files, Google Pay, Find My Device, ...) are
# installed by the Play Setup final hold: GoogleRestore's finish_restore action binds
# PlaySetupServiceV2.runFinalHold and SetupWizard's final_hold action does the same;
# both start VpaService (installdefault/installrequired), which installs the server
# list from PreloadsResponse regardless of the hidden "More apps" screen and the
# removed autoinstalls stub.
# A static RRO on com.android.provision (package com.magicporter.paifix, targetSdk 37)
# replaces the five scripts and drops only the wizard:uri attribute from the
# finish_restore/final_hold/usb_migration_final_hold/final_hold_before_work_setup
# WizardAction tags. Those actions become no-ops (no intent -> default result /
# next action), so runFinalHold is never called and nothing is auto-installed.
# GoogleRestore stays installed; SetupWizard/Play Store APKs are untouched.
# NOTE: the deferred PAI notification after setup is a separate Play Store hygiene
# job (DeferredVpaNotificationHygieneJob); it only offers the apps and is not
# triggered by these scripts.
fix_provision_pai_overlay() {
    local mode=${PROVISION_PAI_FIX,,} apk="" dir out jar="" summary
    case $mode in
        ""|true|1|yes|on) ;;
        false|0|no|off)
            log "provision PAI: disabled (PROVISION_PAI_FIX=$PROVISION_PAI_FIX)"
            return 0 ;;
        *)
            warn "provision PAI: PROVISION_PAI_FIX '$PROVISION_PAI_FIX' unknown (true|false), skipped"
            return 0 ;;
    esac
    apk="$P_FS/system_ext/priv-app/Provision/Provision.apk"
    if [[ ! -f $apk ]]; then
        apk=$(find "$P_FS" -type f -name 'Provision.apk' -print -quit 2>/dev/null || true)
    fi
    if [[ -z $apk || ! -f $apk ]]; then
        log "provision PAI: Provision.apk (com.android.provision) not in the port, skipped"
        return 0
    fi
    if [[ $(python3 "$SCRIPT_DIR/apk_index.py" --apk "$apk" 2>/dev/null || true) != com.android.provision ]]; then
        warn "provision PAI: $apk is not com.android.provision, skipped"
        return 0
    fi
    dir="$WORK/provision_pai_overlay"
    out="$WORK/ProvisionPaiFix.apk"
    rm -rf "$dir" "$out"
    mkdir -p "$dir"
    local args=()
    # apktool.jar bundles prebuilt/linux/aapt2 + prebuilt/android-framework.jar
    for jar in "${APKTOOL_JAR:-}" "$TOOLS_DIR/bin/apktool/apktool.jar" \
               "$TOOLS_DIR/bin/fwtools/apktool.jar" "$TOOLS_DIR/bin/apktool.jar"; do
        if [[ -n $jar && -f $jar ]]; then
            args=(--apktool-jar "$jar")
            break
        fi
        jar=""
    done
    if ! summary=$(python3 "$SCRIPT_DIR/provision_pai_overlay.py" "$apk" "$dir" --out "$out" \
                       ${args[@]+"${args[@]}"} 2>"$WORK/provision_pai_overlay.log"); then
        warn "provision PAI: overlay build failed, skipped: $(tail -n 3 "$WORK/provision_pai_overlay.log" 2>/dev/null | tr '\n' ' ')"
        return 0
    fi
    if [[ ! -f $out ]]; then
        warn "provision PAI: overlay build produced no APK, skipped"
        return 0
    fi
    apk_sign "$out"
    mkdir -p "$P_FS/product/overlay"
    cp -f "$out" "$P_FS/product/overlay/ProvisionPaiFix.apk"
    rm -f "$P_FS/product/overlay/ProvisionPaiFix.apk.idsig"
    ok "provision PAI: product/overlay/ProvisionPaiFix.apk (com.magicporter.paifix -> com.android.provision; $summary)"
}

material_props() {
    local mode=${MATERIAL_PROPS,,} sdk blur kv
    case $mode in
        ""|auto) mode=auto ;;
        true|1|yes) mode=true ;;
        false|0|no|off) log "material props: disabled (MATERIAL_PROPS=$MATERIAL_PROPS)"; return 0 ;;
        *) warn "material props: MATERIAL_PROPS '$MATERIAL_PROPS' unknown (auto|true|false), using auto"; mode=auto ;;
    esac
    sdk=$(get_prop "$P_FS/system/system/build.prop" ro.build.version.sdk)
    if [[ $mode == auto && ${sdk:-0} -lt 36 ]]; then
        log "material props: donor API ${sdk:-unknown} < 36, the HyperOS 4 material toggles do not exist there, skipped"
        return 0
    fi
    # the toggles only make sense when the display stack can actually blur: the base
    # vendor owns ro.surface_flinger.supports_background_blur (prop_merge keeps it)
    blur=$(base_hw_prop ro.surface_flinger.supports_background_blur)
    if [[ $mode == auto && ( ${blur,,} == 0 || ${blur,,} == false ) ]]; then
        warn "material props: the base vendor reports ro.surface_flinger.supports_background_blur=$blur -> the toggles would appear without a working blur, skipped (MATERIAL_PROPS=true forces it)"
        return 0
    fi
    if [[ ! -f $P_FS/product/etc/build.prop ]]; then
        warn "material props: $P_FS/product/etc/build.prop does not exist, skipped"
        return 0
    fi
    for kv in persist.sys.background_blur_supported=true \
              persist.sys.background_blur_status_default=true \
              persist.sys.background_blur_version=2 \
              persist.sys.advanced_visual_release=4 \
              persist.sys.bionic_material_supported=true; do
        set_port_prop "${kv%%=*}" "${kv#*=}"
    done
    ok "material props: Advanced textures + Visual style enabled (donor API ${sdk:-unknown}, base blur=${blur:-unset})"
}

# ------------------------------------------------------------------ Extra props (issue #9)
# A conservative subset of the optional extra build.prop tweaks (from the
# reference CraftyOS RC1.0 list and Prop.txt): scheduler/affinity/minfree, perf
# HAL / input boost, audio HIFI/offload/capabilities, media feature flags,
# Bluetooth A2DP/codec/profile capabilities, lightweight UX/clipboard/IME/touch
# props, and the haptics flags. Off by default; EXTRA_PROPS=true (or the
# workflow input extra_props) applies the whole subset, EXTRA_PROPS=all also
# applies every remaining Prop.txt prop except the logging/telemetry ones
# and the requested render/sf props that are explicitly excluded.
# Two render props are included on explicit request: debug.hwui.renderer=skiagl
# and debug.renderengine.backend=skiaglthreaded (Prop.txt ships the Vulkan
# values instead; the SkiaGL ones are a rendering trade-off the requester picked).
# Deliberately NOT included, because they are flagged "not recommended" in issue
# #9 or change a system limit/security/display behaviour:
#   ro.control_privapp_permissions=log, debug.sf.hw, debug.egl.hw,
#   debug.hwui.use_hint_manager, persist.sys.enable_templimit=false,
#   and the requested render/sf props (debug.hwui.render_dirty_regions,
#   debug.hwui.disable_vsync, debug.sf.disable_client_composition_cache,
#   debug.sf.auto_latch_unsignaled, the debug.sf.* duration props,
#   vendor.debug.sf.*), which the requester asked to drop from the list.
#   persist.miui.density_v2=440, persist.sys.shutdown.mode=hibernate,
#   ro.config.hw_quickpoweron, vendor.display.enable_dpps_dynamic_fps=0,
#   ro.vendor.display.cwb.supported, ro.vendor.display.svi,
#   vendor.display.enable_default_color_mode, video.disable.ubwc,
#   audio.safemedia.bypass, the ro.surface_flinger.set_*_timer_ms overrides,
#   and the reference CraftyOS identity/branding props.
extra_props() {
    local mode=${EXTRA_PROPS,,} pp="$P_FS/product/etc/build.prop"
    local vb="$B_FS/vendor/build.prop" ob="" vendor_ok=1
    local kv k v target n=0
    case $mode in
        ""|off|false|0|no) log "extra props: disabled (EXTRA_PROPS=${EXTRA_PROPS:-off})"; return 0 ;;
        true|on|1|yes) ;;
        all) ;;
        *) warn "extra props: EXTRA_PROPS '$EXTRA_PROPS' unknown (off|true|all), keeping off"; return 0 ;;
    esac
    if [[ ! -f $pp ]]; then warn "extra props: $pp does not exist, skipped"; return 0; fi
    if [[ ! -f $vb ]]; then warn "extra props: $vb does not exist, vendor props will be skipped"; vendor_ok=0; fi
    ob=$(find "$B_FS/odm" -maxdepth 2 -type f -name '*build.prop' 2>/dev/null | head -n1 || true)
    local props=(
        # performance / scheduler / memory -> product
        "persist.sys.miui_animator_sched.sched_threads=2"
        "persist.sys.miui.sf_cores=4-7"
        "ro.miui.affinity.sfui=4-6"
        "ro.miui.affinity.sfre=4-6"
        "ro.miui.affinity.sfuireset=0-6"
        "persist.sys.minfree_def=73728,92160,110592,154832,482560,579072"
        "persist.sys.minfree_6g=73728,92160,110592,258048,663552,903168"
        "persist.sys.minfree_8g=73728,92160,110592,387072,1105920,1451520"
        "dalvik.vm.image-dex2oat-threads=8"
        "dalvik.vm.image-dex2oat-filter=speed"
        # CPU / input boost / perf HAL -> vendor
        "vendor.mm.enable.qcom_parser=16776951"
        "persist.vendor.display.miui.composer_boost=4-7"
        "persist.vendor.qti.input_boost_freq=0:1382400 4:1804800 7:2016000"
        "persist.vendor.qti.input_boost_ms=120"
        "vendor.perf.gesture_fling_boost.enable=true"
        "persist.vendor.cpucore.device_level=3"
        "ro.vendor.qti.soc_name=sm7475"
        "ro.vendor.qti.soc_model=SM7475"
        # audio -> vendor (ro.vendor.audio.* / vendor.audio.*) and product (the rest)
        "ro.vendor.audio.sfx.harmankardon=1"
        "ro.vendor.audio.speaker.surround.boost=110"
        "ro.vendor.audio.surround.support=true"
        "ro.vendor.audio.vocal.support=true"
        "ro.vendor.audio.bass.enhancer.enable=true"
        "ro.vendor.audio.virtualizer.enable=true"
        "ro.vendor.audio.volume.modeler.enable=true"
        "ro.vendor.audio.scenario.support=true"
        "ro.vendor.audio.voice.volume.boost=none"
        "ro.vendor.audio.ring.filter=false"
        "ro.audio.hifi=true"
        "persist.audio.hifi=true"
        "persist.audio.hifi.volume=87"
        "audio.offload.enable=true"
        "audio.offload.pcm.enable=true"
        "audio.offload.pcm.16bit.enable=true"
        "audio.offload.pcm.24bit.enable=true"
        "audio.offload.gapless.enabled=false"
        "vendor.audio.offload.buffer.size.kb=64"
        "aaudio.mmap_policy=2"
        # haptics -> odm (ro.odm.*) and product
        "ro.odm.mm.vibrator.audio_haptic_support=true"
        "sys.haptic.media=true"
        "sys.haptic.lowPowerMode=true"
        "sys.haptic.onetrack=true"
        # reviewed safe additions from the reference Prop.txt: media/audio
        # capabilities, HIFI/offload/decoder/spatial/USB audio
        "audio.offload.disable=false"
        "audio.deep_buffer.media=true"
        "audio.safx.pbe.enabled=true"
        "audio.safx.pbe.hd=true"
        "persist.vendor.audio.hifi=true"
        "persist.vendor.audio.hifi.mode=1"
        "persist.vendor.audio.hifi.volume=1"
        "persist.vendor.audio.hires=true"
        "persist.vendor.audio.spk.stereo=1"
        "persist.vendor.audio.spk.stereo.wide=1"
        "persist.vendor.audio.spk.stereo.virtualizer=1"
        "persist.vendor.audio.spk.surround.enable=1"
        "persist.vendor.audio.spk.stage.width=5"
        "persist.vendor.audio.spk.stage.depth=3"
        "persist.vendor.audio.drc.enable=true"
        "persist.vendor.audio.drc.mode=2"
        "persist.vendor.audio.drc.boost=5"
        "persist.vendor.audio.adaptive.drc=true"
        "persist.vendor.audio.limiter.enable=false"
        "persist.vendor.audio.noise.reduction=true"
        "persist.vendor.audio.anti.distortion=true"
        "persist.vendor.audio.hw.resample.quality=5"
        "ro.audio.samplerate=192000"
        "ro.vendor.audio.sdk.fluencetype=fluencepro"
        "af.fast_track_multiplier=1"
        "audio.offload.video=true"
        "audio.offload.track.enable=true"
        "audio.offload.pcm.32bit.enable=true"
        "aaudio.mmap_exclusive_policy=2"
        "aaudio.hw_burst_min_usec=2000"
        "ro.audio.flinger_standby_time_ms=3000"
        "ro.audio.monitorRotation=true"
        "audio.offload.min.duration.secs=15"
        "ro.audio.spatializer_enabled=true"
        "vendor.audio.hal.output.suspend.supported=false"
        "vendor.audio.flac.sw.decoder.24bit=true"
        "vendor.audio.use.sw.alac.decoder=true"
        "vendor.audio.use.sw.ape.decoder=true"
        "vendor.audio.offload.multiaac.enable=true"
        "vendor.audio.volume.headset.gain.depcal=true"
        "audio.sys.offload.pstimeout.secs=3"
        "ro.vendor.audio.feature.spatial=7"
        "ro.vendor.audio.aiasst.support=true"
        "ro.vendor.audio.sfx.earadj=true"
        "ro.vendor.audio.sfx.scenario=true"
        "ro.vendor.audio.voice.change.support=true"
        "ro.vendor.audio.spk.stereo=true"
        "ro.vendor.audio.voice.change.youme.support=true"
        "ro.vendor.audio.fweffect=true"
        "vendor.audio.feature.a2dp_offload.enable=true"
        "vendor.audio.usb.perio=2000"
        "vendor.audio.usb.out.period_us=2000"
        "vendor.audio.usb.out.period_count=2"
        "ro.vendor.audio.ear.scan.support=true"
        "persist.vendor.audio.sys.a2h_delay_for_a2dp=50"
        "ro.vendor.audio.btsamplerate.adaptive=true"
        "vendor.media.audiohal.btwbs=true"
        # media feature flags
        "ro.vendor.media.video.frc.support=true"
        "ro.vendor.media.video.vpp.support=true"
        # Bluetooth A2DP/codec/profile capabilities
        "persist.bluetooth.a2dp_ldac.default_quality_mode=0"
        "persist.bluetooth.opus.enabled=true"
        "persist.bluetooth.sbc_hd_higher_bitrate=1"
        "ro.bluetooth.a2dp_offload.supported=true"
        "persist.bluetooth.a2dp_offload.cap=sbc-aac-aptx-aptxhd-ldac-lhdc"
        "persist.vendor.btstack.a2dp_offload_cap=sbc-aac-aptx-aptxhd-ldac-lhdc"
        "persist.bluetooth.a2dp.sink.enabled=true"
        "persist.vendor.bt.aac_frm_ctl.enabled=true"
        "persist.vendor.bt.aac_vbr_frm_ctl.enabled=true"
        "bluetooth.profile.a2dp.source.enabled=true"
        "bluetooth.profile.bap.broadcast.assist.enabled=true"
        "bluetooth.profile.bap.broadcast.source.enabled=true"
        "bluetooth.profile.bap.unicast.client.enabled=true"
        "bluetooth.profile.ccp.server.enabled=true"
        "bluetooth.profile.csip.set_coordinator.enabled=true"
        "bluetooth.profile.hap.client.enabled=true"
        "bluetooth.profile.mcp.server.enabled=true"
        "bluetooth.profile.vcp.controller.enabled=true"
        "persist.bluetooth.a2dp_aac_abr.enable=false"
        "persist.bluetooth.bluetooth_audio_hal.disabled=false"
        "persist.bluetooth.dualconnection.supported=true"
        "persist.bt.a2dp.aac_disable=false"
        "persist.bt.a2dp.aptx_hd_disable=false"
        "persist.bt.power.down=false"
        "persist.bt.sbc_hd_enabled=1"
        "persist.service.btui.use_aptx=1"
        "persist.sys.fflag.override.settings_bluetooth_hearing_aid=true"
        "persist.vendor.bt.a2dp.aac_whitelist=false"
        "persist.vendor.bt.splita2dp.44_1_war=true"
        "persist.vendor.qcom.bluetooth.aac_frm_ctl.enabled=true"
        "persist.vendor.qcom.bluetooth.aac_vbr_ctl.enabled=true"
        "persist.vendor.qcom.bluetooth.aptxadaptiver2_1_support=true"
        "persist.vendor.qcom.bluetooth.dualmode_transport_support=true"
        "persist.vendor.qcom.bluetooth.enable.swb=true"
        "persist.vendor.qcom.bluetooth.enable.swbpm=true"
        "persist.vendor.qcom.bluetooth.lossless_aptx_adaptive_le.enabled=true"
        "ro.vendor.bluetooth.csip_qti=true"
        "persist.bluetooth.a2dp_aac.vbr_supported=true"
        "persist.vendor.qcom.bluetooth.aptxadaptiver2_2_support=true"
        # lightweight UX / clipboard / IME / touch props
        "persist.sys.dalvik.multithread=true"
        "ro.miui.support_super_clipboard=true"
        "view.scroll_friction=0.007"
        "persist.sys.support_super_clipboard=1"
        "persist.sys.scrollingcache=disabled"
        "touch.orientationAware=1"
        "persist.sys.dalvik.hyperthreading=true"
        "ro.miui.support_miui_ime_bottom=1"
        # render engine -> product (explicit request: SkiaGL, Prop.txt uses Vulkan)
        "debug.hwui.renderer=skiagl"
        "debug.renderengine.backend=skiaglthreaded"
    )
    local props_all=(
        # only with EXTRA_PROPS=all: every remaining Prop.txt prop, except
        # logging/telemetry props and the requested render/sf props that are
        # explicitly excluded
        "persist.bluetooth.disableabsvol=true"
        "ro.vendor.video_box.version=2"
        "ro.com.google.ime.theme_dir="
        "ro.com.google.ime.theme_file="
        "debug.config.media.video.frc.support=true"
        "debug.config.media.video.aie.support=true"
        "debug.config.media.video.ais.support=true"
        "ro.config.hw_quickpoweron=true"
        "persist.sys.mi_shadow_supported=true"
        "persist.sys.support_view_smoothcorner=true"
        "persist.sys.support_window_smoothcorner=true"
        "ro.miui.backdrop_sampling_enabled=true"
        "enable_blurs_on_windows=1"
        "persist.sys.add_blurnoise_supported=true"
        "persist.sys.background_blur_status_default=true"
        "persist.sys.background_blur_supported=true"
        "persist.sys.sf.disable_blurs=0"
        "ro.launcher.blur.appLaunch=1"
        "ro.miui.has_blur=1"
        "ro.miui.has_real_blur=1"
        "ro.sf.blurs_are_caro=0"
        "sf.blurs_are_expensive=1"
        "ro.sf.blurs_are_expensive=1"
        "ro.surface_flinger.supports_background_blur=1"
        "persist.sys.sf_charge_anim_supported=true"
        "ro.fb.mode=1"
        "debug.enabletriplebuffer=1"
        "persist.sys.enabletriplebuffer=1"
        "debug.qc.hardware=true"
        "com.qc.hardware=true"
        "persist.service.pcsync.enable=0"
        "debug.hwui.empty_window=false"
        "debug.hwui.fps_limit=120"
        "ro.config.enable.hw_accel=true"
        "debug.hwui.fps_divisor=1"
        "debug.hwui.force_hw_accel=true"
        "debug.hwui.render_thread=true"
        "ro.hwui.render_thread=true"
        "ro.zygote.disable_gl_preload=false"
        "debug.hwui.skip_eglmanager_telemetry=1"
        "debug.sf.hw=1"
        "debug.sf.drop_missed_frames=1"
        "debug.sf.use_frame_rate_priority=1"
        "debug.sf.enable_egl_image_tracker=0"
        "debug.sf.enable_gl_backpressure=0"
        "debug.sf.enable_hwc_vds=0"
        "debug.sf.enable_transaction_tracing=false"
        "debug.sf.set_binder_thread_rt=1"
        "debug.sf.treat_170m_as_sRGB=1"
        "persist.sys.stability.miui_fbo_enable=1"
        "persist.sys.hdr_dimmer_support=true"
        "persist.sys.hdr_dimmer_for_video_support=true"
        "ro.surface_flinger.has_HDR_display=true"
        "vendor.display.enable_hdr10_gpu_target=1"
        "persist.sys.hdr_enabled=true"
        "persist.vendor.sys.hdr.enabled=true"
        "ro.vendor.display.hdr.enabled=true"
        "ro.vendor.display.hdr10.enabled=true"
        "ro.vendor.display.hdr10plus.enabled=true"
        "media.mediadrm.hdr=true"
        "media.mediacodec.hdr=true"
        "media.stagefright.hdr=true"
        "ro.vendor.display.hlg.enabled=true"
        "ro.vendor.media.hdr.vivid=true"
        "persist.vendor.media.hdr.vivid=true"
        "debug.config.media.video.dolby_vision_suports=true"
        "ro.hardware.display.dolby_vision=1"
        "ro.media.dolby_vision.support=true"
        "ro.media.dolby_vision.enable=true"
        "ro.media.dolbyvision.support=true"
        "ro.media.dolby_vision=true"
        "ro.system.media.dolby_vision=true"
        "ro.system.feature.dolby_vision=true"
        "ro.media.dolbyvision.property=true"
        "ro.vendor.media.dolby_vision=true"
        "ro.vendor.media.support.dolby_vision=true"
        "ro.vendor.media.dolby_vision_hw=true"
        "vendor.media.video.dolby_vision.enable=true"
        "vendor.media.dolby_vision.support=true"
        "persist.vendor.media.dolby_vision=true"
        "persist.vendor.media.dolby_vision.enabled=1"
        "persist.dolbyvision.force=1"
        "persist.video.hdr.dolbyvision=true"
        "ro.video.dolbyvision.force=true"
        "ro.vendor.display.dolby_vision=true"
        "ro.vendor.media.video.dolby_vision=true"
        "vendor.display.enable_dolbyvision=1"
        "persist.vendor.dolbyvision.enable=true"
        "media.mediadrm.dv=true"
        "media.mediacodec.dv=true"
        "ro.vendor.display.dv.enabled=true"
        "ro.video.dolby_vision_omx=true"
        "persist.sys.usb.config=mtp"
        "dalvik.vm.checkjni=false"
        "ro.kernel.checkjni=0"
        "persist.sys.strictmode.disable=true"
        "persist.sys.report_anr=false"
        "persist.vendor.bluetooth.prefferedrole=master"
        "persist.vendor.btstack.enable.lpa=false"
        "persist.vendor.qcom.bluetooth.a2dp_mcast_test.enabled=false"
        "persist.vendor.qcom.bluetooth.twsp_state.enabled=false"
        "vendor.bluetooth.ldac.abr=false"
        "vendor.btstack.absolute_volume=false"
        "persist.vendor.btstack.absolute_volume=false"
        "persist.vendor.btstack.absvolfeature=false"
    )
    if [[ $mode == all ]]; then props+=( "${props_all[@]}" ); fi
    for kv in "${props[@]}"; do
        k=${kv%%=*}; v=${kv#*=}
        case $k in
            ro.vendor.*|vendor.*|persist.vendor.*) target=$vb ;;
            ro.odm.*) target=${ob:-$vb} ;;
            *) target=$pp ;;
        esac
        if [[ $vendor_ok -eq 0 && $target != "$pp" ]]; then
            warn "extra props: skipped $k (the base has no $vb)"
            continue
        fi
        set_port_prop "$k" "$v" "$target"
        n=$((n + 1))
    done
    ok "extra props: $n applied (EXTRA_PROPS=$EXTRA_PROPS)"
    if [[ $mode == all ]]; then
        log "extra props: all mode: every Prop.txt prop applied except logging/telemetry props and keys whose existing value is preserved"
    else
        log "extra props: not included (not recommended or risky in issue #9 or Prop.txt): privapp=log, debug.* (except the requested SkiaGL render props), logging/telemetry, thermal limit, density, hibernate/fast poweron, dpps, display/HDR/blur/GPU/UI tuning, ubwc, safemedia bypass, absolute-volume overrides, surface_flinger timers, empty Gboard themes, branding"
    fi
}

# ------------------------------------------------------------------ AI key entry (issue #6)
# Settings' settings_headers.xml lists an "AI button" row that is removed only when
# SettingsFeatures.SUPPORT_AI_KEY_FUNCTION is false. That flag comes from the donor
# mi_ext cust feature input_shortcut_support_ai_key, which is true there. marble
# (POCO F5) has no AI key, so the row opens a page for hardware that does not exist.
hide_ai_key() {
    local mode=${AI_KEY_FIX,,} f out
    case $mode in
        ""|auto) mode=auto ;;
        true|1|yes) mode=true ;;
        false|0|no|off) log "ai key: disabled (AI_KEY_FIX=$AI_KEY_FIX)"; return 0 ;;
        *) warn "ai key: AI_KEY_FIX '$AI_KEY_FIX' unknown (auto|true|false), using auto"; mode=auto ;;
    esac
    if [[ $mode == auto && $TARGET_DEVICE != marble ]]; then
        log "ai key: auto only applies to marble (TARGET_DEVICE=$TARGET_DEVICE), skipped"
        return 0
    fi
    local found=0
    while IFS= read -r -d '' f; do
        found=$((found + 1))
        if ! out=$(python3 "$SCRIPT_DIR/device_features_unlock.py" --file "$f" \
                       input_shortcut_support_ai_key:bool:false 2>&1); then
            warn "ai key: editing ${f#"$P_FS"/} failed, left unchanged: $out"
            continue
        fi
        while IFS= read -r line; do printf '    %s\n' "$line"; done <<< "$out"
        if grep -qE '<bool[[:space:]]+name="input_shortcut_support_ai_key"[[:space:]]*>false</bool>' "$f"; then
            ok "ai key: input_shortcut_support_ai_key=false in ${f#"$P_FS"/} (marble has no AI key)"
        else
            log "ai key: ${f#"$P_FS"/} still does not set input_shortcut_support_ai_key=false (the element may use another type), left as is"
        fi
    done < <(find "$P_FS" -type f -path '*/cust_features/device_features.xml' -print0 2>/dev/null)
    if [[ $found -eq 0 ]]; then log "ai key: the donor has no cust_features/device_features.xml, nothing to hide"; fi
}

# ------------------------------------------------------------------ rear screen (issue #7)
# A donor with a second/rear display ships com.xiaomi.subscreencenter. marble has one
# display only, so the app is dead weight (a bound notification listener, a daily
# telemetry alarm, ~19 MB resident) and logs "skip bind: IS_INDEPENDENT_REAR_DEVICE=false".
drop_rear_screen() {
    local d n=0
    # any partition, any of the app/priv-app locations a donor may use
    while IFS= read -r -d '' d; do
        rm -rf "$d"
        ok "rear screen: dropped ${d#"$P_FS"/} (marble has no second display)"
        n=$((n + 1))
    done < <(find "$P_FS" -mindepth 3 -maxdepth 4 -type d -name subscreencenter -print0 2>/dev/null)
    # .../etc/pipeline_infos/com.xiaomi.subscreencenter at any partition depth
    while IFS= read -r -d '' d; do
        rm -rf "$d"
        ok "rear screen: dropped ${d#"$P_FS"/}"
        n=$((n + 1))
    done < <(find "$P_FS" -mindepth 4 -maxdepth 6 -type d \
                  -path '*/etc/pipeline_infos/com.xiaomi.subscreencenter' -print0 2>/dev/null)
    [[ $n -gt 0 ]] || log "rear screen: the donor ships no subscreencenter payload"
}

# ------------------------------------------------------------------ Play Auto Install (PAI/VPA)
# The donor product ships /product/app/PlayAutoInstallStubApp (package
# android.autoinstalls.config.Xiaomi.model). During setup Play Store downloads the
# matching PAI config (replacing the stub with versionCode > 1000) and installs its
# requiredPreload apps (Files, Google Pay, Find My Device, ...) even when
# setupwizard.feature.show_pai_screen_in_main_flow=0 only hides the wizard screen.
# Drop every android.autoinstalls.config.* package folder from the port, plus any
# PlayAutoInstallStubApp folder whose APK manifest cannot be read. The stub alone is
# not enough: Play Store downloads the real config APK; fix_provision_pai_overlay
# blocks the final hold that triggers the installs.
drop_autoinstall_packages() {
    local idx="$WORK/apk_index.tsv" d n=0 pkgs=""
    python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" > "$idx" 2>/dev/null || true
    pkgs=$(awk -F'\t' '$1 ~ /^android\.autoinstalls\.config\./ {print $2}' "$idx" | sort -u || true)
    while IFS= read -r d; do
        [[ -n $d && -d "$P_FS/$d" ]] || continue
        rm -rf "${P_FS:?}/$d"
        ok "autoinstall: dropped $d (Play Auto Install stub/config package)"
        n=$((n + 1))
    done <<< "$pkgs"
    while IFS= read -r -d '' d; do
        rm -rf "$d"
        ok "autoinstall: dropped ${d#"$P_FS"/} (Play Auto Install stub, unreadable manifest)"
        n=$((n + 1))
    done < <(find "$P_FS" -mindepth 3 -maxdepth 6 -type d \
                  \( -path '*/app/PlayAutoInstallStubApp' -o -path '*/priv-app/PlayAutoInstallStubApp' \
                     -o -path '*/data-app/PlayAutoInstallStubApp' \) -prune -print0 2>/dev/null)
    if [[ $n -eq 0 ]]; then
        log "autoinstall: no android.autoinstalls.config.* / PlayAutoInstallStubApp package in the port"
    else
        ok "autoinstall: $n Play Auto Install package(s) removed (PAI/VPA installs prevented)"
    fi
}

# ------------------------------------------------------------------ cell broadcast (issue #8)
# A donor that only ships com.android.cellbroadcastservice (no
# com.android.cellbroadcastreceiver) makes MiuiPhoneUtils throw "Unknown component" and
# emergency alerts cannot arrive. The receiver is a plain privileged app, so the base
# copy (same partition layout) is used when the donor has none.
cellbroadcast_from_base() {
    local mode=${CELLBROADCAST_FROM_BASE,,} pkg=com.android.cellbroadcastreceiver
    local svc=com.android.cellbroadcastservice pid="$WORK/apk_port.tsv" bid="$WORK/apk_base.tsv" rel
    case $mode in
        ""|auto) ;;
        true|1|yes) ;;
        false|0|no|off) log "cellbroadcast: disabled (CELLBROADCAST_FROM_BASE=$CELLBROADCAST_FROM_BASE)"; return 0 ;;
        *) warn "cellbroadcast: CELLBROADCAST_FROM_BASE '$CELLBROADCAST_FROM_BASE' unknown (auto|true|false), using auto" ;;
    esac
    python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" > "$pid" 2>/dev/null || true
    if grep -qxF "$pkg" <(cut -f1 "$pid"); then
        log "cellbroadcast: the donor ships $pkg"; return 0
    fi
    if find "$P_FS" -type f -name '*.apex' -printf '%f\n' 2>/dev/null | grep -qi cellbroadcast; then
        log "cellbroadcast: the donor ships a cell broadcast APEX, the receiver package is not needed from the base"; return 0
    fi
    # a donor with its own receiver under another package name would end up with two
    # receivers for the same broadcasts (duplicate notifications), and the framework
    # still asks for the AOSP component, so only copy when nothing else handles it
    other=$(awk -F'\t' -v p="$pkg" '$1 ~ /cellbroadcastreceiver/ && $1 != p {print $1; exit}' "$pid")
    if [[ -n $other && $mode != true ]]; then
        warn "cellbroadcast: the donor ships $other instead of $pkg; not adding $pkg on top of it (CELLBROADCAST_FROM_BASE=true forces the copy, but expect two receivers then)"
        return 0
    fi
    if ! grep -qxF "$svc" <(cut -f1 "$pid"); then
        warn "cellbroadcast: the donor has neither $svc nor $pkg -> no cell broadcast stack at all, the base receiver alone would not help"
        return 0
    fi
    python3 "$SCRIPT_DIR/apk_index.py" "$B_FS" > "$bid" 2>/dev/null || true
    rel=$(awk -F'\t' -v p="$pkg" '$1 == p {print $2; exit}' "$bid")
    if [[ -z $rel ]]; then
        log "cellbroadcast: the donor has no $pkg and the base ROM has none either -> emergency alerts will not work"
        return 0
    fi
    rm -rf "${P_FS:?}/$rel"
    mkdir -p "$P_FS/$(dirname "$rel")"
    cp -a "$B_FS/$rel" "$P_FS/$rel"
    ok "cellbroadcast: $pkg from the base ($rel); the donor only had the service, emergency alerts need a device test"
    base_privapp_perms "$rel"
}

# ------------------------------------------------------------------ from base (HyperOS-Port-Python)
# replacements.json + props.py toraidl/HyperOS-Port-Python:
# - bootanimation.zip from prebuilts/bootanimation (repo), or BOOT_ANIM override; base copy as last resort
# - VoiceTrigger from the base if base Android < 16 and the donor is HyperOS 3+ (donor VoiceTrigger crashes on A15)
# - drop ro.miui.density.primaryscale (UI scale of the donor screen)
# - ro.miui.cust_erofs=0 if the base does not set it (marble cust is not erofs)
files_from_base() {
    local b p src n=0
    p="$P_FS/product/media/bootanimation.zip"
    src=${BOOT_ANIM:-}
    [[ -n $src ]] || src="$(dirname "$SCRIPT_DIR")/prebuilts/bootanimation/bootanimation.zip"
    if [[ $src =~ ^https?:// ]]; then
        src=$(fetch "$src" "$WORK" bootanimation.zip)
    fi
    if [[ -f $src ]]; then
        mkdir -p "$(dirname "$p")"; cp -f "$src" "$p"
        ok "bootanimation.zip from $src"
    elif [[ -f "$B_FS/product/media/bootanimation.zip" ]]; then
        mkdir -p "$(dirname "$p")"; cp -f "$B_FS/product/media/bootanimation.zip" "$p"
        ok "bootanimation.zip from the base"
    else
        log "bootanimation.zip not found (no $src and no base copy)"
    fi

    bver=$(get_prop "$B_FS/product/etc/build.prop" ro.product.build.version.release); bver=${bver%%.*}
    pver=$(cat "$P_FS/mi_ext/etc/build.prop" "$P_FS/product/etc/build.prop" "$P_FS/system/system/build.prop" 2>/dev/null \
        | sed -n 's/^ro\.mi\.os\.version\.name=//p' | head -n1)
    b=$(find "$B_FS/product" -type d -name VoiceTrigger 2>/dev/null | head -n1 || true)
    if [[ -n $b && ${bver:-0} =~ ^[0-9]+$ && ${bver:-0} -lt 16 && ${pver:-} == OS[3-9]* ]]; then
        while IFS= read -r -d '' d; do rm -rf "$d"; n=$((n + 1)); done < <(find "$P_FS/product" "$P_FS/system_ext" -type d -name VoiceTrigger -print0 2>/dev/null)
        mkdir -p "$P_FS/$(dirname "${b#"$B_FS"/}")"
        cp -a "$b" "$P_FS/${b#"$B_FS"/}"
        ok "VoiceTrigger: from base ${b#"$B_FS"/} (base Android $bver, donor $pver; $n donor copies dropped)"
        if [[ ${b#"$B_FS"/} == */priv-app/* ]]; then base_privapp_perms "${b#"$B_FS"/}"; fi
    fi

    for f in "$P_FS/system/system/build.prop" "$P_FS/system_ext/etc/build.prop" "$P_FS/product/etc/build.prop" "$P_FS/mi_ext/etc/build.prop"; do
        [[ -f $f ]] || continue
        if grep -q '^ro\.miui\.density\.primaryscale=' "$f"; then
            sed -i '/^ro\.miui\.density\.primaryscale=/d' "$f"; log "props: ro.miui.density.primaryscale dropped from ${f#"$P_FS"/}"
        fi
    done
    if [[ -z $(get_prop "$B_FS/product/etc/build.prop" ro.miui.cust_erofs) ]]; then
        set_prop "$P_FS/product/etc/build.prop" ro.miui.cust_erofs 0
        log "props: ro.miui.cust_erofs=0"
    fi
}

# ------------------------------------------------------------------ Branding
# The "by xiaomi.eu" text in About phone -> "by $ROM_AUTHOR". App APKs (Settings etc.) are NOT modified
# (platform signature stays): the string is overridden by a new RRO overlay in product/overlay.
# If the text lives in an overlay APK, that overlay is patched directly and re-signed.
ROM_AUTHOR=${ROM_AUTHOR-Yudharn}                              # default Yudharn; ROM_AUTHOR= (empty) turns the text branding off
BRANDING_FROM=${BRANDING_FROM:-xiaomi.eu}
BRANDING_MATCH=${BRANDING_MATCH:-'(?i)\bby\s+xiaomi\.eu\b'}   # only strings matching this regex are replaced
BRANDING_BUILD_HOST=${BRANDING_BUILD_HOST:-true}              # ro.build.host -> $ROM_AUTHOR ("by <host>" in About phone)

# branding_build_host: ro.build.host -> $ROM_AUTHOR. 0 = changed, 1 = not
branding_build_host() {
    local f old who=${ROM_AUTHOR//[|&\\]/} n=0
    is_true "$BRANDING_BUILD_HOST" || { log "Branding: ro.build.host not changed (BRANDING_BUILD_HOST=false)"; return 1; }
    # the xiaomi.eu anti-port (SystemServerImpl in miui-services.jar) checks the ro.build.host digest:
    # only change the host if that check has been removed, otherwise -> bootloop
    if donor_is_eu && [[ ${EU_SS_OK:-0} != 1 ]]; then
        warn "Branding: xiaomi.eu SystemServerImpl not patched -> ro.build.host NOT changed (the anti-port uses this host, may bootloop)"
        return 1
    fi
    while IFS= read -r -d '' f; do
        old=$(get_prop "$f" ro.build.host)
        [[ -n $old && $old != "$who" ]] || continue
        sed -i "s|^ro\.build\.host=.*|ro.build.host=${who}|" "$f"
        ok "Branding: ${f#"$P_FS"/}: ro.build.host '$old' -> '$who'"; n=$((n + 1))
    done < <(find "$P_FS" -type f -name '*.prop' -print0 2>/dev/null)
    if [[ $n -eq 0 ]]; then log "Branding: ro.build.host not found in the port build.prop"; return 1; fi
    return 0
}

rom_branding() {
    local lf="$WORK/branding.log" out="$WORK/branding" kind a b c apk d o cnt n=0
    local -a args
    if [[ -z $ROM_AUTHOR ]]; then log "Branding: ROM_AUTHOR empty, skipped"; return 0; fi
    # xiaomi.eu Settings builds that line in code: "\nby " + SystemProperties.get("ro.build.host")
    # (MiuiAboutPhoneUtils.getMiuiVersionInCard) -> changing ro.build.host is enough
    if branding_build_host; then n=$((n + 1)); fi
    args=(--needle "$BRANDING_FROM" --match "$BRANDING_MATCH" --author "$ROM_AUTHOR")
    rm -rf "$out"; mkdir -p "$out"
    if ! python3 "$SCRIPT_DIR/rom_branding.py" --root "$P_FS" --out "$out" "${args[@]}" > "$lf" 2>&1; then
        tail -n 5 "$lf" >&2; warn "Branding: scan failed, skipped"; return 0
    fi
    while IFS= read -r a; do log "Branding: $a"; done < <(grep -E '^(FMT|SKIP|ERR)|^HIT .* -> ' "$lf" | head -n 40 || true)

    while read -r kind a b c <&3; do
        if [[ $kind == PATCH ]]; then
            apk="$P_FS/$a"; d="$WORK/branding_dec"; o="$WORK/branding_patched.apk"
            rm -rf "$d" "$o"
            if ! apk_tool d "$apk" "$d"; then tail -n 5 "$WORK/apktool.log" >&2; warn "Branding: decode $a failed"; continue; fi
            cnt=$(python3 "$SCRIPT_DIR/rom_branding.py" --patch-decoded "$d" "${args[@]}" | awk '$1 == "PATCHED" {print $2}')
            if [[ ${cnt:-0} -eq 0 ]]; then warn "Branding: text not found in the decoded output of $a"; continue; fi
            if ! apk_tool b "$d" "$o"; then tail -n 5 "$WORK/apktool.log" >&2; warn "Branding: rebuild of $a failed, left as-is"; continue; fi
            apk_sign "$o"; cp -f "$o" "$apk"
            ok "Branding: $a patched ($cnt strings) -> '$ROM_AUTHOR'"; n=$((n + 1))
        else  # OVERLAY <target> <dir> <count>
            o="$WORK/$(basename "$b").apk"; rm -f "$o"
            if ! apk_tool b "$b" "$o"; then tail -n 5 "$WORK/apktool.log" >&2; warn "Branding: overlay build $a failed"; continue; fi
            apk_sign "$o"
            mkdir -p "$P_FS/product/overlay"
            cp -f "$o" "$P_FS/product/overlay/"; chmod 0644 "$P_FS/product/overlay/${o##*/}"
            ok "Branding: new overlay product/overlay/${o##*/} -> $a ($c strings) -> '$ROM_AUTHOR'"; n=$((n + 1))
        fi
    done 3< <(awk '$1 == "PATCH" || $1 == "OVERLAY"' "$lf")

    if [[ $n -eq 0 ]]; then
        python3 "$SCRIPT_DIR/rom_branding.py" --root "$P_FS" --out "$out" --dex "${args[@]}" > "$lf.dex" 2>&1 || true
        while IFS= read -r a; do log "Branding: $a"; done < <(grep '^DEX' "$lf.dex" | head -n 20 || true)
        branding_probe
        warn "Branding: text '$BRANDING_FROM' / format 'by %s' not found in resources -> not replaced. Send the 'Branding probe' lines from the log for analysis"
    fi
}

# ------------------------------------------------------------------ HyperYDOS About phone brand
# Always on (no input/toggle): About phone shows the "HyperYDOS" logo.
#
# MiuiVersionCard draws the title from drawable/xiaomi_os_logo* (vector XML, not a
# string). The logo is replaced by a static RRO overlay (Settings.apk stays untouched,
# platform signature stays). HyperOS 4 shows ro.miui.cust_incremental as the OS
# version line: the optional rom_version suffix is APPENDED to it (never replaced, so
# the real OS version stays visible). The old "By Yudharn" write there replaced the
# real version ("Versi OS: ByYudharn.D02").
ydos_branding() {
    local src out logf apk dir line ver f v n=0
    local logo_ok=0

    ver=${ROM_VERSION:-}
    if [[ -n $ver ]]; then
        if [[ $ver =~ ^[A-Za-z0-9._-]+$ ]]; then
            while IFS= read -r -d '' f; do
                v=$(get_prop "$f" ro.miui.cust_incremental)
                [[ -n $v && $v != *" ($ver)" ]] || continue
                set_prop "$f" ro.miui.cust_incremental "$v ($ver)"
                log "YDOS branding: rom_version '$ver' appended to ro.miui.cust_incremental in ${f#"$P_FS"/}"
                n=$((n + 1))
            done < <(find "$P_FS" "$B_FS/vendor" "$B_FS/odm" \( -type f -o -type l \) -name '*.prop' -print0 2>/dev/null)
            if [[ $n -gt 0 ]]; then
                ok "YDOS branding: rom_version '$ver' appended to the OS version line ($n file(s))"
            else
                # The donor does not ship the prop: create it from the OS version so
                # the suffix is visible, keeping the real version in the value.
                local target="$P_FS/product/etc/build.prop" osver=""
                [[ -f $target ]] || target="$P_FS/system/system/build.prop"
                osver=$(get_prop "$P_FS/mi_ext/etc/build.prop" ro.mi.os.version.incremental)
                [[ -n $osver ]] || osver=$(get_prop "$target" ro.mi.os.version.incremental)
                [[ -n $osver ]] || osver=$(get_prop "$target" ro.build.version.incremental)
                if [[ -f $target && -n $osver ]]; then
                    osver=${osver#OS}
                    set_prop "$target" ro.miui.cust_incremental "$osver ($ver)"
                    log "YDOS branding: ro.miui.cust_incremental not shipped, created as '$osver ($ver)' in ${target#"$P_FS"/}"
                else
                    log "YDOS branding: rom_version '$ver' set, no ro.miui.cust_incremental and no OS version to build it from"
                fi
            fi
        else
            warn "YDOS branding: rom_version '$ver' is not filename-safe (letters, digits, . _ - only), not appended to the OS version line"
        fi
    fi

    rm -f "$P_FS/product/overlay/YdosSettingsOverlay.apk"
    apk=""
    for dir in "$P_FS/system_ext/priv-app/Settings" "$P_FS/product/priv-app/Settings" \
               "$P_FS/system/priv-app/Settings"; do
        [[ -d $dir ]] || continue
        apk=$(find "$dir" -maxdepth 1 -type f -name '*.apk' 2>/dev/null | head -n1 || true)
        [[ -n $apk ]] && break
    done
    if [[ -z $apk ]]; then
        warn "YDOS branding: Settings.apk not found -> About phone logo NOT changed"
    else
        src="$WORK/ydos_overlay_src"; out="$WORK/YdosSettingsOverlay.apk"; logf="$WORK/ydos_overlay.log"
        rm -rf "$src" "$out"
        if ! python3 "$SCRIPT_DIR/ydos_branding.py" --settings "$apk" --out "$src" --version "$ver" > "$logf" 2>&1; then
            while IFS= read -r line; do log "YDOS branding: $line"; done < "$logf"
            warn "YDOS branding: xiaomi_os_logo drawable not found in ${apk#"$P_FS"/} -> About phone logo NOT changed"
        else
            while IFS= read -r line; do log "YDOS branding: $line"; done < "$logf"
            if ! apk_tool b "$src" "$out"; then
                tail -n 5 "$WORK/apktool.log" >&2 || true
                warn "YDOS branding: overlay build failed -> About phone logo NOT changed"
            else
                apk_sign "$out"
                if [[ -s $out ]] && command -v apksigner >/dev/null 2>&1 && apksigner verify "$out" >/dev/null 2>&1; then
                    mkdir -p "$P_FS/product/overlay"
                    cp -f "$out" "$P_FS/product/overlay/YdosSettingsOverlay.apk"
                    chmod 0644 "$P_FS/product/overlay/YdosSettingsOverlay.apk"
                    ok "YDOS branding: product/overlay/YdosSettingsOverlay.apk -> About phone logo 'HyperYDOS' (Settings.apk untouched)"
                    logo_ok=1
                else
                    warn "YDOS branding: overlay was not signed/verified -> About phone logo NOT changed"
                fi
            fi
        fi
    fi
    # Hard guard: the YDOS brand is part of this port. A build that silently
    # drops it (fork removing the call/overlay/prop) fails here instead of
    # producing an unbranded ROM. See LICENSE.txt (branding condition).
    if [[ $logo_ok -ne 1 ]]; then
        die "YDOS branding: not applied (logo=$logo_ok) - the 'HyperYDOS' About phone brand is mandatory in this port, see LICENSE.txt"
    fi
    ok "YDOS branding: verified (product/overlay/YdosSettingsOverlay.apk)"
}

# ------------------------------------------------------------------ PowerKeeper FPS limits
# FPS Limitations Patcher v4.0 (@kashis_cringey_stuffs, public domain),
# PowerKeeper part only: the build-time dex patch in
# scripts/powerkeeper_fps_fix.py removes the refresh-rate caps, the thermal
# display cap, the battery-saver CPU cap and the exported cloud-test handler.
# Joyose is not patched (it is debloated). auto = patch when PowerKeeper is in
# the port and java + smali are available, true = fail when it cannot patch,
# false = skip.
POWERKEEPER_FPS_FIX=${POWERKEEPER_FPS_FIX:-auto}
powerkeeper_fps_fix() {
    local mode=${POWERKEEPER_FPS_FIX,,} apk bj sj api work logf line res
    case $mode in
        ""|auto) mode=auto ;;
        true|1|yes) mode=true ;;
        false|0|no|off) log "powerkeeper FPS patch: disabled (POWERKEEPER_FPS_FIX=$POWERKEEPER_FPS_FIX)"; return 0 ;;
        *) warn "powerkeeper FPS patch: POWERKEEPER_FPS_FIX '$POWERKEEPER_FPS_FIX' unknown (auto|true|false), using auto"; mode=auto ;;
    esac
    apk=$(find "$P_FS" -type f \( -path '*/priv-app/PowerKeeper/*.apk' -o -path '*/app/PowerKeeper/*.apk' \) 2>/dev/null | head -n1 || true)
    if [[ -z $apk ]]; then
        if [[ $mode == true ]]; then die "powerkeeper FPS patch: PowerKeeper.apk not found in the port"; fi
        log "powerkeeper FPS patch: PowerKeeper.apk not in the port, skipped"; return 0
    fi
    bj="$TOOLS_DIR/bin/apktool/baksmali-3.0.5.jar"
    sj="$TOOLS_DIR/bin/apktool/smali-3.0.5.jar"
    if ! command -v java >/dev/null || [[ ! -f $bj || ! -f $sj ]]; then
        if [[ $mode == true ]]; then die "powerkeeper FPS patch: java / baksmali / smali not available in $TOOLS_DIR/bin/apktool/"; fi
        warn "powerkeeper FPS patch: java / smali not available -> PowerKeeper NOT patched"; return 0
    fi
    api=$(get_prop "$P_FS/system/system/build.prop" ro.build.version.sdk)
    work="$WORK/powerkeeper_fps"; logf="$WORK/powerkeeper_fps.log"
    if ! python3 "$SCRIPT_DIR/powerkeeper_fps_fix.py" --apk "$apk" --baksmali "$bj" --smali "$sj" \
            --api "${api:-34}" --work "$work" > "$logf" 2>&1; then
        cat "$logf" >&2
        if [[ $mode == true ]]; then die "powerkeeper FPS patch: dex patch failed"; fi
        warn "powerkeeper FPS patch: dex patch failed, PowerKeeper left unchanged"; return 0
    fi
    while IFS= read -r line; do log "powerkeeper FPS patch: $line"; done < "$logf"
    res=$(sed -n 's/^RESULT //p' "$logf" | tail -n1)
    case $res in
        patched*)
            apk_sign "$apk"
            # pre-optimized artifacts were built from the old dex
            find "$(dirname "$apk")" -type f \( -name '*.odex' -o -name '*.vdex' -o -name '*.oat' \) -delete 2>/dev/null || true
            ok "powerkeeper FPS patch: PowerKeeper FPS/refresh caps removed (${apk#"$P_FS"/}, re-signed)" ;;
        notfound*)
            if [[ $mode == true ]]; then die "powerkeeper FPS patch: no matching PowerKeeper class/method (version not supported)"; fi
            warn "powerkeeper FPS patch: no matching PowerKeeper class/method, PowerKeeper left unchanged" ;;
        *)
            if [[ $mode == true ]]; then die "powerkeeper FPS patch: unexpected result '${res:-none}'"; fi
            warn "powerkeeper FPS patch: unexpected result '${res:-none}', PowerKeeper left unchanged" ;;
    esac
}

# ------------------------------------------------------------------ Framework signature bypass (build-time)
# Applies the v4.2ApkProtectionRemove smali recipes (from the
# @kashis_cringey_stuffs Magisk module) to the ported ROM's framework.jar,
# services.jar and miui-services.jar at build time. No APK or helper class is
# installed into the ROM; the framework jars are modified directly so signature
# verification is bypassed for sideloaded / updated system apps. Android 15+
# donors use the framework.jar ApkSignatureVerifier recipes; Android 13-14
# donors use the services.jar ParsingPackageUtils/ScanPackageUtils/
# PackageManagerServiceUtils recipes. Requires java + baksmali/smali from the
# toolkit (3.0.5, falling back to the older baksmali.jar/smali.jar when 3.0.5
# crashes on a MIUI dex).
FRAMEWORK_SIGPATCH=${FRAMEWORK_SIGPATCH:-auto}   # auto | true | false

# _sigpatch_android_mode: prints framework (Android 15+), services (Android 13-14),
# unsupported (older) or unknown from the donor system build.prop.
_sigpatch_android_mode() {
    local sdk rel
    sdk=$(get_prop "$P_FS/system/system/build.prop" ro.build.version.sdk)
    if [[ $sdk =~ ^[0-9]+$ ]]; then
        if (( sdk >= 35 )); then echo framework
        elif (( sdk >= 33 )); then echo services
        else echo unsupported
        fi
        return 0
    fi
    rel=$(get_prop "$P_FS/system/system/build.prop" ro.build.version.release)
    rel=${rel%%.*}
    if [[ $rel =~ ^[0-9]+$ ]]; then
        if (( rel >= 15 )); then echo framework
        elif (( rel >= 13 )); then echo services
        else echo unsupported
        fi
        return 0
    fi
    echo unknown
}

# _sigpatch_run <jar> <mode> <workdir> <logfile> [inject_dir]
# Runs framework_sigpatch.py with the toolkit smali 3.0.5 jars and retries with
# the older toolkit baksmali.jar/smali.jar when 3.0.5 fails (smali 3.0.5 can
# throw IndexOutOfBoundsException in DebugInfoCache on some MIUI dexes; the
# older smali assembles them). Prints the RESULT line of the last run.
_sigpatch_run() {
    local jar=$1 m=$2 w=$3 lg=$4 inj=${5:-}
    local bj="$TOOLS_DIR/bin/apktool/baksmali-3.0.5.jar"
    local sj="$TOOLS_DIR/bin/apktool/smali-3.0.5.jar"
    local bj_old="$TOOLS_DIR/bin/apktool/baksmali.jar"
    local sj_old="$TOOLS_DIR/bin/apktool/smali.jar"
    local args=(--jar "$jar" --mode "$m" --work "$w" --baksmali "$bj" --smali "$sj" --api 34)
    [[ -n $inj ]] && args+=(--inject-dir "$inj")
    python3 "$SCRIPT_DIR/framework_sigpatch.py" "${args[@]}" > "$lg" 2>&1 || true
    if grep -q '^RESULT error' "$lg" && [[ -f $bj_old && -f $sj_old ]]; then
        log "Framework signature patch: smali 3.0.5 failed for $(basename "$jar"), retrying with the older toolkit smali" >&2
        args=(--jar "$jar" --mode "$m" --work "$w" --baksmali "$bj_old" --smali "$sj_old" --api 34)
        [[ -n $inj ]] && args+=(--inject-dir "$inj")
        python3 "$SCRIPT_DIR/framework_sigpatch.py" "${args[@]}" > "$lg" 2>&1 || true
    fi
    sed -n 's/^RESULT //p' "$lg" | tail -n1
}

framework_sigpatch_install() {
    local mode=${FRAMEWORK_SIGPATCH,,}
    case $mode in
        ""|auto) mode=auto ;;
        true|1|yes) mode=true ;;
        false|0|no|off)
            log "Framework signature patch: disabled (FRAMEWORK_SIGPATCH=$FRAMEWORK_SIGPATCH)"; return 0 ;;
        *)
            warn "Framework signature patch: FRAMEWORK_SIGPATCH '$FRAMEWORK_SIGPATCH' unknown (auto|true|false), using auto"; mode=auto ;;
    esac
    local bj="$TOOLS_DIR/bin/apktool/baksmali-3.0.5.jar"
    local sj="$TOOLS_DIR/bin/apktool/smali-3.0.5.jar"
    if ! command -v java >/dev/null || [[ ! -f $bj || ! -f $sj ]]; then
        if [[ $mode == true ]]; then
            die "Framework signature patch: FRAMEWORK_SIGPATCH=true but java / baksmali / smali not available in $TOOLS_DIR/bin/apktool/"
        fi
        warn "Framework signature patch: java / smali not available -> framework jars NOT patched (signature verification stays enabled)"
        return 0
    fi
    local sig_mode
    sig_mode=$(_sigpatch_android_mode)
    case $sig_mode in
        framework|services) ;;
        unsupported)
            if [[ $mode == true ]]; then
                die "Framework signature patch: donor Android is older than Android 13; v4.2 recipes need Android 13+"
            fi
            warn "Framework signature patch: donor Android is older than Android 13 -> skipped (FRAMEWORK_SIGPATCH=$FRAMEWORK_SIGPATCH)"
            return 0 ;;
        *)
            if [[ $mode == true ]]; then
                die "Framework signature patch: cannot determine donor Android version from $P_FS/system/system/build.prop"
            fi
            warn "Framework signature patch: cannot determine donor Android version -> skipped (FRAMEWORK_SIGPATCH=$FRAMEWORK_SIGPATCH)"
            return 0 ;;
    esac
    log "Framework signature patch: donor Android mode = $sig_mode (v4.2ApkProtectionRemove recipes)"
    local work="$WORK/framework_sigpatch"; rm -rf "$work"; mkdir -p "$work"
    local jar f patched=0 skipped=0 failed=0 log_line

    # framework.jar: Android 15+ donor recipes (ApkSignatureVerifier)
    if [[ $sig_mode == framework ]]; then
        jar=$(find "$P_FS/system/system/framework" "$P_FS/system/framework" -type f -name framework.jar 2>/dev/null | head -n1 || true)
        if [[ -n $jar ]]; then
            f=$(readlink -f "$jar")
            log_line=$(_sigpatch_run "$f" framework "$work/framework" "$work/framework.log")
            case $log_line in
                patched*) ok "Framework signature patch: framework.jar patched (Android 15+ ApkSignatureVerifier recipe)"; patched=$((patched + 1)) ;;
                already*) log "Framework signature patch: framework.jar already patched"; skipped=$((skipped + 1)) ;;
                notfound*) warn "Framework signature patch: framework.jar target classes not found -> not patched"; failed=$((failed + 1)) ;;
                *) warn "Framework signature patch: framework.jar patch failed (see $work/framework.log)"; failed=$((failed + 1)) ;;
            esac
            # drop stale oat/vdex built from the old jar
            local o
            while IFS= read -r -d '' o; do
                rm -f "$o"; log "Framework signature patch: ${o#"$P_FS"/} dropped (built from the old jar)"
            done < <(find "$(dirname "$jar")/oat" -type f -name 'framework.*' -print0 2>/dev/null || true)
        else
            warn "Framework signature patch: framework.jar not found in the port"
            failed=$((failed + 1))
        fi
    fi

    # services.jar: Android 13-14 donor recipes (ParsingPackageUtils etc.); the
    # vibrator HAL workaround is independent of the donor version.
    jar=$(find "$P_FS/system/system/framework" "$P_FS/system/framework" -type f -name services.jar 2>/dev/null | head -n1 || true)
    if [[ -n $jar ]]; then
        f=$(readlink -f "$jar")
        if [[ $sig_mode == services ]]; then
            log_line=$(_sigpatch_run "$f" services "$work/services" "$work/services.log")
            case $log_line in
                patched*) ok "Framework signature patch: services.jar patched (Android 13-14 ParsingPackageUtils recipe)"; patched=$((patched + 1)) ;;
                already*) log "Framework signature patch: services.jar already patched"; skipped=$((skipped + 1)) ;;
                notfound*) warn "Framework signature patch: services.jar target classes not found -> not patched"; failed=$((failed + 1)) ;;
                *) warn "Framework signature patch: services.jar patch failed (see $work/services.log)"; failed=$((failed + 1)) ;;
            esac
            local o
            while IFS= read -r -d '' o; do
                rm -f "$o"; log "Framework signature patch: ${o#"$P_FS"/} dropped (built from the old jar)"
            done < <(find "$(dirname "$jar")/oat" -type f -name 'services.*' -print0 2>/dev/null || true)
        fi

        # Vibrator HAL instance workaround (issue #4): the base vendor registers
        # AIDL IVibrator/vibratorfeature, the donor framework looks for /default.
        # Only attempted when the vendor manifest really declares that instance,
        # and not when the vendor AIDL bridge (devices/<device>/vendor) already
        # provides IVibrator/default - the framework must use the bridge then.
        # the vendor partition comes from the base: look in B_FS, not P_FS
        if [[ -f $B_FS/vendor/bin/hw/vibrator-bridge ]]; then
            log "Vibrator HAL patch: vendor vibrator-bridge present, services.jar left alone"
        elif grep -rq 'IVibrator/vibratorfeature' "$B_FS/vendor/etc/vintf" 2>/dev/null; then
            log_line=$(_sigpatch_run "$f" vibrator "$work/vibrator" "$work/vibrator.log")
            case $log_line in
                patched*) ok "Vibrator HAL patch: services.jar points at IVibrator/vibratorfeature (Java on/perform path)" ;;
                already*) log "Vibrator HAL patch: already applied" ;;
                notfound*) warn "Vibrator HAL patch: VintfHalVibrator classes not found -> vibration stays dead" ;;
                *) warn "Vibrator HAL patch: failed (see $work/vibrator.log)"; failed=$((failed + 1)) ;;
            esac
        else
            log "Vibrator HAL patch: vendor does not declare IVibrator/vibratorfeature, skipped"
        fi
    else
        if [[ $sig_mode == services ]]; then
            warn "Framework signature patch: services.jar not found in the port"
            failed=$((failed + 1))
        else
            log "Vibrator HAL patch: services.jar not found in the port, skipped"
        fi
    fi

    # miui-services.jar
    jar=$(find "$P_FS/system_ext/framework" "$P_FS/system/system/framework" "$P_FS/system/framework" -type f -name miui-services.jar 2>/dev/null | head -n1 || true)
    if [[ -n $jar ]]; then
        f=$(readlink -f "$jar")
        log_line=$(_sigpatch_run "$f" miui-services "$work/miui-services" "$work/miui-services.log")
        case $log_line in
            patched*) ok "Framework signature patch: miui-services.jar patched"; patched=$((patched + 1)) ;;
            already*) log "Framework signature patch: miui-services.jar already patched"; skipped=$((skipped + 1)) ;;
            notfound*) warn "Framework signature patch: miui-services.jar target classes not found -> not patched"; failed=$((failed + 1)) ;;
            *) warn "Framework signature patch: miui-services.jar patch failed (see $work/miui-services.log)"; failed=$((failed + 1)) ;;
        esac
        local o
        while IFS= read -r -d '' o; do
            rm -f "$o"; log "Framework signature patch: ${o#"$P_FS"/} dropped (built from the old jar)"
        done < <(find "$(dirname "$jar")/oat" -type f -name 'miui-services.*' -print0 2>/dev/null || true)
    else
        log "Framework signature patch: miui-services.jar not found in the port, skipped (non-xiaomi.eu donor)"
    fi

    if [[ $failed -gt 0 ]]; then
        die "Framework signature patch: $failed jar(s) failed, $patched patched, $skipped already patched (see $work)"
    fi
    ok "Framework signature patch: $patched jar(s) patched, $skipped already patched"
}

# branding_probe: find in which code the About phone "by ..." text is built (framework.jar + Settings)
branding_probe() {
    local bj="$TOOLS_DIR/bin/apktool/baksmali-3.0.5.jar" d="$WORK/branding_probe" f dex line
    [[ -f $bj ]] || { log "Branding probe: baksmali not found, skipped"; return 0; }
    rm -rf "$d"; mkdir -p "$d"
    for f in "$P_FS/system/system/framework/framework.jar" \
             "$(find "$P_FS/system_ext/priv-app/Settings" "$P_FS/product/priv-app/Settings" -maxdepth 1 -name '*.apk' 2>/dev/null | head -n1 || true)"; do
        [[ -f $f ]] || continue
        python3 - "$f" "$d/${f##*/}" "$BRANDING_FROM" <<'PY'
import os, re, sys, zipfile
src, out, needle = sys.argv[1:4]
os.makedirs(out, exist_ok=True)
z = zipfile.ZipFile(src)
for n in z.namelist():
    if re.fullmatch(r"classes\d*\.dex", n):
        b = z.read(n)
        if needle.encode() in b or b"ro.build.host" in b:
            open(os.path.join(out, n), "wb").write(b)
PY
        for dex in "$d/${f##*/}"/*.dex; do
            if [[ -f $dex ]]; then java -jar "$bj" d --api 34 "$dex" -o "${dex%.dex}" >/dev/null 2>&1 || true; fi
        done
    done
    while IFS= read -r line; do log "Branding probe: $line"; done < <(
        find "$d" -name '*.smali' -print0 2>/dev/null | xargs -0 -r awk -v n="\"$BRANDING_FROM\"" '
            /^\.method/ {m = $NF}
            index($0, n) || index($0, "\"ro.build.host\"") || index($0, "Landroid/os/Build;->HOST") {
                f = FILENAME; sub(/.*branding_probe\//, "", f)
                gsub(/^[ \t]+/, ""); print f " " m " | " $0
            }' 2>/dev/null | head -n 40 || true)
}
