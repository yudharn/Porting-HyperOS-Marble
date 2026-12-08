#!/usr/bin/env bash
# =============================================================================
#  port_chrome.sh - install Chrome when the donor ROM has no browser
#  (sourced by port.sh; functions only)
#
#  Called AFTER debloat, so a browser that debloat just removed
#  (e.g. Mi Browser = com.mi.globalbrowser) also counts as "missing".
#
#  BROWSER_FALLBACK : auto  = install Chrome only if the donor has no browser at all (default)
#                     true  = always install Chrome (if not present)
#                     false = off
#  CHROME_APK       : URL / path of the Chrome APK (com.android.chrome). .apkm/.xapk/.apks bundles also work
#                     (base + all splits installed). Empty = try the base ROM
#  CHROME_FROM_BASE : true (default) = when CHROME_APK is empty, copy Chrome from the base product
#  CHROME_DIR       : location in the ported ROM (default product/app/Chrome)
#  CHROME_FORCE     : true = install anyway even if the TrichromeLibrary version does not match (Chrome will not run)
#  BROWSER_PACKAGES : extra regex of package names treated as browsers (e.g. "org\.example\..*")
#  CHROME_LIB_FROM_BASE : true (default) = donor without a matching TrichromeLibrary -> copy the library from the base product
#                     if the version is exactly the same (Chinese ROMs usually have no Trichrome)
#  CHROME_LIB_APK   : URL / path of the TrichromeLibrary APK (same version as Chrome), used when neither donor nor base has it
#  CHROME_LIB_DIR   : library location in the ported ROM (default product/app/TrichromeLibrary)
#
#  Chrome stable uses the static shared library com.google.android.trichromelibrary with
#  EXACTLY the same version as the TrichromeLibrary in the ROM (the one paired with the donor WebView).
#  If the versions differ, Android rejects the Chrome package. This function checks that and does not
#  install a Chrome that is bound to fail (unless CHROME_FORCE=true).
# =============================================================================

BROWSER_RE_DEFAULT='^(com\.android\.chrome|com\.android\.browser|com\.mi\.globalbrowser(\.mini)?|com\.miui\.browser|com\.google\.android\.apps\.chrome|com\.microsoft\.emmx|com\.brave\.browser(_[a-z]+)?|com\.opera\.(browser|mini\.native)(\..*)?|org\.mozilla\.(firefox|fenix|focus)(_[a-z]+)?|com\.duckduckgo\.mobile\.android|com\.sec\.android\.app\.sbrowser|com\.vivaldi\.browser|com\.kiwibrowser\.browser|com\.heytap\.browser|com\.UCMobile(\..*)?)$'

# chrome_lib_provides <apk> <name> <version> -> 0 if the APK provides that library at exactly that version
chrome_lib_provides() {
    python3 "$SCRIPT_DIR/apk_static_lib.py" "$1" \
        | awk -v n="$2" -v v="$3" '$1 == "provides" && $2 == n && $3 == v {f = 1} END {exit !f}'
}

# chrome_lib_from_base <name> <version> : copy the library from the base product if the version is exactly the same
chrome_lib_from_base() {
    local name=$1 ver=$2 bidx="$WORK/chrome_base_lib.tsv" d f dst sz seen=""
    is_true "${CHROME_LIB_FROM_BASE:-true}" || return 1
    python3 "$SCRIPT_DIR/apk_index.py" "$B_FS" > "$bidx"
    while IFS=$'\t' read -r _pkg d; do
        [[ $d == product/* ]] || continue
        for f in "$B_FS/$d"/*.apk; do
            [[ -f $f ]] || continue
            seen+=" $(python3 "$SCRIPT_DIR/apk_static_lib.py" "$f" | awk -v n="$name" '$1 == "provides" && $2 == n {printf "%s ", $3}')"
            if chrome_lib_provides "$f" "$name" "$ver"; then
                dst="$P_FS/$d"
                if [[ -e $dst ]]; then log "Chrome: $d already exists in the ported ROM, library from the base not copied"; return 1; fi
                mkdir -p "$(dirname "$dst")"
                cp -a "$B_FS/$d" "$dst"
                rm -rf "${dst:?}/oat"   # odex/vdex from the base do not match the donor Android
                sz=$(du -sb "$dst" | cut -f1)
                ok "Chrome: library $name version $ver copied from the base ROM -> $d ($(( sz / 1048576 )) MB)"
                return 0
            fi
        done
    done < <(awk -F'\t' -v n="$name" 'index($1, n) == 1 {print}' "$bidx")
    log "Chrome: base ROM provides library $name versions:${seen:- (none)}"
    return 1
}

# chrome_lib_from_apk <name> <version> : install CHROME_LIB_APK if it provides that library at exactly that version
chrome_lib_from_apk() {
    local name=$1 ver=$2 src tmp kind apk dst_rel=${CHROME_LIB_DIR:-product/app/TrichromeLibrary} dst sz got
    [[ -n ${CHROME_LIB_APK:-} ]] || return 1
    dst="$P_FS/$dst_rel"
    if [[ -e $dst ]]; then log "Chrome: $dst_rel already exists, CHROME_LIB_APK skipped"; return 1; fi
    if [[ ! -d $P_FS/${dst_rel%%/*} ]]; then warn "Chrome: partition ${dst_rel%%/*} does not exist, CHROME_LIB_APK skipped"; return 1; fi
    check_url CHROME_LIB_APK "$CHROME_LIB_APK"
    src=$(fetch "$CHROME_LIB_APK" "$WORK/dl" chrome_lib)
    tmp="$WORK/chrome_lib_tmp"; rm -rf "$tmp"; mkdir -p "$tmp"
    kind=$(python3 "$SCRIPT_DIR/apk_bundle.py" "$src" "$tmp" lib)
    case ${kind%% *} in
        apk|bundle) ;;
        *) warn "Chrome: CHROME_LIB_APK is not a valid APK, skipped"; rm -rf "$tmp"; return 1 ;;
    esac
    apk="$tmp/lib.apk"
    if ! chrome_lib_provides "$apk" "$name" "$ver"; then
        got=$(python3 "$SCRIPT_DIR/apk_static_lib.py" "$apk" | awk '$1 == "provides" {printf "%s version %s ", $2, $3}')
        warn "Chrome: CHROME_LIB_APK provides: ${got:-(no libraries)} -- needs $name version $ver"
        rm -rf "$tmp"; return 1
    fi
    mkdir -p "$dst"
    cp -f "$apk" "$dst/${dst_rel##*/}.apk"
    chmod 0644 "$dst"/*.apk
    sz=$(du -sb "$dst" | cut -f1)
    ok "Chrome: library $name version $ver installed from CHROME_LIB_APK -> $dst_rel ($(( sz / 1048576 )) MB)"
    rm -rf "$tmp"
    return 0
}

# chrome_static_lib_ok <apk>  -> 0 = matches / no library needed, 1 = mismatch
# Order: library in the donor -> library in the base (copied) -> CHROME_LIB_APK (installed)
chrome_static_lib_ok() {
    local apk=$1 uses name ver dir f provided found ok_all=0 idx="$WORK/chrome_port.tsv"
    uses=$(python3 "$SCRIPT_DIR/apk_static_lib.py" "$apk" | awk '$1 == "uses" {print $2 " " $3}')
    if [[ -z $uses ]]; then log "Chrome: APK uses no static library (standalone), version check skipped"; return 0; fi
    python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" > "$idx"
    while read -r name ver; do
        [[ -n $name ]] || continue
        provided=""; found=0
        # every APK in the ported ROM whose package resembles the library name (e.g. TrichromeLibrary64)
        while IFS=$'\t' read -r _pkg dir; do
            for f in "$P_FS/$dir"/*.apk; do
                [[ -f $f ]] || continue
                while read -r kind lname lver; do
                    [[ $kind == provides && $lname == "$name" ]] || continue
                    provided+=" $lver"
                    if [[ $lver == "$ver" ]]; then found=1; fi
                done < <(python3 "$SCRIPT_DIR/apk_static_lib.py" "$f")
            done
        done < <(awk -F'\t' -v n="$name" 'index($1, n) == 1 {print}' "$idx")
        if [[ $found == 1 ]]; then
            ok "Chrome: library $name version $ver available in the donor ROM"
        elif chrome_lib_from_base "$name" "$ver" || chrome_lib_from_apk "$name" "$ver"; then
            :
        else
            log "Chrome: needs library $name version $ver, donor ROM provides:${provided:- (none)}; the base and CHROME_LIB_APK do not have that version either"
            ok_all=1
        fi
    done <<< "$uses"
    return $ok_all
}

# chrome_extract_libs <apk> <dir>  : native libs (if any) -> <dir>/lib/arm64 (+ arm)
chrome_extract_libs() {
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

# chrome_log_donor_lib: print the TrichromeLibrary version in the donor ROM (reference for picking a Chrome APK)
chrome_log_donor_lib() {
    local idx=$1 dir f line n=0
    while IFS=$'\t' read -r _pkg dir; do
        for f in "$P_FS/$dir"/*.apk; do
            [[ -f $f ]] || continue
            while IFS= read -r line; do log "$line"; n=$((n + 1)); done < <(
                python3 "$SCRIPT_DIR/apk_static_lib.py" "$f" \
                    | awk -v d="$dir" '$1 == "provides" {print "Browser: donor ROM provides library " $2 " version " $3 " (" d ")"}')
        done
    done < <(awk -F'\t' 'index($1, "com.google.android.trichromelibrary") == 1' "$idx")
    if [[ $n -eq 0 ]]; then log "Browser: donor ROM has no TrichromeLibrary (Chrome stable cannot run without it)"; fi
}

browser_fallback() {
    local mode=${BROWSER_FALLBACK:-auto} idx="$WORK/browser_port.tsv" re list dir
    local dst_rel=${CHROME_DIR:-product/app/Chrome} dst name src tmp kind apk sz n f
    if [[ $mode == false ]]; then log "Browser: disabled (BROWSER_FALLBACK=false)"; return 0; fi

    re=$BROWSER_RE_DEFAULT
    if [[ -n ${BROWSER_PACKAGES:-} ]]; then re="${re%\)\$}|${BROWSER_PACKAGES})\$"; fi

    python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" > "$idx"
    list=$(cut -f1 "$idx" | grep -E "$re" | sort -u | tr '\n' ' ' || true)
    if grep -q "^com\.android\.chrome"$'\t' "$idx"; then ok "Browser: Chrome is already in the ported ROM"; return 0; fi
    if [[ $mode == auto && -n ${list// /} ]]; then
        ok "Browser: donor already has a browser ($list) -> Chrome not added"
        return 0
    fi
    if [[ $mode == auto ]]; then
        log "Browser: donor ROM has no browser (after debloat) -> installing Chrome"
    else
        log "Browser: BROWSER_FALLBACK=true, installing Chrome (existing browsers: ${list:-none})"
    fi

    chrome_log_donor_lib "$idx"
    dst="$P_FS/$dst_rel"
    if [[ ! -d $P_FS/${dst_rel%%/*} ]]; then warn "Browser: partition ${dst_rel%%/*} does not exist in the ported ROM, Chrome not installed"; return 0; fi
    if [[ -e $dst ]]; then warn "Browser: $dst_rel already exists (not Chrome), Chrome not installed. Change CHROME_DIR"; return 0; fi

    # ---- source 1: CHROME_APK (URL/path)
    if [[ -n ${CHROME_APK:-} ]]; then
        src=$(fetch "$CHROME_APK" "$WORK/dl" chrome_src)
        tmp="$WORK/chrome_tmp"; rm -rf "$tmp"; mkdir -p "$tmp"
        kind=$(python3 "$SCRIPT_DIR/apk_bundle.py" "$src" "$tmp" base)
        case ${kind%% *} in
            apk)    ;;
            bundle) log "Browser: CHROME_APK is a bundle: base + ${kind#* } splits installed too" ;;
            *)      warn "Browser: CHROME_APK is not a valid APK/bundle, Chrome not installed"; rm -rf "$tmp"; return 0 ;;
        esac
        apk="$tmp/base.apk"
        name=$(python3 "$SCRIPT_DIR/apk_index.py" --apk "$apk")
        if [[ -z $name ]]; then warn "Browser: cannot read the CHROME_APK package, Chrome not installed"; rm -rf "$tmp"; return 0; fi
        if [[ $name != com.android.chrome ]]; then warn "Browser: CHROME_APK package '$name' (not com.android.chrome), installing anyway"; fi
        if ! chrome_static_lib_ok "$apk" && ! is_true "${CHROME_FORCE:-false}"; then
            warn "Browser: Chrome NOT installed: the required Trichrome library is missing from both the donor and the base. Set CHROME_LIB_APK (a TrichromeLibrary APK with the same version as Chrome) or use a Chrome whose version matches. CHROME_FORCE=true to force it"
            rm -rf "$tmp"; return 0
        fi
        mkdir -p "$dst"
        cp -f "$apk" "$dst/${dst_rel##*/}.apk"
        for f in "$tmp"/*.apk; do [[ $f == "$apk" ]] || cp -f "$f" "$dst/"; done
        chmod 0644 "$dst"/*.apk
        n=0; for f in "$dst"/*.apk; do n=$(( n + $(chrome_extract_libs "$f" "$dst") )); done
        if [[ ${n:-0} -gt 0 ]]; then log "Browser: $n native libs extracted to $dst_rel/lib"; fi
        sz=$(du -sb "$dst" | cut -f1)
        ok "Browser: $name -> $dst_rel ($(( sz / 1048576 )) MB, from CHROME_APK)"
        rm -rf "$tmp"
        return 0
    fi

    # ---- source 2: Chrome in the base ROM product
    if is_true "${CHROME_FROM_BASE:-true}"; then
        python3 "$SCRIPT_DIR/apk_index.py" "$B_FS" > "$WORK/browser_base.tsv"
        dir=$(awk -F'\t' '$1 == "com.android.chrome" && $2 ~ /^product\// {print $2; exit}' "$WORK/browser_base.tsv")
        if [[ -n $dir ]]; then
            apk=$(find "$B_FS/$dir" -maxdepth 1 -name '*.apk' | head -n1)
            if ! chrome_static_lib_ok "$apk" && ! is_true "${CHROME_FORCE:-false}"; then
                warn "Browser: Chrome from the base NOT installed (library version does not match the donor). Set CHROME_APK to a matching Chrome, or CHROME_FORCE=true"
                return 0
            fi
            dst="$P_FS/$dir"
            if [[ -e $dst ]]; then warn "Browser: $dir already exists in the ported ROM, Chrome from the base skipped"; return 0; fi
            mkdir -p "$(dirname "$dst")"
            cp -a "$B_FS/$dir" "$dst"
            rm -rf "${dst:?}/oat"   # odex/vdex from the base do not match the donor Android
            sz=$(du -sb "$dst" | cut -f1)
            ok "Browser: com.android.chrome -> $dir ($(( sz / 1048576 )) MB, from the base ROM)"
            return 0
        fi
        log "Browser: the base ROM has no Chrome in product either"
    fi
    warn "Browser: no Chrome source (CHROME_APK empty and the base has no Chrome) -> ROM without a browser. Set CHROME_APK to a Chrome APK URL"
    return 0
}
