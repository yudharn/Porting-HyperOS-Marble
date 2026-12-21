#!/usr/bin/env bash
# =============================================================================
#  port_arch64.sh - 64-bit-only (aarch64) donor on top of the 64-32 marble vendor (sourced by port.sh)
#
#  Follows the guide "Port HyperOS aarch64 (64-bit) with the device stock vendor (64-32)"
#  (Reguit n fix by Project_MINT, original by @jopvan1). Used when the donor ROM does not ship
#  32-bit libs (K90/annibale, etc.). A donor that is still 64-32 is left completely untouched.
#
#  Uses port.sh helpers/variables: log ok warn is_true get_prop set_prop extract_img
#                                   P_FS B_FS B_IMG WORK
#
#  ARCH64_FIX=auto|true|false   auto = runs only when the donor is detected as 64-bit-only
#  ARCH64_COPY_LIB=auto         auto  = follows ARCH64_FIX: copy system/lib + system_ext/lib from the base, but
#                                       only files NOT yet in the donor (does not overwrite donor libs)
#                               true  = copy everything and overwrite (exactly as the guide)
#                               false = do not copy (the guide: optional, internals stay safe without it)
#  ARCH64_RUNTIME=auto|off|base32  only relevant inside arch64_fix (i.e. the donor was
#                               detected 64-bit-only, or ARCH64_FIX=true forced the 64-bit steps)
#                               auto   = auto-detect: donor is 64-bit-only -> overlay on (default)
#                               base32 = force the overlay on
#                               off    = keep the donor runtime untouched (32-bit warnings expected)
#
#  Steps (numbers = numbers in the guide):
#    1+2  /system/bin/{linker,linker_asan} and /system/bin/bootstrap/{linker,linker_asan}
#         replaced with symlinks from the base (linker_asan64 & linker_hwasan64 stay the donor's)
#    2    /system/bin/vold and vold_prepare_subdirs from the base (only when the donor is not newer Android than the base)
#    3    (optional) system/lib and system_ext/lib from the base
#    4    odm build.prop   : abilist=arm64-v8a, abilist32=, abilist64=arm64-v8a, ro.zygote=zygote64, dex2oat64
#    5    vendor build.prop: same as odm
#    6    vendor/etc/init  : media omx rc files removed
#    7    vendor/etc/vintf : android.hardware.media.omx HAL removed from the manifest
#    BONUS system/etc/init/mediaserver_dynamic_QCOM.rc: import mediaserver.64bit_true.rc
#
#  Extras beyond the guide:
#    - fs_config + file_contexts lines (SELinux label) for every file taken from the base are copied from the
#      base config. Without this the toolkit guesses labels from folder-name similarity, so linker/vold may be mislabeled.
#    - linker check repeated after the patch (if LINKER_CHECK=true) so it is visible that 32-bit is satisfied
# =============================================================================

ARCH64_FIX=${ARCH64_FIX:-auto}
ARCH64_COPY_LIB=${ARCH64_COPY_LIB:-auto}
# auto   = donor detected 64-bit-only (arch64_fix reached via ARCH64_FIX=auto) -> overlay on
# base32 = force the 32-bit runtime overlay on
# off    = donor runtime stays untouched (32-bit runtime warnings are expected)
ARCH64_RUNTIME=${ARCH64_RUNTIME:-auto}

# donor has no 32-bit libs? (two signals: system/lib folder empty/missing, abilist without armeabi-v7a)
a64_donor_is_64only() {
    local sys="$P_FS/system/system" list no_lib=0 no_abi=0
    list=$(get_prop "$sys/build.prop" ro.system.product.cpu.abilist)
    if [[ -z $(find "$sys/lib" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null || true) ]]; then no_lib=1; fi
    if [[ -n $list && $list != *armeabi-v7a* ]]; then no_abi=1; fi
    log "arch64: donor abilist='${list:-?}' | system/lib $([[ $no_lib == 1 ]] && echo empty/missing || echo present)"
    [[ $no_lib == 1 || $no_abi == 1 ]]
}

# a64_take <rel in system/system>: replace the donor copy with the base one (symlinks copied as-is)
a64_take() {
    local rel=$1 s="$A64_BASE_SYS/$1" d="$P_FS/system/system/$1"
    if [[ ! -e $s && ! -L $s ]]; then warn "arch64: $rel not in the base, skipped"; return 1; fi
    rm -rf "$d"
    mkdir -p "$(dirname "$d")"
    cp -a "$s" "$d"
    printf 'system/system/%s\n' "$1" >> "$A64_LIST_SYS"
    if [[ -L $s ]]; then ok "arch64: system/$rel <- base (symlink -> $(readlink "$s"))"
    else ok "arch64: system/$rel <- base"; fi
}

# a64_keep_donor_vold <base sdk> <donor sdk>
# A vold built for an older Android can exit 1 under a newer donor's init (the
# A17 vold.rc has reboot_on_failure), rebooting the phone before the boot
# animation (issue #5). Keep the donor's own vold/vold_prepare_subdirs when the
# donor SDK is newer than the base SDK; take the base ones otherwise.
a64_keep_donor_vold() {
    local base_sdk=$1 donor_sdk=$2
    [[ $base_sdk =~ ^[0-9]+$ && $donor_sdk =~ ^[0-9]+$ ]] || return 1
    (( donor_sdk > base_sdk ))
}

# a64_prop <file> k=v ...  : fill the main file; other *build.prop files in the same folder are changed only if they already define the key
a64_prop() {
    local f=$1 kv k v g; shift
    [[ -f $f ]] || { warn "arch64: ${f#"$B_FS"/} not found, props skipped"; return 0; }
    for kv in "$@"; do
        k=${kv%%=*}; v=${kv#*=}
        set_prop "$f" "$k" "$v"
        for g in "$(dirname "$f")"/*build.prop; do
            [[ -f $g && $g != "$f" ]] || continue
            if grep -qE "^${k//./\\.}=" "$g"; then set_prop "$g" "$k" "$v"; fi
        done
    done
    ok "arch64: props ${f#"$B_FS"/} -> $*"
}

# a64_record_new <base src dir> <port dst dir> <config key prefix> <list file> <mode>
# record paths that cp will add/overwrite (auto mode: only those not yet in the port)
a64_record_new() {
    local src=$1 dst=$2 pre=$3 list=$4 m=$5 rel
    while IFS= read -r -d '' rel; do
        if [[ $m == true || ( ! -e $dst/$rel && ! -L $dst/$rel ) ]]; then printf '%s\n' "$pre/$rel" >> "$list"; fi
    done < <(find "$src" -mindepth 1 -printf '%P\0')
}

# a64_sync_cfg <partition> <base config folder> <path list file>
# copy fs_config + file_contexts lines from the base config into the port config (the toolkit only guesses labels for new files)
a64_sync_cfg() {
    local part=$1 bcfg=$2 list=$3 out kind hit miss
    [[ -s $list ]] || return 0
    out=$(python3 - "$bcfg" "$P_FS/config" "$part" "$list" <<'PY'
import os, re, sys
bdir, pdir, part, listf = sys.argv[1:5]
paths = [l.rstrip("\n") for l in open(listf, encoding="utf-8") if l.strip()]
esc = lambda k: re.sub(r"([^-_/a-zA-Z0-9])", r"\\\1", k)
# libs that exist only inside the runtime APEX (never in the base /system/lib
# config): when the 32-bit overlay copies them into /system/lib they still need
# an entry, otherwise the toolkit has to guess the label.
APEX_ONLY_SYSTEM_LIB = {
    "libc_malloc_debug.so", "libc_malloc_hooks.so",
}
FALLBACK = {
    "fs_config": "0 0 0644",
    "file_contexts": "u:object_r:system_lib_file:s0",
}
def load(fn, unesc):
    d = {}
    if os.path.isfile(fn):
        for line in open(fn, encoding="utf-8", errors="replace"):
            line = line.rstrip("\n")
            if line.strip():
                k, _, rest = line.partition(" ")
                d[k.replace("\\", "") if unesc else k] = rest
    return d
for kind in ("fs_config", "file_contexts"):
    bfn = os.path.join(bdir, "%s_%s" % (part, kind))
    pfn = os.path.join(pdir, "%s_%s" % (part, kind))
    base = load(bfn, kind == "file_contexts")
    port = load(pfn, kind == "file_contexts")
    hit = miss = 0
    missed = []
    for p in paths:
        # p is relative to the port fs root (e.g. system/system/lib/libc.so): the first
        # part is the extracted image folder. Base configs come from imgextractor
        # (flat, keys like /system/lib/libc.so) or extract.erofs (nested, keys like
        # /system/system/lib/libc.so) -> try both forms instead of always missing.
        cores = [p]
        if p.startswith(part + "/"):
            cores.append(p[len(part) + 1:])
        for c in cores:
            for k in ("/" + c, c):
                if k in base:
                    # store under the PORT key (device path of the port image),
                    # not the base key: the port image may nest one extra folder.
                    pk = "/" + p
                    if pk not in port and p in port:
                        pk = p
                    port[pk] = base[k]
                    hit += 1
                    break
            else:
                continue
            break
        else:
            bname = p.rsplit("/", 1)[-1]
            if part == "system" and bname in APEX_ONLY_SYSTEM_LIB:
                pk = "/" + p
                if pk not in port and p in port:
                    pk = p
                port[pk] = FALLBACK[kind]
                hit += 1
            else:
                miss += 1
                if p not in missed:
                    missed.append(p)
    if hit:
        with open(pfn, "w", encoding="utf-8", newline="\n") as f:
            for k in sorted(port):
                f.write("%s %s\n" % (esc(k) if kind == "file_contexts" else k, port[k]))
    print("%s %d %d %s" % (kind, hit, miss, ",".join(missed[:10])))
PY
) || { warn "arch64: config sync for $part failed"; return 0; }
    while read -r kind hit miss missed; do
        if [[ ${miss:-0} -gt 0 ]]; then
            warn "arch64: $part $kind: $miss paths not in the base config (labels/permissions guessed by the toolkit), $hit copied from the base${missed:+ [$missed]}"
        else
            ok "arch64: $part $kind: $hit entries copied from the base config"
        fi
    done <<< "$out"
}

# a64_runtime_32bit_overlay <base system dir> <port system dir> <path list>
# The donor runtime APEX is 64-bit-only: its /apex/com.android.runtime has no 32-bit
# linker or 32-bit libc/libm/libdl. The 64-32 marble vendor still has 32-bit HAL
# binaries that need them. Experimental fix: keep the donor's 64-bit runtime APEX,
# but put the base 32-bit linker and libs in /system/bin/linker and /system/lib as
# real files (not the dangling symlinks to the donor APEX). The base 32-bit bionic
# matches the base vendor binaries. APEX lib symlinks that point into /system/lib
# (A15: libc++.so, libbase.so, ld-android.so, liblzma.so, libprocinfo.so,
# libunwindstack.so) are resolved against the base system/lib copies instead of
# being copied as self-referential symlinks over them.
a64_runtime_32bit_overlay() {
    local bsys=$1 psys=$2 list=$3 apex tmp pay out linker f b n=0 skipped=0 tool src tb resolved hops
    apex=$(find "$bsys/apex" -maxdepth 1 -type f \( -name 'com.android.runtime*.apex' -o -name 'com.android.runtime*.capex' \) -print -quit 2>/dev/null || true)
    [[ -n $apex ]] || { warn "arch64_runtime: base com.android.runtime APEX not found, overlay skipped"; return 0; }
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/a64rt.XXXXXX") || return 0
    pay="$tmp/payload.img"
    if ! python3 - "$apex" "$pay" <<'PY'
import io, sys, zipfile
src, dst = sys.argv[1:3]
with zipfile.ZipFile(src) as z:
    if src.endswith(".capex"):
        with zipfile.ZipFile(io.BytesIO(z.read("original_apex"))) as z2:
            data = z2.read("apex_payload.img")
    else:
        data = z.read("apex_payload.img")
open(dst, "wb").write(data)
PY
    then
        warn "arch64_runtime: base APEX payload not readable, overlay skipped"
        rm -rf "$tmp"; return 0
    fi
    out="$tmp/x"; mkdir -p "$out"
    if [[ $(dd if="$pay" bs=1 skip=1080 count=2 2>/dev/null | od -An -tx1 | tr -d ' \n') == 53ef ]]; then
        debugfs -R "rdump /bin $out" "$pay" >/dev/null 2>&1 || true
        debugfs -R "rdump /lib $out" "$pay" >/dev/null 2>&1 || true
    else
        for tool in "${EXTRACT_EROFS:-}" "${BIN:-}/extract.erofs"; do
            [[ -x $tool ]] || continue
            rm -rf "$out"; mkdir -p "$out"
            timeout 600 "$tool" -i "$pay" -X bin -o "$out" >/dev/null 2>&1 || true
            timeout 600 "$tool" -i "$pay" -X lib -o "$out" >/dev/null 2>&1 || true
            [[ -n $(find "$out" -type f -name linker -print -quit 2>/dev/null) ]] && break
            rm -rf "$out"; mkdir -p "$out"
            timeout 600 "$tool" -x -i "$pay" -o "$out" >/dev/null 2>&1 || true
            [[ -n $(find "$out" -type f -name linker -print -quit 2>/dev/null) ]] && break
        done
    fi
    linker=$(find "$out" -type f -path '*/bin/linker' -print -quit 2>/dev/null || true)
    [[ -n $linker ]] || { warn "arch64_runtime: 32-bit linker not found in the base runtime APEX, overlay skipped"; rm -rf "$tmp"; return 0; }
    mkdir -p "$psys/bin" "$psys/lib"
    rm -f "$psys/bin/linker"
    install -m 0755 "$linker" "$psys/bin/linker"
    printf 'system/system/bin/linker\n' >> "$list"
    while IFS= read -r -d '' f; do
        b=$(basename "$f")
        # APEX lib entries may be symlinks (e.g. libdl.so -> libc.so, or absolute
        # /apex/.../lib/libc.so): resolve them inside the extracted payload and copy
        # the target content as a real file, otherwise the copy in /system/lib would
        # stay a symlink into the donor APEX (which has no 32-bit libs) and dangle
        # on the device even though name-based linker checks count it as present.
        src=$f
        hops=0
        while [[ -L $src && $hops -lt 5 ]]; do
            tb=$(basename "$(readlink "$src")")
            resolved=$(find "$out" -type f -name "$tb" -path '*/lib/*' -print -quit 2>/dev/null || true)
            if [[ -z $resolved && -e $bsys/lib/$tb ]]; then
                # The base runtime APEX symlinks some libs to /system/lib
                # (libc++.so, libbase.so, ld-android.so, ...); their real files
                # are in the base system/lib that ARCH64_COPY_LIB already copied.
                # Resolve the target there so we don't overwrite the real base
                # file with a self-referential symlink (issue #5).
                resolved=$(readlink -f "$bsys/lib/$tb" 2>/dev/null || true)
                [[ -n $resolved && -f $resolved ]] || resolved=""
                if [[ -n $resolved ]]; then
                    log "arch64_runtime: $b is an APEX symlink -> base system/lib/$tb, copying as a real file"
                fi
            fi
            [[ -n $resolved ]] || break
            src=$resolved
            hops=$((hops + 1))
        done
        if [[ -L $src ]]; then
            # Unresolved symlink: never clobber an existing real file with a
            # dangling/self symlink; keep the base file already in /system/lib.
            skipped=$((skipped + 1))
            if [[ -e $psys/lib/$b && ! -L $psys/lib/$b ]]; then
                log "arch64_runtime: $b: unresolved APEX symlink, keeping the real base file already in /system/lib"
            else
                warn "arch64_runtime: $b: APEX symlink target not found in the APEX or base system/lib, skipped"
            fi
            continue
        fi
        rm -f "$psys/lib/$b"
        cp -a "$src" "$psys/lib/$b"
        printf 'system/system/lib/%s\n' "$b" >> "$list"
        n=$((n + 1))
    done < <(find "$out" \( -type f -o -type l \) -path '*/lib/*' -print0 2>/dev/null)
    [[ $n -gt 0 ]] || warn "arch64_runtime: 32-bit libs not found in the base runtime APEX, linker only"
    ok "arch64_runtime: base 32-bit linker + $n libs overlaid into /system (experimental; $skipped unresolved symlinks skipped)"
    rm -rf "$tmp"
}

# the /system/bin/linker symlink (from the base) points to /apex/com.android.runtime/bin/linker. A 64-only donor runtime
# APEX may not ship a 32-bit linker -> the symlink dangles. Only checked + warned, nothing is changed
# (guide note: system/apex/runtime stays the donor's if the donor can boot).
a64_check_runtime_linker() {
    local out kind f n=0
    out=$(python3 - "${EXTRACT_EROFS:-${BIN:-}/extract.erofs}" "$P_FS/system/system/apex" "$P_FS/system_ext/apex" <<'PYAPEX'
import io, os, shutil, struct, subprocess, sys, tempfile, zipfile
erofs = sys.argv[1]
def names_in_payload(payload):
    tmpd = tempfile.mkdtemp(prefix="rt_")
    try:
        img = os.path.join(tmpd, "p.img")
        open(img, "wb").write(payload)
        if len(payload) > 1082 and payload[1080:1082] == b"\x53\xef":
            r = subprocess.run(["debugfs", "-R", "ls -p /bin", img], capture_output=True, text=True)
            out = set()
            for line in r.stdout.splitlines():
                parts = line.strip("/").split("/")
                if len(parts) >= 5:
                    out.add(parts[4])
            return out
        if len(payload) > 1028 and struct.unpack("<I", payload[1024:1028])[0] == 0xE0F5E1E2 and erofs and os.path.exists(erofs):
            o = os.path.join(tmpd, "x"); os.makedirs(o)
            subprocess.run([erofs, "-i", img, "-X", "bin", "-o", o], capture_output=True)
            out = set()
            for _r, ds, fs in os.walk(o):
                out.update(ds); out.update(fs)
            return out
        return None
    finally:
        shutil.rmtree(tmpd, ignore_errors=True)
for d in sys.argv[2:]:
    if not os.path.isdir(d):
        continue
    for fn in sorted(os.listdir(d)):
        if not fn.startswith("com.android.runtime"):
            continue
        p = os.path.join(d, fn)
        if os.path.isdir(p):                                   # apex ter-flatten
            print("%s %s" % ("OK" if os.path.lexists(os.path.join(p, "bin", "linker")) else "NO", fn))
            continue
        try:
            with zipfile.ZipFile(p) as z:
                if fn.endswith(".capex"):
                    with zipfile.ZipFile(io.BytesIO(z.read("original_apex"))) as z2:
                        payload = z2.read("apex_payload.img")
                else:
                    payload = z.read("apex_payload.img")
            names = names_in_payload(payload)
        except (KeyError, zipfile.BadZipFile, OSError):
            names = None
        print("%s %s" % ("UNKNOWN" if names is None else ("OK" if "linker" in names else "NO"), fn))
PYAPEX
) || { warn "arch64: runtime APEX linker check failed to run"; return 0; }
    while read -r kind f; do
        [[ -n ${kind:-} ]] || continue
        n=$((n + 1))
        case $kind in
            OK) ok "arch64: $f provides bin/linker (the /system/bin/linker symlink target exists)" ;;
            NO) if [[ -f $P_FS/system/system/bin/linker && ! -L $P_FS/system/system/bin/linker ]]; then
                    ok "arch64: $f has NO bin/linker, but /system/bin/linker is the real 32-bit linker from the base (32-bit runtime overlay on)"
                else
                    warn "arch64: $f has NO bin/linker -> the /system/bin/linker symlink (from the base) dangles, vendor 32-bit binaries fail to start. Consider the com.android.runtime APEX from the base"
                fi ;;
            *)  log "arch64: $f cannot be checked (unknown payload format), check bin/linker manually" ;;
        esac
    done <<< "$out"
    [[ $n -gt 0 ]] || log "arch64: donor com.android.runtime APEX not found, bin/linker check skipped"
}

# remove the <hal>...</hal> android.hardware.media.omx block from VINTF manifest files
a64_strip_omx_hal() { # file...
    local f n
    for f in "$@"; do
        [[ -f $f ]] || continue
        n=$(python3 - "$f" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p, encoding="utf-8", errors="replace").read()
removed = 0
def drop(m):
    global removed
    if re.search(r"<name>\s*android\.hardware\.media\.omx\s*</name>", m.group(0)):
        removed += 1
        return ""
    return m.group(0)
t = re.sub(r"<hal\b.*?</hal>", drop, s, flags=re.S)
if removed:
    open(p, "w", encoding="utf-8").write(t)
print(removed)
PY
)
        if [[ ${n:-0} -gt 0 ]]; then ok "arch64: media.omx HAL removed from ${f#"$B_FS"/} ($n blocks)"; fi
    done
}

# Should the 32-bit runtime overlay run? Only called from inside arch64_fix, i.e.
# after the donor was detected 64-bit-only (ARCH64_FIX=auto) or the 64-bit steps
# were forced (ARCH64_FIX=true) - so 'auto' here means detection already fired.
a64_runtime_enabled() {
    case ${ARCH64_RUNTIME,,} in
        auto|base32) return 0 ;;
        off|false|no|0) return 1 ;;
        *) warn "arch64: ARCH64_RUNTIME='$ARCH64_RUNTIME' unknown (auto|off|base32), overlay skipped"; return 1 ;;
    esac
}

arch64_fix() {
    local mode=${ARCH64_FIX,,} root sysdir f n rc
    case $mode in
        false|off|no|0) log "arch64: disabled (ARCH64_FIX=$ARCH64_FIX)"; return 0 ;;
        auto)
            if ! a64_donor_is_64only; then
                log "arch64: donor still ships 32-bit libs (64-32), 64-bit guide steps skipped"; return 0
            fi ;;
        true|on|yes|1) ;;
        *) warn "arch64: ARCH64_FIX='$ARCH64_FIX' unknown (auto|true|false), skipped"; return 0 ;;
    esac
    log "arch64: 64-bit-only donor -> applying the 64-bit guide on top of the 64-32 vendor"

    # --- take the base system (64-32 ROM)
    root="$WORK/base_arch"; rm -rf "$root"; mkdir -p "$root"
    A64_LIST_SYS="$WORK/arch64_paths_system.txt"; A64_LIST_EXT="$WORK/arch64_paths_system_ext.txt"
    : > "$A64_LIST_SYS"; : > "$A64_LIST_EXT"
    if [[ -n ${A64_BASE_SYS_OVERRIDE:-} ]]; then   # for testing: an existing base system folder
        A64_BASE_SYS=$A64_BASE_SYS_OVERRIDE
        A64_BASE_CFG=${A64_BASE_CFG_OVERRIDE:-$root/config}
    else
        [[ -f $B_IMG/system.img ]] || { warn "arch64: $B_IMG/system.img not found, cannot take the 64-32 files from the base"; return 0; }
        extract_img "$B_IMG/system.img" "$root"
        A64_BASE_SYS="$root/system/system"
        [[ -d $A64_BASE_SYS/bin ]] || A64_BASE_SYS="$root/system"
        A64_BASE_CFG="$root/config"
    fi
    sysdir="$P_FS/system/system"

    # --- 1: linker from the base; 2: vold from the base (unless the donor is newer)
    for f in bin/linker bin/linker_asan bin/bootstrap/linker bin/bootstrap/linker_asan; do a64_take "$f" || true; done
    log "arch64: linker_asan64 & linker_hwasan64 stay the donor's (per the guide)"
    local base_sdk donor_sdk
    base_sdk=$(get_prop "$A64_BASE_SYS/build.prop" ro.build.version.sdk)
    donor_sdk=$(get_prop "$sysdir/build.prop" ro.build.version.sdk)
    if a64_keep_donor_vold "$base_sdk" "$donor_sdk"; then
        log "arch64: donor SDK ${donor_sdk} is newer than base SDK ${base_sdk} -> keeping the donor's vold/vold_prepare_subdirs"
    else
        for f in bin/vold bin/vold_prepare_subdirs; do
            if a64_take "$f"; then chmod 0755 "$sysdir/$f" 2>/dev/null || true; fi
        done
    fi

    # --- 3: 32-bit libs from the base. auto = only missing ones (no overwrite), true = overwrite all
    local cp_mode=${ARCH64_COPY_LIB,,} cpo=(-a)
    case $cp_mode in
        auto) cpo=(-a --update=none) ;;
        true|on|yes|1) cpo=(-a) ;;
        false|off|no|0) cp_mode=false ;;
        *) warn "arch64: ARCH64_COPY_LIB='$ARCH64_COPY_LIB' unknown (auto|true|false), treating as auto"; cp_mode=auto; cpo=(-a --update=none) ;;
    esac
    if [[ $cp_mode == false ]]; then
        log "arch64: system/lib & system_ext/lib not copied (ARCH64_COPY_LIB=false)"
    else
        if [[ -d $A64_BASE_SYS/lib ]]; then
            a64_record_new "$A64_BASE_SYS/lib" "$sysdir/lib" system/system/lib "$A64_LIST_SYS" "$cp_mode"
            mkdir -p "$sysdir/lib"; cp "${cpo[@]}" "$A64_BASE_SYS/lib/." "$sysdir/lib/"
            ok "arch64: system/lib <- base (mode $cp_mode, now $(find "$sysdir/lib" -type f | wc -l) files; libc/libm/libdl/libdl-android = symlinks copied too)"
        else warn "arch64: system/lib not in the base"; fi
        if [[ -z ${A64_BASE_SYS_OVERRIDE:-} && -f $B_IMG/system_ext.img ]]; then
            if ! ( extract_img "$B_IMG/system_ext.img" "$root" ); then
                warn "arch64: base system_ext.img extraction failed, system_ext/lib not copied (optional)"
            fi
            if [[ -d $root/system_ext/lib ]]; then
                a64_record_new "$root/system_ext/lib" "$P_FS/system_ext/lib" system_ext/lib "$A64_LIST_EXT" "$cp_mode"
                mkdir -p "$P_FS/system_ext/lib"; cp "${cpo[@]}" "$root/system_ext/lib/." "$P_FS/system_ext/lib/"
                ok "arch64: system_ext/lib <- base (mode $cp_mode)"
            fi
        fi
    fi

    # --- 32-bit runtime for the 64-only donor (experimental)
    if a64_runtime_enabled; then
        log "arch64: 64-bit-only donor detected -> 32-bit runtime overlay on (ARCH64_RUNTIME=${ARCH64_RUNTIME})"
        a64_runtime_32bit_overlay "$A64_BASE_SYS" "$sysdir" "$A64_LIST_SYS"
    elif [[ ${ARCH64_RUNTIME,,} == off || ${ARCH64_RUNTIME,,} == false || ${ARCH64_RUNTIME,,} == no || ${ARCH64_RUNTIME,,} == 0 ]]; then
        log "arch64: 32-bit runtime overlay off (ARCH64_RUNTIME=off), donor runtime kept"
    fi

    # --- SELinux labels + permissions for the files taken from the base
    a64_sync_cfg system "$A64_BASE_CFG" "$A64_LIST_SYS"
    a64_sync_cfg system_ext "$A64_BASE_CFG" "$A64_LIST_EXT"

    a64_check_runtime_linker

    # --- 4+5: odm & vendor props
    a64_prop "$B_FS/odm/etc/build.prop" \
        ro.odm.product.cpu.abilist=arm64-v8a ro.odm.product.cpu.abilist32= ro.odm.product.cpu.abilist64=arm64-v8a \
        ro.zygote=zygote64 dalvik.vm.dex2oat64.enabled=true
    a64_prop "$B_FS/vendor/build.prop" \
        ro.vendor.product.cpu.abilist=arm64-v8a ro.vendor.product.cpu.abilist32= ro.vendor.product.cpu.abilist64=arm64-v8a \
        ro.zygote=zygote64 dalvik.vm.dex2oat64.enabled=true
    if [[ ! -f $sysdir/etc/init/hw/init.zygote64.rc ]]; then
        warn "arch64: donor system has no etc/init/hw/init.zygote64.rc -> ro.zygote=zygote64 will not work"
    fi

    # --- 6: rc media omx
    n=0
    while IFS= read -r -d '' rc; do
        rm -f "$rc"; n=$((n + 1)); ok "arch64: vendor/etc/init/$(basename "$rc") removed"
    done < <(find "$B_FS/vendor/etc/init" -maxdepth 1 -type f -iname '*omx*' -print0 2>/dev/null || true)
    [[ $n -gt 0 ]] || log "arch64: vendor/etc/init has no omx rc files"
    log "arch64: remaining media rc files in vendor/etc/init: $(find "$B_FS/vendor/etc/init" -maxdepth 1 -type f -iname '*media*' -printf '%f ' 2>/dev/null || true)"

    # --- 7: omx HAL in the vendor manifest (and its fragments)
    a64_strip_omx_hal "$B_FS"/vendor/etc/vintf/manifest*.xml "$B_FS"/vendor/etc/vintf/manifest/*.xml \
                      "$B_FS"/odm/etc/vintf/manifest*.xml "$B_FS"/odm/etc/vintf/manifest/*.xml

    # --- BONUS: mediaserver
    n=0
    for rc in "$sysdir/etc/init/mediaserver_dynamic_QCOM.rc" "$P_FS/system_ext/etc/init/mediaserver_dynamic_QCOM.rc"; do
        [[ -f $rc ]] || continue
        if grep -q 'mediaserver\.64bit_\${ro\.mediaserver\.64b\.enable:-false}\.rc' "$rc"; then
            sed -i 's|^\(import /system/etc/init/hw/mediaserver\.64bit_\)\${ro\.mediaserver\.64b\.enable:-false}\(\.rc\)|\1true\2|' "$rc"
            ok "arch64: ${rc#"$P_FS"/} import -> mediaserver.64bit_true.rc (on property:* untouched)"
            [[ -f $sysdir/etc/init/hw/mediaserver.64bit_true.rc ]] \
                || warn "arch64: system/etc/init/hw/mediaserver.64bit_true.rc not in the donor -> the import of /system/etc/init/hw/mediaserver.64bit_true.rc will fail"
        else
            log "arch64: ${rc#"$P_FS"/} does not use the 64bit_\${...} import pattern, skipped"
        fi
        n=$((n + 1))
    done
    [[ $n -gt 0 ]] || log "arch64: mediaserver_dynamic_QCOM.rc not in the donor, mediaserver bonus skipped"

    if is_true "${LINKER_CHECK:-false}" && declare -F linker_check >/dev/null; then
        log "arch64: re-checking linker after the patch"
        linker_check
    fi
    rm -rf "$root"
    warn "arch64: this guide was tested by others on other devices (T2PAS) -> if it bootloops, try ARCH64_COPY_LIB=true / false and check logcat for 'linker'/'vold'/'omx'"
}
