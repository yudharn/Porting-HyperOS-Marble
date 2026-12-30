#!/usr/bin/env bash
# =============================================================================
#  port_apps.sh - replace specific apps in the ported ROM with APKs from URLs (build default)
#  (sourced by port.sh; functions only)
#
#  Default (no workflow input/option):
#    MIUISystemUIPlugin -> miui.systemui.plugin (HyperOS 3 or HyperOS 4 bundled APK, always installed)
#    Screenshot (Kashi) -> com.miui.screenshot       (bundled APK, always installed)
#    YOUTUBE_APK        -> com.google.android.youtube            (Morphe YouTube, always installed)
#    YOUTUBE_MUSIC_APK  -> com.google.android.apps.youtube.music (Morphe YouTube Music, always installed)
#    GALLERY_APK        -> com.miui.gallery     (empty = HyperOS 4 donors get GALLERY_OS4_APK, others keep the donor/base gallery)
#    MEDIAEDITOR_APK   -> com.miui.mediaeditor (empty = not installed; debloat removes it)
#    CAMERA_APK        -> com.android.camera   (default Camera 6.7.000070.0)
#
#  APPS_FROM_URL=false turns the URL installs off (MIUISystemUIPlugin is separate and always installed).
#  An empty URL (GALLERY_APK="") = skip just that app.
#  .apk or a bundle (.apkm/.xapk/.apks, base + all splits installed).
#
#  How it works per app:
#    - the app folder with the same package in the ported ROM is found by package name (not folder name),
#      then REPLACED WHOLE (old APK + old libs + oat dropped). If none exists -> created at the default location.
#    - native libs are extracted to <folder>/lib/arm64 (+ arm), like Gboard/Chrome
#    - priv-app: a privapp-permissions allowlist is generated from the APK <uses-permission>s, so
#      privileged permissions of the new version do not crash system_server on boot (enforce)
#  Called AFTER debloat and after the devices/ files, so it wins over both
#  (including MiMediaEditor removed by debloat and MiuiCamera taken from the base).
# =============================================================================

YOUTUBE_APK=${YOUTUBE_APK:-https://github.com/yudharn/YouTube-Patched/releases/download/morphe-v2.7.0-dev.4-yt-21.49.128-ytm-9.50.51-gb-18.8.3.1022711984-p5.1.0/YouTube-21.49.128-Morphe-2.7.0-dev.4-ROOT.apk}
YOUTUBE_MUSIC_APK=${YOUTUBE_MUSIC_APK:-https://github.com/yudharn/YouTube-Patched/releases/download/morphe-v2.7.0-dev.4-yt-21.49.128-ytm-9.50.51-gb-18.8.3.1022711984-p5.1.0/YouTube-Music-9.50.51-Morphe-2.7.0-dev.4-ROOT.apk}
GALLERY_APK=${GALLERY_APK-}
# HyperOS 4 default Gallery (the project's modded global Gallery). GALLERY_APK
# (workflow input gallery_apk_url) still overrides it; other donors keep theirs.
GALLERY_OS4_APK=${GALLERY_OS4_APK:-https://github.com/yudharn/Builder/releases/download/5.10.270-Melt-Rebase-20260915_2014/Gallery-5.4.2.10-0907-global-TECHMUKUL.apk}
MEDIAEDITOR_APK=${MEDIAEDITOR_APK-}
CAMERA_APK=${CAMERA_APK-https://github.com/Yudharmdn/boot-melt-rebase/releases/download/boot-melt-rebase/Camera_6.7.000070.0.apk}
CALENDAR_APK_URL=${CALENDAR_APK_URL-https://github.com/yudharn/Builder/releases/download/5.10.270-Melt-Rebase-20260915_2014/Calendar_G-18.0.13.apk}
SCREENRECORDER_APK_URL=${SCREENRECORDER_APK_URL-https://github.com/yudharn/Builder/releases/download/5.10.270-Melt-Rebase-20260915_2014/Rekam.Layar_4.16.3.9.1.apk}
APPS_FROM_URL=${APPS_FROM_URL:-true}

# check URLs early (called from stage 0 in port.sh), so a 404 shows up before a 20 minute build
apps_check_urls() {
    # Always-installed default apps (independent of APPS_FROM_URL).
    check_url CALENDAR_APK_URL "$CALENDAR_APK_URL"
    check_url SCREENRECORDER_APK_URL "$SCREENRECORDER_APK_URL"
    is_true "$APPS_FROM_URL" || return 0
    check_url YOUTUBE_APK "$YOUTUBE_APK"
    check_url YOUTUBE_MUSIC_APK "$YOUTUBE_MUSIC_APK"
    if [[ -n $GALLERY_APK ]]; then check_url GALLERY_APK "$GALLERY_APK"; fi
    # GALLERY_OS4_APK is only used for HyperOS 4 donors and the donor tree is not
    # extracted yet at this point; it is checked when apps_from_url resolves it.
    if [[ -n $MEDIAEDITOR_APK ]]; then check_url MEDIAEDITOR_APK "$MEDIAEDITOR_APK"; fi
    if [[ -n $CAMERA_APK ]]; then check_url CAMERA_APK "$CAMERA_APK"; fi
    return 0
}

# gallery_source -> "<kind>|<apk URL/path>" (kind user|os4), empty = keep the donor Gallery.
# An explicit GALLERY_APK always wins; a HyperOS 4 donor gets GALLERY_OS4_APK.
gallery_source() {
    local pick major
    if [[ -n ${GALLERY_APK:-} ]]; then printf 'user|%s\n' "$GALLERY_APK"; return 0; fi
    if pick=$(donor_hyperos_major); then
        major=${pick%%|*}
        if [[ $major == 4 && -n ${GALLERY_OS4_APK:-} ]]; then
            printf 'os4|%s\n' "$GALLERY_OS4_APK"
        fi
    fi
}

# apps_extract_libs <apk> <dir> : native libs -> <dir>/lib/arm64 (+ arm); prints the file count
apps_extract_libs() {
    python3 - "$1" "$2" <<'PY'
import os, sys, zipfile
src, dst = sys.argv[1], sys.argv[2]
abis = {"arm64-v8a": "arm64", "armeabi-v7a": "arm"}
n = 0
with zipfile.ZipFile(src) as z:
    for info in z.infolist():
        parts = info.filename.split("/")
        if len(parts) == 3 and parts[0] == "lib" and parts[1] in abis and parts[2].endswith(".so"):
            out = os.path.join(dst, "lib", abis[parts[1]])
            os.makedirs(out, exist_ok=True)
            with open(os.path.join(out, parts[2]), "wb") as f:
                f.write(z.read(info))
            os.chmod(os.path.join(out, parts[2]), 0o644)
            n += 1
print(n)
PY
}

# apps_privapp_allowlist <apk> <pkg> <rel app dir> : allowlist from the APK uses-permission entries
apps_privapp_allowlist() {
    local apk=$1 pkg=$2 dir=$3 etc out n=0 perm
    case $dir in
        system/*) etc="$P_FS/system/system/etc/permissions" ;;
        *)        etc="$P_FS/${dir%%/*}/etc/permissions" ;;
    esac
    mkdir -p "$etc"
    out="$etc/privapp-permissions-${TARGET_DEVICE}-apk-${pkg//./_}.xml"
    {
        printf '<?xml version="1.0" encoding="utf-8"?>\n<!-- generated by port.sh from the APK <uses-permission>s (port_apps.sh) -->\n<permissions>\n'
        printf '    <privapp-permissions package="%s">\n' "$pkg"
        while IFS= read -r perm; do
            [[ $perm =~ ^[A-Za-z0-9_.]+$ ]] || continue
            printf '        <permission name="%s"/>\n' "$perm"
        done < <(python3 "$SCRIPT_DIR/apk_perms.py" "$apk")
        printf '    </privapp-permissions>\n</permissions>\n'
    } > "$out"
    chmod 0644 "$out"
    n=$(grep -c '<permission name=' "$out" || true)
    if [[ ${n:-0} -gt 0 ]]; then
        ok "Apps: privapp allowlist $pkg: $n permissions -> ${out#"$P_FS"/}"
    else
        warn "Apps: $pkg requests no permissions? empty allowlist created (${out#"$P_FS"/})"
    fi
}

# apps_install <label> <expected package> <url/path> <default folder>
apps_install() {
    local label=$1 want=$2 url=$3 def=$4
    local src tmp kind apk pkg idx="$WORK/apps/port_index.tsv" dir name old=0 new nlib d
    local -a dirs=()
    # Read by callers that must not silently keep the old app (HyperOS 4 Gallery).
    APPS_INSTALL_SKIPPED=0

    src=$(fetch "$url" "$WORK/dl" "app_$label")
    tmp="$WORK/apps/$label"; rm -rf "$tmp"; mkdir -p "$tmp"
    kind=$(python3 "$SCRIPT_DIR/apk_bundle.py" "$src" "$tmp" base)
    case ${kind%% *} in
        apk)    ;;
        bundle) log "Apps: $label is a bundle: base + ${kind#* } splits installed too" ;;
        *)      APPS_INSTALL_SKIPPED=1; warn "Apps: $label is not a valid APK/bundle ($url), skipped"; rm -rf "$tmp"; return 0 ;;
    esac
    apk="$tmp/base.apk"
    pkg=$(python3 "$SCRIPT_DIR/apk_index.py" --apk "$apk")
    if [[ -z $pkg ]]; then APPS_INSTALL_SKIPPED=1; warn "Apps: package $label cannot be read from AndroidManifest, skipped"; rm -rf "$tmp"; return 0; fi
    if [[ $pkg != "$want" ]]; then
        if is_true "${APPS_FORCE:-false}"; then
            warn "Apps: $label has package '$pkg', not $want (APPS_FORCE=true, installing anyway)"
        else
            APPS_INSTALL_SKIPPED=1
            if [[ $label == youtube_music ]]; then
                log "Apps: $label has package '$pkg', not $want -> probably the wrong URL, donor app left alone. APPS_FORCE=true to force it"
            else
                warn "Apps: $label has package '$pkg', not $want -> probably the wrong URL, donor app left alone. APPS_FORCE=true to force it"
            fi
            rm -rf "$tmp"; return 0
        fi
    fi

    # folders already using this package in the ported ROM (by package name, whatever the folder name)
    python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" > "$idx"
    mapfile -t dirs < <(awk -F'\t' -v p="$pkg" '$1 == p {print $2}' "$idx")
    if [[ ${#dirs[@]} -gt 0 ]]; then
        dir=${dirs[0]}
        for d in "${dirs[@]}"; do
            if [[ $d == "$def" ]]; then dir=$d; break; fi
        done
    else
        dir=$def
    fi
    if [[ ! -d $P_FS/${dir%%/*} ]]; then
        APPS_INSTALL_SKIPPED=1; warn "Apps: partition ${dir%%/*} does not exist in the ported ROM, $label skipped"; rm -rf "$tmp"; return 0
    fi
    # same package in another folder = duplicate -> dropped, so they do not clash
    for d in "${dirs[@]}"; do
        [[ $d == "$dir" ]] && continue
        rm -rf "${P_FS:?}/$d"; warn "Apps: duplicate $pkg in $d dropped"
    done

    if [[ -d $P_FS/$dir ]]; then old=$(du -sb "$P_FS/$dir" | cut -f1); fi
    rm -rf "${P_FS:?}/$dir"
    mkdir -p "$P_FS/$dir"
    name=${dir##*/}
    cp -f "$apk" "$P_FS/$dir/$name.apk"
    for d in "$tmp"/*.apk; do [[ $d == "$apk" ]] || cp -f "$d" "$P_FS/$dir/"; done
    chmod 0644 "$P_FS/$dir"/*.apk
    nlib=0; for d in "$P_FS/$dir"/*.apk; do nlib=$(( nlib + $(apps_extract_libs "$d" "$P_FS/$dir") )); done
    new=$(du -sb "$P_FS/$dir" | cut -f1)
    ok "Apps: $label ($pkg) -> $dir  [old $(( old / 1048576 )) MB -> new $(( new / 1048576 )) MB, $nlib native libs]"
    if [[ $dir == */priv-app/* ]]; then apps_privapp_allowlist "$apk" "$pkg" "$dir"; fi
    rm -rf "$tmp"
}

# apps_drop_package <package> <reason> : remove every app folder whose APK has this package
apps_drop_package() {
    local pkg=$1 reason=$2 idx="$WORK/apps/drop_index.tsv" d n=0
    mkdir -p "$WORK/apps"
    python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" > "$idx" 2>/dev/null || true
    while IFS= read -r d; do
        [[ -n $d && -d $P_FS/$d ]] || continue
        rm -rf "${P_FS:?}/$d"
        ok "Apps: $pkg -> $d removed (${reason})"
        n=$((n + 1))
    done < <(awk -F'\t' -v p="$pkg" '$1 == p {print $2}' "$idx" | sort -u)
    if (( n == 0 )); then log "Apps: $pkg not present, nothing to remove"; fi
}

# The donor HyperOS major version decides which bundled MIUISystemUIPlugin is installed:
# HyperOS 3 -> prebuilts/MIUISystemUIPlugin/HyperOS3-MIUISystemUIPlugin.apk
# HyperOS 4 -> prebuilts/MIUISystemUIPlugin/HyperOS4-MIUISystemUIPlugin.apk
# Prints "<major>|<where the version came from>" or returns 1 when no version/SDK is found.
# Only donor partitions (P_FS) are read; the base ROM is never used for this choice.
donor_hyperos_major() {
    local f key v sdk
    for key in ro.mi.os.version.incremental ro.mi.os.version.name ro.miui.ui.version.name; do
        for f in "$P_FS/mi_ext/etc/build.prop" "$P_FS/product/etc/build.prop" \
                 "$P_FS/system/system/build.prop" "$P_FS/system_ext/etc/build.prop"; do
            [[ -f $f ]] || continue
            v=$(get_prop "$f" "$key")
            [[ -n $v ]] || continue
            case ${v^^} in
                OS4|OS4.*|HYPEROS*4*|4|4.*)
                    printf '4|%s %s=%s\n' "${f#"$P_FS"/}" "$key" "$v"; return 0 ;;
                OS3|OS3.*|HYPEROS*3*|3|3.*)
                    printf '3|%s %s=%s\n' "${f#"$P_FS"/}" "$key" "$v"; return 0 ;;
            esac
        done
    done
    sdk=$(get_prop "$P_FS/system/system/build.prop" ro.build.version.sdk)
    case $sdk in
        ''|*[!0-9]*) return 1 ;;
    esac
    if (( sdk >= 37 )); then
        printf '4|system/system/build.prop ro.build.version.sdk=%s (fallback; donor OS version prop missing)\n' "$sdk"
    else
        printf '3|system/system/build.prop ro.build.version.sdk=%s (fallback; donor OS version prop missing)\n' "$sdk"
    fi
}

# Always installed (no workflow input/toggle): replace the donor MIUISystemUIPlugin with the
# matching bundled APK for HyperOS 3 or HyperOS 4. Runs after debloat/devices and independently
# of APPS_FROM_URL. A missing/unknown version or package mismatch fails the build loudly.
systemui_plugin_install() {
    local pick major source src pkg found
    if ! pick=$(donor_hyperos_major); then
        die "MIUISystemUIPlugin: cannot determine donor HyperOS version (looked for ro.mi.os.version.incremental/name, ro.miui.ui.version.name, ro.build.version.sdk); refusing to install the wrong plugin"
    fi
    major=${pick%%|*}
    source=${pick#*|}
    src="$SCRIPT_DIR/../prebuilts/MIUISystemUIPlugin/HyperOS${major}-MIUISystemUIPlugin.apk"
    if [[ ! -s $src ]]; then
        die "MIUISystemUIPlugin: bundled HyperOS $major APK missing ($src)"
    fi
    src=$(readlink -f "$src")
    pkg=$(python3 "$SCRIPT_DIR/apk_index.py" --apk "$src")
    if [[ $pkg != "miui.systemui.plugin" ]]; then
        die "MIUISystemUIPlugin: bundled HyperOS $major APK has package '${pkg:-unreadable}', expected miui.systemui.plugin ($src)"
    fi
    log "MIUISystemUIPlugin: donor HyperOS $major ($source) -> $(basename "$src")"
    apps_install systemui_plugin miui.systemui.plugin "$src" product/app/MIUISystemUIPlugin
    found=$(python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" 2>/dev/null | awk -F'\t' -v p=miui.systemui.plugin '$1 == p {print $2; exit}' || true)
    if [[ -z $found ]]; then
        die "MIUISystemUIPlugin: miui.systemui.plugin is not present after install"
    fi
    # the plugin lives in product/app but shares android.uid.system and requests
    # signature|privileged permissions: Android 17 kills system_server when the
    # privileged permission allowlist is missing (issue #10)
    apps_privapp_allowlist "$src" miui.systemui.plugin "$found"
    ok "MIUISystemUIPlugin: HyperOS $major plugin installed at $found"
}

# ------------------------------------------------------------------ Default system APKs
# Installed unconditionally (no workflow input/toggle), always:
#   HyperOS 3 vs HyperOS 4 launcher (chosen by donor_hyperos_major), including
#   XiaomiEUExt (OS3) or HyperLauncherExt (OS4) + KashiMiuiHomeOverlay fallback
#   Security Center (com.miui.securitycenter) with libs + privapp allowlist
#   Theme Manager (com.android.thememanager) with libs
#   Package Installer: InstallerX Revived (latest) + GooglePackageInstaller
#   (privileged allowlists generated from each APK)
#   Weather: global com.miui.weather2 APK from its release URL, replacing the
#   debloated CN Weather folder
#   Calendar: global com.xiaomi.calendar APK from its release URL, replacing
#   the donor CN calendar (com.android.calendar)
#   Screen Recorder: com.miui.screenrecorder APK from its release URL
#   AppVault (com.miui.personalassistant) with libs + privapp allowlist
#   Screenshot (com.miui.screenshot) with libs, Kashi HyperOS Screenshot mod
# Most APKs are bundled byte-for-byte under prebuilts/default_apps/; Weather,
# Calendar and Screen Recorder are downloaded from their release URLs. All are
# installed after debloat/devices, independently of APPS_FROM_URL. Missing files
# are skipped with a warning; a missing launcher APK for the detected donor
# generation fails loudly because the wrong launcher must not be silently
# installed.

# install_overlay_apk <apk> [pkg] : copy a fallback overlay APK into product/overlay
install_overlay_apk() {
    local apk=$1
    [[ -s $apk ]] || return 0
    apk=$(readlink -f "$apk")
    if [[ ! -d $P_FS/product ]]; then
        warn "default_apps: product partition missing, overlay $apk skipped"; return 0
    fi
    mkdir -p "$P_FS/product/overlay"
    cp -f "$apk" "$P_FS/product/overlay/${apk##*/}"
    chmod 0644 "$P_FS/product/overlay/${apk##*/}"
    ok "default_apps: overlay ${apk##*/} -> product/overlay/"
}

# install_privapp_xml <xml> <part> : copy a supplied privapp-permissions XML into <part>/etc/permissions
install_privapp_xml() {
    local xml=$1 part=${2:-product}
    [[ -s $xml ]] || return 0
    xml=$(readlink -f "$xml")
    if [[ ! -d $P_FS/$part ]]; then
        warn "default_apps: $part partition missing, permission XML $xml skipped"; return 0
    fi
    mkdir -p "$P_FS/$part/etc/permissions"
    cp -f "$xml" "$P_FS/$part/etc/permissions/${xml##*/}"
    chmod 0644 "$P_FS/$part/etc/permissions/${xml##*/}"
    ok "default_apps: permission XML ${xml##*/} -> $part/etc/permissions/"
}

# install_launcher_perms <dir> : copy the supplied launcher privapp-permissions XMLs
install_launcher_perms() {
    local dir=$1
    local f
    for f in "$dir"/privapp-permissions-*.xml "$dir"/privapp_whitelist_*.xml; do
        [[ -f $f ]] || continue
        install_privapp_xml "$f" product
    done
}

# Default system APKs, always installed (no workflow input/toggle).
default_apps_install() {
    local pick major src
    local pre="$SCRIPT_DIR/../prebuilts/default_apps"

    # ---- Launcher: HyperOS 3 vs HyperOS 4, selected by donor HyperOS major ----
    if ! pick=$(donor_hyperos_major 2>/dev/null); then
        warn "default_apps: cannot determine donor HyperOS version -> launcher not replaced"
    else
        major=${pick%%|*}
        if [[ $major == 3 ]]; then
            src="$pre/launcher/hyperos3/MiuiHome.apk"
            if [[ ! -s $src ]]; then die "default_apps: HyperOS 3 launcher APK missing ($src)"; fi
            apps_install launcher_hyperos3 com.miui.home "$src" product/priv-app/MiuiHome
            local xext="$pre/launcher/hyperos3/XiaomiEUExt.apk"
            if [[ -s $xext ]]; then apps_install xiaomi_eu_ext eu.xiaomi.ext "$xext" product/priv-app/XiaomiEuExt; fi
            install_overlay_apk "$pre/launcher/hyperos3/KashiMiuiHomeOverlay.apk"
        else
            src="$pre/launcher/hyperos4/MiuiHome.apk"
            if [[ ! -s $src ]]; then die "default_apps: HyperOS 4 launcher APK missing ($src)"; fi
            apps_install launcher_hyperos4 com.miui.home "$src" product/priv-app/MiuiHome
            local hle="$pre/launcher/hyperos4/HyperLauncherExt.apk"
            if [[ -s $hle ]]; then apps_install hyperlauncherext com.miui.home.kashi.ext "$hle" product/priv-app/HyperLauncherExt; fi
            install_overlay_apk "$pre/launcher/hyperos4/KashiMiuiHomeOverlay.apk"
        fi
        install_launcher_perms "$pre/launcher/hyperos$major"
        ok "default_apps: HyperOS $major launcher replaced (donor_hyperos_major=$pick)"
    fi

    # ---- Security Center ----
    src="$pre/security/MIUISecurityCenter.apk"
    if [[ -s $src ]]; then
        apps_install security_center com.miui.securitycenter "$src" product/priv-app/MIUISecurityCenter
        install_privapp_xml "$pre/security/privapp_whitelist_com.miui.securitycenter.xml" product
    else
        warn "default_apps: Security Center APK missing ($src), skipped"
    fi

    # ---- Theme Manager ----
    src="$pre/theme/MIUIThemeManager.apk"
    if [[ -s $src ]]; then
        apps_install theme_manager com.android.thememanager "$src" product/app/MIUIThemeManager
        # installed in app/ but uses sharedUserId android.uid.theme and requests
        # signature|privileged permissions -> Android 17 needs the allowlist
        local tfound
        tfound=$(python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" 2>/dev/null | awk -F'\t' -v p=com.android.thememanager '$1 == p {print $2; exit}' || true)
        apps_privapp_allowlist "$src" com.android.thememanager "${tfound:-product/app/MIUIThemeManager}"
    else
        warn "default_apps: Theme Manager APK missing ($src), skipped"
    fi

    # ---- Package Installer: Miui + Google ----
    src="$pre/package_installer/InstallerX-Revived.apk"
    if [[ -s $src ]]; then
        apps_install package_installer_revived com.rosan.installer.x.revived "$src" product/priv-app/InstallerXRevived
    else
        warn "default_apps: InstallerX-Revived APK missing ($src), skipped"
    fi
    src="$pre/package_installer/GooglePackageInstaller.apk"
    if [[ -s $src ]]; then
        apps_install package_installer_google com.google.android.packageinstaller "$src" product/priv-app/GooglePackageInstaller
    else
        warn "default_apps: GooglePackageInstaller APK missing ($src), skipped"
    fi

    # ---- Weather (global APK; the CN product/priv-app/Weather is debloated) ----
    src=${WEATHER_APK_URL:-https://github.com/yudharn/Builder/releases/download/5.10.270-Melt-Rebase-20260915_2014/Weather_G-18.0.1.6-R.apk}
    if [[ -n $src ]]; then
        apps_install weather com.miui.weather2 "$src" product/priv-app/Weather
    else
        warn "default_apps: WEATHER_APK_URL empty, global Weather skipped"
    fi

    # ---- Calendar (global APK; replaces the donor CN com.android.calendar) ----
    src=${CALENDAR_APK_URL:-}
    if [[ -n $src ]]; then
        APPS_INSTALL_SKIPPED=0
        apps_install calendar com.xiaomi.calendar "$src" product/app/MiuiCalendarGlobal
        if [[ ${APPS_INSTALL_SKIPPED:-0} == 1 ]]; then
            warn "default_apps: Calendar could not be installed ($src); donor calendar left in place"
        else
            apps_drop_package com.android.calendar "replaced by global com.xiaomi.calendar"
        fi
    else
        warn "default_apps: CALENDAR_APK_URL empty, calendar skipped"
    fi

    # ---- Screen Recorder (global APK replaces the donor com.miui.screenrecorder) ----
    src=${SCREENRECORDER_APK_URL:-}
    if [[ -n $src ]]; then
        apps_install screenrecorder com.miui.screenrecorder "$src" product/data-app/MIUIScreenRecorder
    else
        warn "default_apps: SCREENRECORDER_APK_URL empty, screen recorder skipped"
    fi

    # ---- AppVault ----
    src="$pre/appvault/AppVault.apk"
    if [[ -s $src ]]; then
        apps_install appvault com.miui.personalassistant "$src" product/priv-app/MIUIPersonalAssistantPhoneOS2NoBeta
        install_privapp_xml "$pre/appvault/privapp_whitelist_com.miui.personalassistant.xml" product
    else
        warn "default_apps: AppVault APK missing ($src), skipped"
    fi

    # ---- Screenshot (Kashi HyperOS Screenshot mod) ----
    src="$pre/screenshot/MIUIScreenshot.apk"
    if [[ -s $src ]]; then
        apps_install screenshot com.miui.screenshot "$src" product/app/MIUIScreenshot
    else
        warn "default_apps: Screenshot APK missing ($src), skipped"
    fi
}

# ------------------------------------------------------------------ Lunaris Dolby
# Optional (default off): Lunaris Dolby Atmos (org.lunaris.dolby) from the
# reference CraftyOS build, with its privapp allowlist and hiddenapi whitelist.
# LUNARIS_DOLBY=off (default) | true
LUNARIS_DOLBY=${LUNARIS_DOLBY:-off}

lunaris_dolby_install() {
    if ! is_true "$LUNARIS_DOLBY"; then
        log "Lunaris Dolby: disabled (LUNARIS_DOLBY=$LUNARIS_DOLBY)"
        return 0
    fi
    local pre="$SCRIPT_DIR/../prebuilts/lunaris_dolby"
    local apk="$pre/LunarisDolby.apk"
    if [[ ! -s $apk ]]; then
        warn "Lunaris Dolby: APK missing ($apk), skipped"
        return 0
    fi
    apps_install lunaris_dolby org.lunaris.dolby "$apk" product/priv-app/LunarisDolby
    install_privapp_xml "$pre/privapp-permissions-dolby.xml" product
    install_privapp_xml "$pre/hiddenapi-whitelist-dolby.xml" product
}

apps_from_url() {
    if ! is_true "$APPS_FROM_URL"; then log "Apps: app replacement from URLs is disabled (APPS_FROM_URL=false)"; return 0; fi
    mkdir -p "$WORK/apps"
    apps_install youtube com.google.android.youtube "$YOUTUBE_APK" product/app/YouTube
    apps_install youtube_music com.google.android.apps.youtube.music "$YOUTUBE_MUSIC_APK" product/app/YouTubeMusic
    local gpick gallery
    gpick=$(gallery_source); gallery=${gpick#*|}
    if [[ -n $gpick && -n $gallery ]]; then
        if [[ ${gpick%%|*} == os4 ]]; then check_url GALLERY_OS4_APK "$gallery"; fi
        APPS_INSTALL_SKIPPED=0
        apps_install gallery com.miui.gallery "$gallery" product/priv-app/MiuiGallery
        if [[ ${gpick%%|*} == os4 ]]; then
            if [[ ${APPS_INSTALL_SKIPPED:-0} == 1 ]]; then
                die "Gallery: the HyperOS 4 default Gallery could not be installed ($gallery); fix GALLERY_OS4_APK or set GALLERY_APK"
            fi
            log "Apps: HyperOS 4 donor -> default Gallery installed"
        fi
    else log "Apps: GALLERY_APK empty, using the donor Gallery"; fi
    if [[ -n $MEDIAEDITOR_APK ]]; then apps_install mediaeditor com.miui.mediaeditor "$MEDIAEDITOR_APK" product/app/MiMediaEditor
    else log "Apps: MEDIAEDITOR_APK empty, MiMediaEditor not installed"; fi
    if [[ -n $CAMERA_APK ]]; then apps_install camera com.android.camera "$CAMERA_APK" product/priv-app/MiuiCamera
    else log "Apps: CAMERA_APK empty, using the base/donor camera"; fi
    return 0
}
