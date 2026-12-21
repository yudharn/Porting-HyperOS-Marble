#!/usr/bin/env bash
# =============================================================================
#  port_gms.sh - copy GMS / Play Store from the base ROM when the donor has none
#  (sourced by port.sh; functions only)
#
#  Chinese donor ROMs usually come without Google Play Services (com.google.android.gms),
#  Google Services Framework (com.google.android.gsf) and Play Store (com.android.vending).
#
#  GMS_FROM_BASE : auto  = runs only if one of gms/gsf/vending is missing from the donor (default)
#                  true  = always, fill in Google packages missing from the donor
#                  false = off
#  GMS_SCOPE     : core  = gms + gsf + vending + their support apps (ext services, partner setup, sync adapter, ...) (default)
#                  all   = every com.google.android.* in the base (except WebView/Chrome/keyboards)
#  GMS_EXCLUDE   : extra regex (package names / paths) that are not copied
#  GMS_STUB_MAX_MB: size (MB) below this = donor gms / Play Store APK is treated as a STUB (default 10).
#                  Chinese ROMs ship a small stub (e.g. com.android.vending in GooglePlayServicesUpdater);
#                  the stub is dropped and replaced with the real one from the base, if the base has it.
#
#  What is copied from the base product partition (base system/system_ext are not extracted):
#    - Google app folders (app/, priv-app/, data-app/), with the privapp allowlist from the base
#    - etc/{permissions,default-permissions,sysconfig,preferred-apps}/*google|gms|gsf|vending|phonesky*
#    - overlay *Gms*/*Google*  and  framework/*google*.jar
#  Donor files are not overwritten. Exception: gms/Play Store stubs (see GMS_STUB_MAX_MB).
#  If the folder name is already used by another package in the donor (e.g. Chinese ROM GmsCore),
#  the GMS from the base is installed in a folder named <folder>Google.
#
#  Android 17 global donors ship the GMS Core APK inside the com.google.android.gmssystem APEX
#  (e.g. product/apex/com.google.android.gmssystem.prodvic.apex -> PrebuiltGmsCoreVic.apk,
#  package com.google.android.gms), while product/priv-app/GmsCore only holds the
#  AndroidPlatformServices policy sidecar. Such an APEX counts as an installed GMS Core:
#  the base GMS is not copied (it would shadow the newer APEX package as a duplicate).
#
#  Bottom of the file: informational warn() calls (already handled automatically) become plain log lines.
# =============================================================================

GMS_CORE_PKGS="com.google.android.gms com.google.android.gsf com.android.vending"
GMS_CORE_RE='^(com\.google\.android\.gms(\..*)?|com\.google\.android\.gsf(\..*)?|com\.android\.vending|com\.google\.android\.(ext\.services|ext\.shared|partnersetup|onetimeinitializer|backuptransport|configupdater|syncadapters\.contacts|syncadapters\.calendar))$'
GMS_ALL_RE='^(com\.google\.android\..*|com\.android\.vending)$'
GMS_EXCLUDE_DEFAULT='webview|trichrome|chrome|inputmethod|keyboard'

# pkg_in_index <pkg> <file tsv pkg\tdir>
gms_pkg_in_index() { awk -F'\t' -v p="$1" '$1 == p {f = 1} END {exit !f}' "$2"; }

# gms_add_apex_entries <root> <index file>
# apk_index.py only reads APK folders; Android 17 global donors put GMS Core in
# the com.google.android.gmssystem APEX. Register it as com.google.android.gms
# so the donor counts as having GMS and the base copy is skipped (issue #5).
gms_add_apex_entries() {
    local root=$1 idx=$2 f rel
    while IFS= read -r -d '' f; do
        rel=${f#"$root"/}
        printf 'com.google.android.gms\t%s\n' "$rel" >> "$idx"
    done < <(find "$root" -type f \( -iname 'com.google.android.gmssystem*.apex' -o -iname 'com.google.android.gmssystem*.capex' \) -print0 2>/dev/null)
}

# gms_apk_index <root> <index file>: apk_index.py + APEX-shipped GMS Core
gms_apk_index() {
    python3 "$SCRIPT_DIR/apk_index.py" "$1" > "$2"
    gms_add_apex_entries "$1" "$2"
}

# gms_verify: REAL verification of the final ported ROM (not just a package listing):
#   gms / gsf / Play Store present, gms & Play Store not stubs (size), each package in exactly one folder,
#   privapp-permissions allowlist for gms & Play Store present (without it: bootloop risk).
gms_verify() {
    local idx="$WORK/gms_verify.tsv" stub_max core d sz mx n bad="" good="" al apex
    local -a dl
    stub_max=$(( ${GMS_STUB_MAX_MB:-10} * 1048576 ))
    gms_apk_index "$P_FS" "$idx"
    for core in $GMS_CORE_PKGS; do
        mapfile -t dl < <(awk -F'\t' -v p="$core" '$1 == p {print $2}' "$idx")
        n=${#dl[@]}
        if (( n == 0 )); then bad+=" $core(missing)"; continue; fi
        mx=0
        for d in "${dl[@]}"; do
            sz=$(du -sb "$P_FS/$d" | cut -f1)
            if (( sz > mx )); then mx=$sz; fi
        done
        if (( n > 1 )); then bad+=" $core(in $n folders: ${dl[*]})"; continue; fi
        apex=0
        if [[ ${dl[0]} == */apex/* && (${dl[0]} == *.apex || ${dl[0]} == *.capex) ]]; then apex=1; fi
        if [[ $core != com.google.android.gsf && $apex == 0 ]] && (( mx < stub_max )); then
            bad+=" $core(stub only, $(( mx / 1024 )) KB)"; continue
        fi
        al=0
        if [[ $apex == 1 ]]; then
            # the allowlist is packaged inside the APEX (etc/permissions)
            al=1
        elif grep -rqs --include='*.xml' "package=\"$core\"" \
               "$P_FS/product/etc/permissions" "$P_FS/system_ext/etc/permissions" "$P_FS/system/system/etc/permissions"; then al=1; fi
        if [[ $al == 0 && $core != com.google.android.gsf ]]; then bad+=" $core(privapp allowlist missing)"; continue; fi
        good+=" ${core##*.}=${dl[0]}($(( mx / 1048576 ))MB)"
    done
    if [[ -n $bad ]]; then
        warn "GMS: verification FAILED:$bad -> Google login / Play Store will not work, or a bootloop risk"
        return 1
    fi
    ok "GMS: verified:$good"
    return 0
}

gms_from_base() {
    local mode=${GMS_FROM_BASE:-auto} scope=${GMS_SCOPE:-core}
    local excl="${GMS_EXCLUDE_DEFAULT}${GMS_EXCLUDE:+|$GMS_EXCLUDE}"
    local pidx="$WORK/gms_port.tsv" bidx="$WORK/gms_base.tsv"
    local re core miss="" base_miss="" pkg dir sz bytes=0 napp=0 ncfg=0 nextra=0 f rel d sub dre apex_gms
    local stub_max real newdir other files
    local -A seen=() seenpkg=()

    if [[ $mode == false ]]; then log "GMS: disabled (GMS_FROM_BASE=false)"; return 0; fi
    case $scope in
        core) re=$GMS_CORE_RE ;;
        all)  re=$GMS_ALL_RE ;;
        *)    warn "GMS: GMS_SCOPE '$scope' unknown (core|all), using core"; re=$GMS_CORE_RE ;;
    esac

    gms_apk_index "$P_FS" "$pidx"
    gms_apk_index "$B_FS" "$bidx"
    apex_gms=$(awk -F'\t' '$1 == "com.google.android.gms" && $2 ~ /\/apex\// {print $2; exit}' "$pidx")
    if [[ -n $apex_gms ]]; then
        log "GMS: donor ships GMS Core in APEX ($apex_gms) -> not copying GMS from the base"
    fi

    # Chinese donor ROM: gms / Play Store are just small stubs -> dropped, replaced with the real ones from the base
    stub_max=$(( ${GMS_STUB_MAX_MB:-10} * 1048576 ))
    for core in com.google.android.gms com.android.vending; do
        gms_pkg_in_index "$core" "$pidx" || continue
        real=0
        while IFS= read -r d; do
            sz=$(du -sb "$P_FS/$d" | cut -f1)
            if (( sz >= stub_max )); then real=1; fi
        done < <(awk -F'\t' -v p="$core" '$1 == p {print $2}' "$pidx")
        [[ $real == 0 ]] || continue                      # donor has the real one
        if ! gms_pkg_in_index "$core" "$bidx"; then       # stub, and the base has no real one
            log "GMS: $core in the donor is only a stub and the base ROM has no real one"
            continue
        fi
        if [[ $real == 0 ]]; then
            while IFS= read -r d; do
                sz=$(du -sb "$P_FS/$d" | cut -f1)
                log "GMS: $core in the donor is only a stub ($d, $(( sz / 1024 )) KB) -> dropped, replaced with the real one from the base"
                rm -rf "${P_FS:?}/$d"
            done < <(awk -F'\t' -v p="$core" '$1 == p {print $2}' "$pidx")
            awk -F'\t' -v p="$core" '$1 != p' "$pidx" > "$pidx.new" && mv -f "$pidx.new" "$pidx"
        fi
    done

    for core in $GMS_CORE_PKGS; do
        if ! gms_pkg_in_index "$core" "$pidx"; then miss+=" $core"; fi
    done

    if [[ $mode == auto && -z $miss ]]; then
        log "GMS: donor already has gms, gsf, and Play Store -> no need to copy from the base"
        gms_verify || true
        return 0
    fi
    if [[ -n $miss ]]; then
        log "GMS: donor lacks:$miss -> copying from the base ROM (scope: $scope)"
    else
        log "GMS: GMS_FROM_BASE=true, filling in Google packages missing from the donor (scope: $scope)"
    fi

    for core in $miss; do
        if ! gms_pkg_in_index "$core" "$bidx"; then base_miss+=" $core"; fi
    done
    if [[ -n $base_miss ]]; then
        warn "GMS: the base ROM lacks:$base_miss too (only the base product partition is checked) -> cannot copy"
    fi

    # ---- app folders
    dre='/(app|priv-app|data-app)/[^/]+$'
    while IFS=$'\t' read -r -u 3 pkg dir; do
        [[ -n $pkg && -n $dir ]] || continue
        [[ $dir == product/* ]] || continue
        [[ $dir =~ $dre ]] || continue
        grep -qE "$re" <<< "$pkg" || continue
        if grep -qiE "$excl" <<< "$pkg $dir"; then continue; fi
        if gms_pkg_in_index "$pkg" "$pidx"; then continue; fi          # donor already has this package
        if [[ -n ${seen[$dir]:-} || -n ${seenpkg[$pkg]:-} ]]; then continue; fi
        seen[$dir]=1; seenpkg[$pkg]=1
        newdir=$dir
        if [[ -e $P_FS/$dir ]]; then
            other=$(awk -F'\t' -v d="$dir" '$2 == d {print $1; exit}' "$pidx")
            files=$(find "$P_FS/$dir" -maxdepth 2 -printf '%P:%s ' 2>/dev/null || true)
            sz=$(du -sb "$P_FS/$dir" | cut -f1)
            if [[ -z $other ]] && (( sz < stub_max )); then
                # empty folder / unreadable small APK = leftover Chinese ROM stub -> dropped, GMS uses the original name
                log "GMS: $dir in the donor holds no readable app ($(( sz / 1024 )) KB; content: ${files:0:300}) -> dropped, $pkg installed under that name"
                rm -rf "${P_FS:?}/$dir"
            else
                newdir="${dir}Google"
                if [[ -e $P_FS/$newdir ]]; then
                    warn "GMS: both $dir and $newdir exist in the donor, $pkg skipped"; continue
                fi
                log "GMS: $dir is used in the donor (package: ${other:-unreadable}; $(( sz / 1024 )) KB; content: ${files:0:300}) -> $pkg installed in $newdir"
            fi
        fi
        mkdir -p "$P_FS/$(dirname "$newdir")"
        cp -a "$B_FS/$dir" "$P_FS/$newdir"
        rm -rf "${P_FS:?}/$newdir/oat"   # odex/vdex from the base do not match the donor Android
        sz=$(du -sb "$P_FS/$newdir" | cut -f1); bytes=$(( bytes + sz )); napp=$((napp + 1))
        ok "GMS: $pkg -> $newdir ($(( sz / 1048576 )) MB)"
        base_privapp_perms "$dir"
    done 3< "$bidx"

    # ---- config: permissions / default-permissions / sysconfig / preferred-apps
    for sub in permissions default-permissions sysconfig preferred-apps; do
        d="$B_FS/product/etc/$sub"
        [[ -d $d ]] || continue
        while IFS= read -r -d '' f; do
            rel=${f#"$B_FS"/}
            if [[ -e $P_FS/$rel ]]; then continue; fi
            mkdir -p "$P_FS/$(dirname "$rel")"
            cp -a "$f" "$P_FS/$rel"; ncfg=$((ncfg + 1))
        done < <(find "$d" -type f \( -iname '*google*' -o -iname '*gms*' -o -iname '*gsf*' -o -iname '*vending*' -o -iname '*phonesky*' \) -print0)
    done

    # ---- Gms/Google overlays + Google framework jars
    for sub in overlay framework; do
        d="$B_FS/product/$sub"
        [[ -d $d ]] || continue
        while IFS= read -r -d '' f; do
            rel=${f#"$B_FS"/}
            if [[ -e $P_FS/$rel ]]; then continue; fi
            mkdir -p "$P_FS/$(dirname "$rel")"
            cp -a "$f" "$P_FS/$rel"; nextra=$((nextra + 1))
        done < <(
            if [[ $sub == overlay ]]; then
                find "$d" -type f \( -iname '*gms*.apk' -o -iname '*google*.apk' \) -print0
            else
                find "$d" -type f -iname '*google*.jar' -print0
            fi)
    done

    ok "GMS: $napp apps ($(( bytes / 1048576 )) MB), $ncfg config files, $nextra overlay/framework files copied from the base"

    # ---- final verification (real: present, not stub, not duplicated, allowlist present)
    gms_apk_index "$P_FS" "$pidx"
    miss=""
    for core in $GMS_CORE_PKGS; do
        if ! gms_pkg_in_index "$core" "$pidx"; then miss+=" $core"; fi
    done
    if [[ -n $miss ]]; then
        warn "GMS: still missing after copying:$miss -> Google login / Play Store will not work"
    else
        gms_verify || true
    fi
}

# -----------------------------------------------------------------------------
#  informational warn() -> plain log (no yellow annotation in the build summary).
#  WARN_INFO_RE = regex (bash ERE) of messages to demote. Set to "" to disable.
#  Default: the VINTF warning "vendor level older ... matrix already patched". That is already handled
#  (compatibility_matrix copied from the base) and the device matrix requirement is checked separately (RESULT 0).
# -----------------------------------------------------------------------------
WARN_INFO_RE=${WARN_INFO_RE-'^VINTF: vendor level .* older than what the donor Android supports\. Matrix already patched'}
if declare -F warn >/dev/null && ! declare -F _warn_orig >/dev/null; then
    eval "_warn_orig() $(declare -f warn | tail -n +2)"
    warn() {
        if [[ -n $WARN_INFO_RE && $* =~ $WARN_INFO_RE ]]; then log "$*"; else _warn_orig "$@"; fi
    }
fi
