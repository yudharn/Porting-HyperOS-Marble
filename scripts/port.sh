#!/usr/bin/env bash
# =============================================================================
#  port.sh - Quick-port HyperOS from a donor device to marble (POCO F5)
#
#  Concept: firmware + boot/vendor_boot/dtbo + vendor/odm/vendor_dlkm from the BASE
#  (optional prebuilts/kernel66 overlays Linux 6.6 boot/vendor_boot/dtbo + vendor/vendor_dlkm)
#  (marble ROM, e.g. xiaomi.eu), system/system_ext/product/mi_ext from the PORT (donor).
#  Output: recovery flashable zip (META-INF/ + images/), for OrangeFox/TWRP.
#  INSTALLER=base: META-INF from the base zip; super = single images/super.img (SUPER_SINGLE=false: .0..N like the base).
#  INSTALLER=baso4x: BaSO4X-style shell update-binary, English messages, Yudharn
#  branding, bin/zstd + super.img.zst (zst) at the zip root; flash only.
#
#  Every partition can be EXT4 via EXT4_PARTITIONS (including product, mi_ext,
#  vendor_dlkm). RW_MOUNT=true builds them writable (no shared blocks, free space)
#  and MOUNT_RW controls whether they are also mounted rw at boot (default false:
#  writable images, read-only mounts - a rw system partition makes banking apps
#  refuse to run; remount manually when you need to edit). To fit in super: small
#  EXT4_HEADROOM_MB (default 32), EXT4_MARGIN_PCT 104, FIT_FALLBACK_EROFS=false
#  (fail loudly, no silent EROFS).
#
#  All settings via env (key=value), defaults below.
# =============================================================================
set -Eeuo pipefail

# ------------------------------------------------------------------ config
BASE_ROM=${BASE_ROM:?BASE_ROM is required (URL / path of the marble ROM, e.g. the xiaomi.eu zip)}
PORT_ROM=${PORT_ROM:?PORT_ROM is required (URL / path of the donor HyperOS ROM)}
TOOLS_DIR=${TOOLS_DIR:?TOOLS_DIR is required (toolkit root containing bin/)}

TARGET_DEVICE=${TARGET_DEVICE:-marble}
PORT_PARTITIONS=${PORT_PARTITIONS:-"system system_ext product mi_ext"}
EXT4_PARTITIONS=${EXT4_PARTITIONS:-"vendor odm"}
DISABLE_ENCRYPTION=${DISABLE_ENCRYPTION:-true}
RW_MOUNT=${RW_MOUNT:-true}                  # build the EXT4 partitions writable (unshared blocks + free space)
MOUNT_RW=${MOUNT_RW:-false}                 # also mount them rw at boot (default off: banking apps refuse a rw system)
DISABLE_AVB=${DISABLE_AVB:-true}
DEBUG_ADB=${DEBUG_ADB:-false}
DEVICE_ANTI=${DEVICE_ANTI:-}                 # the phone's 'fastboot getvar anti' value; empty = check skipped (warning only)
SUPER_SIZE=${SUPER_SIZE:-auto}
REPLACE_FROM_BASE=${REPLACE_FROM_BASE:-"device_features displayconfig overlay camera biometric"}
# extra features in product/etc/device_features/*.xml, format "name:type:value" space separated
# (type bool|integer|string; smart_fps_value:integer:auto = highest fps from fpsList; "none" = disable)
UNLOCK_FEATURES=${UNLOCK_FEATURES:-"support_smart_fps:bool:true smart_fps_value:integer:auto default_eyecare_mode:integer:2 paper_eyecare_default_texture:integer:0 support_aod_fullscreen:bool:true support_aod_aon:bool:true"}
DEBLOAT=${DEBLOAT:-""}
EROFS_COMP=${EROFS_COMP:-"lz4hc,9"}
EXT4_HEADROOM_MB=${EXT4_HEADROOM_MB:-32}   # extra free space per rw EXT4 partition (MB)
EXT4_MARGIN_PCT=${EXT4_MARGIN_PCT:-104}    # initial ext4 size = content x this percent (too small -> auto retry)
EXT4_RETRY_PCT=${EXT4_RETRY_PCT:-105}      # e2fsdroid out of space -> grow by this percent per attempt
DEBLOAT_KEEP=""
VNDK_COMPAT=${VNDK_COMPAT:-true}           # vendor needs an old VNDK APEX -> copy it from the base system/system_ext
LINKER_CHECK=${LINKER_CHECK:-true}         # report vendor/odm ELF linker dependencies (info)
VINTF_COMPAT=${VINTF_COMPAT:-true}         # vendor FCM level unknown to the donor framework -> copy the matrix from the base system
PROP_MERGE=${PROP_MERGE:-true}             # copy device-specific props from the base product/etc/build.prop
OVERLAY_FIX=${OVERLAY_FIX:-true}           # drop donor-specific overlays, copy marble-specific overlays
INSTALLER=${INSTALLER:-baso4x}              # auto | base (META-INF from the base ROM, e.g. xiaomi.eu) | ours | baso4x (BaSO4X-style generated installer)
RECOVERY_SUPER=${RECOVERY_SUPER:-zst}      # generated installers: raw = images/super.img | zst = compressed (baso4x: root super.img.zst + bin/zstd; ours: images/super.img.zst + META-INF/zstd)
SUPER_SINGLE=${SUPER_SINGLE:-true}         # INSTALLER=base: true = single images/super.img (raw) | false = super.img.0..N like the base zip
RECOVERY_IMG=${RECOVERY_IMG:-}              # optional: URL/path of a custom recovery.img (OrangeFox etc.)
BOOT_IMG=${BOOT_IMG:-}                      # optional: boot.img URL/path, "true"/"bundled" = the Melt-Rebase release URL. false/empty = base boot.img
# Melt-Rebase 5.10.276 (rebuilt by @Yudharn): still Linux 5.10, but the
# epoll_pwait2 syscall is backported, which the Android 17 donor framework needs
# (the stock marble 5.10.236 kernel lacks it and the boot hangs). The local copy
# of this build was verified to contain __arm64_sys_epoll_pwait2.
BOOT_IMG_MELT=${BOOT_IMG_MELT:-https://github.com/yudharn/Builder/releases/download/5.10.270-Melt-Rebase-20260915_2014/boot.img}
case ${BOOT_IMG,,} in
    ""|false|0|no|off) BOOT_IMG="" ;;
    bundled|true|1|yes) BOOT_IMG="$BOOT_IMG_MELT" ;;
esac
GBOARD_APK=${GBOARD_APK:-https://github.com/yudharn/YouTube-Patched/releases/download/morphe-v2.7.0-dev.4-yt-21.49.128-ytm-9.50.51-gb-18.8.3.1022711984-p5.1.0/Gboard-18.8.3.1022711984-Morphe-5.1.0-NONROOT.apk}  # default Gboard (Morphe) installed as a system keyboard
GBOARD_DIR=${GBOARD_DIR:-product/app/LatinImeGoogle}
GBOARD_PACKAGE=${GBOARD_PACKAGE:-com.google.android.inputmethod.latin}   # package expected from GBOARD_APK
ZIP_LEVEL=${ZIP_LEVEL:-1}
ROM_VERSION=${ROM_VERSION:-}               # optional suffix for the output zip/artifact name (e.g. v1 -> ...-v1.zip)
KEEP_DOWNLOADS=${KEEP_DOWNLOADS:-false}
DEBLOAT_PACKAGES_FILE=${DEBLOAT_PACKAGES_FILE:-}   # default: <repo>/debloat_packages.txt
DEBLOAT_PRESET=${DEBLOAT_PRESET:-none}     # none | safe (= + remove every data-app)
DEBLOAT_SAFE_KEEP=${DEBLOAT_SAFE_KEEP:-"MIUIGallery"}  # data-app folders not removed by the safe preset
FIT_FALLBACK_EROFS=${FIT_FALLBACK_EROFS:-false}  # true: super does not fit -> vendor/odm become EROFS automatically. false: build fails with a clear message
IORAPD=${IORAPD:-auto}                      # persist.sys.stability.PrereadEnable: auto = false for A17 donors (no /dev/iorap_dev) | off = always false | keep = donor value
SHARED_LIB_FIX=${SHARED_LIB_FIX:-auto}      # A17 strict multiArch check: auto = legacy <library> mapping for 64-bit-only shared-library APKs | true | false
HW_CODEC_STOCK_VARIANT=${HW_CODEC_STOCK_VARIANT-}   # stock codec XML suffix to copy new variants from; empty = auto (marble: _ukee, the device's runtime variant)
HW_CODEC_FIX=${HW_CODEC_FIX:-true}         # HWCodecFix v1.7: rank hardware codecs + create the vendor codec XML variant(s) the donor properties request
DISPLAY_FRAME_UNLOCK=${DISPLAY_FRAME_UNLOCK:-false}  # true = pin SurfaceFlinger timers at 120 Hz (smoother, more battery)
EXTRACT_EROFS=${EXTRACT_EROFS:-}           # optional: a newer extract.erofs (tried first)
WORK=${WORK:-$PWD/work}
OUT=${OUT:-$PWD/out}

FIXED_TS=1230768000
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
VNDK_FALLBACK_DIR=${VNDK_FALLBACK_DIR:-$SCRIPT_DIR/../prebuilts/vndk}  # prebuilt com.android.vndk.vNN APEXes when the base lacks one
DEVICE_FILES_DIR=${DEVICE_FILES_DIR:-$SCRIPT_DIR/../devices/$TARGET_DEVICE}
KERNEL66=${KERNEL66:-auto}                # auto = use prebuilts/kernel66 when present | true | false
KERNEL66_DIR=${KERNEL66_DIR:-$SCRIPT_DIR/../prebuilts/kernel66}
KERNEL66_ON=false
DEBLOAT_PACKAGES_FILE=${DEBLOAT_PACKAGES_FILE:-$SCRIPT_DIR/../debloat_packages.txt}
BIN="$TOOLS_DIR/bin/Linux/x86_64"
PYBIN="$TOOLS_DIR/bin"
export PATH="$BIN:$PATH"
export LD_LIBRARY_PATH="$BIN/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# ------------------------------------------------------------------ util
c_blue=$'\e[1;34m'; c_yel=$'\e[1;33m'; c_red=$'\e[1;31m'; c_grn=$'\e[1;32m'; c_off=$'\e[0m'
log()  { printf '%s[port]%s %s\n' "$c_blue" "$c_off" "$*"; }
ok()   { printf '%s[ ok ]%s %s\n' "$c_grn" "$c_off" "$*"; }
warn() { printf '%s[warn]%s %s\n' "$c_yel" "$c_off" "$*" >&2
         [[ -n ${GITHUB_ACTIONS:-} ]] && printf '::warning::%s\n' "$*"; return 0; }
die()  { printf '%s[fail]%s %s\n' "$c_red" "$c_off" "$*" >&2
         [[ -n ${GITHUB_ACTIONS:-} ]] && printf '::error::%s\n' "$*"; exit 1; }
trap 'die "failed at line $LINENO: $BASH_COMMAND"' ERR

is_true()   { [[ ${1,,} == true || $1 == 1 || ${1,,} == yes ]]; }
# in_list WORD "space separated list" (the list is intentionally word-split)
# shellcheck disable=SC2048,SC2086
in_list()   { local x=$1 i; shift; for i in $*; do if [[ $i == "$x" ]]; then return 0; fi; done; return 1; }
group_start(){ [[ -n ${GITHUB_ACTIONS:-} ]] && echo "::group::$*"; log "== $* =="; }
group_end()  { [[ -n ${GITHUB_ACTIONS:-} ]] && echo "::endgroup::"; return 0; }
dfree()      { df -h "$WORK" | awk 'NR==2{print "free disk: "$4}'; }

get_prop() { # file key -> value (last line wins)
    [[ -f $1 ]] || return 0
    grep -E "^$2=" "$1" 2>/dev/null | tail -n1 | cut -d= -f2- || true
}

set_prop() { # file key value (replace or append)
    local f=$1 k=$2 v=$3 ek ev
    [[ -f $f ]] || return 0
    ek=$(printf '%s' "$k" | sed 's/[.[\*^$/]/\\&/g')
    ev=$(printf '%s' "$v" | sed 's/[&/\]/\\&/g')
    if grep -qE "^${ek}=" "$f"; then
        sed -i "s/^${ek}=.*/${k}=${ev}/" "$f"
    else
        # a prop file without a trailing newline would swallow the new key into its
        # last line and silently drop that property
        if [[ -s $f && -n $(tail -c1 "$f") ]]; then printf '\n' >> "$f"; fi
        printf '%s=%s\n' "$k" "$v" >> "$f"
    fi
}

need() { local t; for t in "$@"; do command -v "$t" >/dev/null || die "tool missing: $t"; done; }

# extras: AOD overlay, static RRO signatures, Millet, unlock device_features, patch signature services.jar (functions only)
# shellcheck source=port_extras.sh
source "$SCRIPT_DIR/port_extras.sh"
# shellcheck source=port_arch64.sh
source "$SCRIPT_DIR/port_arch64.sh"
# shellcheck source=port_gms.sh
source "$SCRIPT_DIR/port_gms.sh"
# shellcheck source=port_chrome.sh
source "$SCRIPT_DIR/port_chrome.sh"
# shellcheck source=port_apps.sh
source "$SCRIPT_DIR/port_apps.sh"

# ------------------------------------------------------------------ fetch
fetch() { # src dest_dir name -> echo path
    local src=$1 dir=$2 name=$3
    if [[ $src =~ ^https?:// ]]; then
        mkdir -p "$dir"
        log "download $name: $src" >&2
        if command -v aria2c >/dev/null; then
            aria2c -x16 -s16 -k1M --file-allocation=none --console-log-level=warn \
                   --summary-interval=60 -d "$dir" -o "$name" "$src" >&2
        else
            curl -fL --retry 3 -o "$dir/$name" "$src" >&2
        fi
        echo "$dir/$name"
    else
        [[ -f $src ]] || die "file not found: $src"
        readlink -f "$src"
    fi
}

check_url() { # label url
    local label=$1 url=$2 code name
    [[ $url =~ ^https?:// ]] || return 0
    name=${url%%\?*}; name=${name##*/}
    case $name in
        *.zip|*.tgz|*.tar.gz|*.tar|*.tar.zst|*.tar.xz|*.bin|*.img|*.apk|*.apkm|*.apks|*.xapk) ;;
        *) warn "$label: file name '$name' does not end in .zip/.tgz/.img/.apk/.apkm/.apks/.xapk - the URL is probably truncated" ;;
    esac
    code=$(curl -sL -r 0-0 -o /dev/null -w '%{http_code}' --retry 2 --max-time 60 "$url" || echo 000)
    case $code in
        200|206) ok "$label: URL reachable ($name)" ;;
        404) die "$label: file not found (HTTP 404). Check the full URL up to .zip: $url" ;;
        *)   die "$label: URL unreachable (HTTP $code): $url" ;;
    esac
}

# ------------------------------------------------------------------ unpack ROM
# unpack_rom <rom_file> <out_images_dir> <prefix> [partitions,comma,separated|all]
unpack_rom() {
    local rom=$1 dst=$2 pfx=$3 want=${4:-all}
    local tmp="$WORK/tmp_$pfx" magic
    rm -rf "$tmp"; mkdir -p "$dst" "$tmp"
    magic=$(head -c 4 "$rom" | od -An -tx1 | tr -d ' \n')

    case $magic in
        504b0304) # zip
            if unzip -l "$rom" payload.bin >/dev/null 2>&1; then
                log "[$pfx] OTA zip -> payload.bin"
                unzip -p "$rom" META-INF/com/google/android/updater-script > "$tmp/updater-script" 2>/dev/null || true
                detect_anti "$tmp" "$pfx"
                unzip -p "$rom" payload.bin > "$tmp/payload.bin"
                unpack_payload "$tmp/payload.bin" "$dst" "$pfx" "$want"
            else
                log "[$pfx] zip fastboot -> images/"
                unzip -q "$rom" -d "$tmp"
                collect_images "$tmp" "$dst" "$pfx"
            fi ;;
        43724155) # CrAU
            unpack_payload "$rom" "$dst" "$pfx" "$want" ;;
        1f8b*|fd377a58|28b52ffd) # tgz / txz / tar.zst
            log "[$pfx] fastboot tar -> images/"
            tar -xf "$rom" -C "$tmp"
            collect_images "$tmp" "$dst" "$pfx" ;;
        *)
            die "[$pfx] unknown ROM format (magic $magic)" ;;
    esac

    if ! is_true "$KEEP_DOWNLOADS" && [[ $rom == "$WORK/dl/"* ]]; then rm -f "$rom"; fi
    rm -rf "$tmp"
    unpack_super "$dst" "$pfx"
}

env_get() { # file KEY -> value (from the lp_tool.py output)
    sed -n "s/^$2=\"\{0,1\}\([^\"]*\)\"\{0,1\}\$/\1/p" "$1" | tail -n1
}

# Partitions to unpack from the donor: PORT_PARTITIONS plus the donor
# vendor/odm images, which hw_codec_fix needs to read the donor's original
# codec XML variant names and binary strings. They are not ported unless they
# are in PORT_PARTITIONS and are removed after hw_codec_fix has run.
donor_unpack_partitions() {
    local parts=${PORT_PARTITIONS// /,} p
    if is_true "$HW_CODEC_FIX"; then
        for p in vendor odm; do
            if ! in_list "$p" "$PORT_PARTITIONS" && [[ ,$parts, != *,$p,* ]]; then
                parts+="${parts:+,}$p"
            fi
        done
    fi
    printf '%s\n' "$parts"
}

load_base_env() { # load base info (super/payload/anti) into globals
    unset SUPER_LAYOUT SUPER_LAYOUT_MAGIC LP_SUPER_SIZE LP_METADATA_MAX LP_METADATA_SLOTS LP_BLOCK_SIZE LP_VIRTUAL_AB \
          LP_GROUPS LP_PARTITIONS LP_PARTITION_SIZES PAYLOAD_PARTITIONS \
          PAYLOAD_DYN_PARTITIONS PAYLOAD_DYN_GROUPS PAYLOAD_SNAPSHOT PAYLOAD_VABC ANTI_VER
    local f
    for f in "$WORK/base.env" "$WORK/base_lp.env" "$WORK/base_payload.env"; do
        # shellcheck disable=SC1090
        if [[ -f $f ]]; then source "$f"; fi
    done
}

detect_anti() { # src pfx -> store the firmware ANTI_VER in $WORK/<pfx>.env
    local src=$1 pfx=$2 f anti
    while IFS= read -r -d '' f; do
        anti=$(grep -oE 'CURRENT_ANTI_VER=[0-9]+' "$f" | head -n1 | cut -d= -f2 || true)
        if [[ -n $anti ]]; then
            echo "ANTI_VER=$anti" >> "$WORK/${pfx}.env"
            log "[$pfx] anti-rollback firmware: $anti (${f#"$src"/})"
            return 0
        fi
    done < <(find "$src" -maxdepth 6 -type f \
        \( -name 'flash_all*.sh' -o -name 'updater-script' -o -name '*.bat' -o -iname '*install*.sh' \) \
        -print0 2>/dev/null)
    return 0
}

# The base ROM may ship firmware (xbl/abl/tz/...). If the phone anti-rollback is newer
# than the base firmware, flashing the older firmware can brick. The phone anti value is
# supplied by the user via the device_anti input (the `fastboot getvar anti` result).
anti_rollback_check() {
    [[ -n ${DEVICE_ANTI:-} ]] || return 0
    [[ $DEVICE_ANTI =~ ^[0-9]+$ ]] || die "device_anti must be a number (the 'fastboot getvar anti' result), not '$DEVICE_ANTI'"
    if [[ ! ${ANTI_VER:-} =~ ^[0-9]+$ ]]; then
        warn "device_anti=$DEVICE_ANTI is set, but the base firmware anti cannot be read (e.g. the xiaomi.eu recovery zip stores no CURRENT_ANTI_VER). Check manually: fastboot getvar anti"
        return 0
    fi
    if (( DEVICE_ANTI > ANTI_VER )); then
        die "anti-rollback: phone anti=$DEVICE_ANTI > base firmware anti=$ANTI_VER. The base firmware is older and can brick. Use a base ROM with anti >= $DEVICE_ANTI."
    fi
    ok "anti-rollback safe: phone anti=$DEVICE_ANTI <= base firmware anti=$ANTI_VER"
}

unpack_payload() { # payload dst pfx want
    local pl=$1 dst=$2 pfx=$3 want=$4 list="" p avail
    python3 "$SCRIPT_DIR/lp_tool.py" payload "$pl" > "$WORK/${pfx}_payload.env"
    avail=$(env_get "$WORK/${pfx}_payload.env" PAYLOAD_PARTITIONS)
    log "[$pfx] payload contents: $avail"
    if [[ $want != all ]]; then
        for p in ${want//,/ }; do
            if in_list "$p" "$avail"; then list+="${list:+,}$p"; fi
        done
        [[ -n $list ]] || die "[$pfx] no $want partitions in the payload"
        list="-p $list"
    fi
    log "[$pfx] payload-dumper-go ${list:-(all partitions)}"
    # shellcheck disable=SC2086  # the list is intentionally split (empty = all)
    if ! payload-dumper-go -c "$(nproc)" $list -o "$dst" "$pl" > "$WORK/pdg_$pfx.log" 2>&1; then
        tail -n 30 "$WORK/pdg_$pfx.log" >&2; die "[$pfx] payload-dumper-go failed"
    fi
    rm -f "$pl"
}

# merge super from 1..n files (raw / sparse / zstd, may be split) -> dst/super.img(.zst)
assemble_super() { # dst_dir part...
    local dst=$1 magic; shift
    magic=$(head -c 4 "$1" | od -An -tx1 | tr -d ' \n')
    log "super found: $(printf '%s ' "${@##*/}")(magic $magic)"
    if [[ $# -eq 1 ]]; then
        if [[ $magic == 28b52ffd ]]; then mv -f "$1" "$dst/super.img.zst"; else mv -f "$1" "$dst/super.img"; fi
        return 0
    fi
    case $magic in
        28b52ffd) cat "$@" | zstd -d -q -o "$dst/super.img" ;;
        3aff26ed) simg2img "$@" "$dst/super.img" ;;
        *)        cat "$@" > "$dst/super.img" ;;
    esac
    rm -f "$@"
}

collect_images() { # src_tree dst pfx
    local src=$1 dst=$2 pfx=$3 dir f sparts=()
    log "[$pfx] ROM contents (60 largest files):"
    find "$src" -type f -printf '%s %P\n' | sort -rn | head -n 60 | \
        awk '{printf "    %10.1f MB  %s\n", $1/1048576, $2}'
    dir=$(dirname "$(find "$src" -type f -name 'boot.img' | head -n1)")
    [[ -d $dir && $dir != . ]] || die "[$pfx] boot.img / images folder not found in the ROM"
    detect_anti "$src" "$pfx"
    # keep the base ROM META-INF (recovery installer) for INSTALLER=base
    local meta
    meta=$(find "$src" -maxdepth 3 -type d -name META-INF | head -n1)
    if [[ -n $meta && -e $meta/com/google/android/update-binary ]]; then
        rm -rf "$WORK/${pfx}_META-INF"; cp -a "$meta" "$WORK/${pfx}_META-INF"
        log "[$pfx] META-INF kept ($(find "$meta" -type f | wc -l) files)"
    fi
    # super may be named super.img / super.img.zst / super.zst / split .0 .1 ... in any folder
    mapfile -t sparts < <(find "$src" -type f -iname 'super*' ! -iname 'super_empty*' \
        ! -iname '*.txt' ! -iname '*.sh' ! -iname '*.bat' ! -iname '*.md5' ! -iname '*.sha*' | sort -V)
    if [[ ${#sparts[@]} -gt 0 ]]; then
        # path relative to the zip root (parent of META-INF, or parent of the images folder)
        local zroot
        if [[ -n $meta ]]; then zroot=$(dirname "$meta"); else zroot=$(dirname "$dir"); fi
        {
            echo "SUPER_LAYOUT=\"$(for f in "${sparts[@]}"; do printf '%s ' "${f#"$zroot"/}"; done)\""
            echo "SUPER_LAYOUT_MAGIC=$(head -c 4 "${sparts[0]}" | od -An -tx1 | tr -d ' \n')"
        } >> "$WORK/${pfx}.env"
        assemble_super "$dst" "${sparts[@]}"
    else
        warn "[$pfx] no super* files in the ROM"
    fi
    find "$dir" -maxdepth 1 -type f -name '*.img' -exec mv -t "$dst" {} +
}

unpack_super() { # dst pfx  (if super.img exists: split into logical partitions)
    local dst=$1 pfx=$2 sup="$1/super.img" n sz base
    if [[ -f $sup.zst ]]; then log "[$pfx] decompress super.img.zst"; zstd -d --rm -q "$sup.zst" -o "$sup"; fi
    [[ -f $sup ]] || return 0
    if python3 "$SCRIPT_DIR/lp_tool.py" sparse "$sup"; then
        log "[$pfx] simg2img super.img"
        simg2img "$sup" "$sup.raw" && mv -f "$sup.raw" "$sup"
    fi
    python3 "$SCRIPT_DIR/lp_tool.py" super "$sup" > "$WORK/${pfx}_lp.env"
    cat "$WORK/${pfx}_lp.env"
    mkdir -p "$dst/lp"
    log "[$pfx] lpunpack super.img"
    python3 "$PYBIN/lpunpack.py" "$sup" "$dst/lp" >/dev/null
    rm -f "$sup"
    for n in $(env_get "$WORK/${pfx}_lp.env" LP_PARTITION_SIZES); do
        sz=${n##*:}; n=${n%:*}
        [[ $sz -gt 0 && -f $dst/lp/$n.img ]] || continue
        base=${n%_a}; base=${base%_b}
        mv -f "$dst/lp/$n.img" "$dst/$base.img"
    done
    rm -rf "$dst/lp"
}

# ------------------------------------------------------------------ fs extract / repack
sanity_file() { # partition -> file that must exist after extraction
    case $1 in
        system) echo system/build.prop ;;
        vendor) echo build.prop ;;
        product|system_ext|mi_ext) echo etc/build.prop ;;
        *) echo "" ;;
    esac
}

verify_extract() { # root name -> 0 if complete
    local root=$1 name=$2 cfg exp got key files empty
    cfg="$root/config/${name}_fs_config"
    [[ -d $root/$name && -s $cfg ]] || { warn "$name: extracted folder/config missing"; return 1; }
    exp=$(wc -l < "$cfg")
    got=$(find "$root/$name" | wc -l)
    log "  $name: $got files/folders, fs_config $exp entries"
    key=$(sanity_file "$name")
    if [[ -n $key && ! -e $root/$name/$key ]]; then
        warn "$name: $key missing after extraction"; return 1
    fi
    # fs_config has synthetic entries ("/", lost+found) -> tolerate 2 + 3%
    if [[ $(( exp - got )) -gt $(( 2 + exp * 3 / 100 )) ]]; then
        warn "$name: extraction incomplete ($got of $exp)"; return 1
    fi
    # extract.erofs can exit 0 and still write empty files: the entry count matches the
    # fs_config, but the content is missing (0-byte APKs/libs -> the image repacks
    # "successfully" and the ROM bootloops). Real ROMs do have a few stubs, so only a
    # large share of empty files counts as broken.
    files=$(find "$root/$name" -type f | wc -l)
    empty=$(find "$root/$name" -type f -size 0 | wc -l)
    if [[ $files -gt 200 && $empty -gt $(( files / 2 )) ]]; then
        warn "$name: $empty of $files files are empty (0 bytes) -> extraction produced no content, retrying"
        return 1
    fi
    if [[ $files -gt 200 && $empty -gt $(( files / 10 )) ]]; then
        log "  $name: note: $empty of $files files are empty (0 bytes, stubs in the source or partial extraction)"
    fi
    return 0
}

# extract.erofs writes the fs_config/file_contexts keys with the mount point
# stripped ("/bin/init"), while fspatch/contextpatch, e2fsdroid and mkfs.erofs
# look them up with it ("system/bin/init"). If that mismatch is not repaired,
# every lookup misses and both repackers fall back to uid/gid 0:0 and
# u:object_r:system_file for every file: the image repacks fine and cannot boot
# (issue #2). configfix.py rewrites the keys and refuses a config that does not
# match the extracted tree. Ext4 (imgextractor) keys are already correct.
config_rewrite() { # root name
    local root=$1 name=$2 logf line tag
    # base/vendor, base_arch/system and port/system are extracted from different
    # roots: keep their logs apart instead of overwriting config_system_*.log
    tag=$(printf '%s' "$root" | md5sum | cut -c1-8)
    logf="$WORK/config_${name}_${tag}.log"
    if ! python3 "$SCRIPT_DIR/configfix.py" normalize "$root" "$name" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "$name: fs_config/file_contexts do not match the extracted tree -> labels/owners would be lost (do not flash this build)"
    fi
    while IFS= read -r line; do log "  $line"; done < "$logf"
    if ! python3 "$SCRIPT_DIR/configfix.py" verify "$root" "$name" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "$name: fs_config/file_contexts are incomplete or lost the SELinux labels (do not flash this build)"
    fi
    while IFS= read -r line; do log "  $line"; done < "$logf"
}

extract_img() { # img out_root
    local img=$1 root=$2 t name lg thr tl ok=0 tools=()
    name=$(basename "$img" .img)
    lg="$WORK/extract_$name.log"
    if python3 "$SCRIPT_DIR/lp_tool.py" sparse "$img"; then simg2img "$img" "$img.raw"; mv -f "$img.raw" "$img"; fi
    t=$(gettype -i "$img" 2>/dev/null || true)
    mkdir -p "$root"
    case $t in
        erofs)
            thr=$(nproc); if [[ $thr -gt 4 ]]; then thr=4; fi
            if [[ -n ${EXTRACT_EROFS:-} ]]; then tools+=("$EXTRACT_EROFS"); fi
            tools+=("$BIN/extract.erofs")
            for tl in "${tools[@]}"; do
                rm -rf "${root:?}/$name" "$root/config/${name}_"*
                # timeout: a stuck extractor counts as failed -> try the next extractor
                if timeout "${EXTRACT_TIMEOUT:-1800}" "$tl" -x -i "$img" -o "$root" -T"$thr" > "$lg" 2>&1 \
                        && verify_extract "$root" "$name"; then
                    ok=1; log "  $name extracted with $tl"
                    config_rewrite "$root" "$name"
                    break
                fi
                warn "$name: extractor $tl failed/incomplete, log:"
                tail -n 15 "$lg" >&2
            done ;;
        ext)
            python3 "$PYBIN/imgextractor/imgextractor.py" "$img" "$root" > "$lg" 2>&1 || true
            if verify_extract "$root" "$name"; then ok=1; config_rewrite "$root" "$name"; else tail -n 15 "$lg" >&2; fi ;;
        *)  die "unknown fs type for $name.img: '$t'" ;;
    esac
    [[ $ok == 1 ]] || die "extract $name.img failed/incomplete (type $t). See the log above."
}

prep_config() { # root name
    local root=$1 name=$2 fsc fcc
    fsc="$root/config/${name}_fs_config"
    fcc="$root/config/${name}_file_contexts"
    # The repackers take uid/gid/mode from fs_config and the SELinux label from
    # file_contexts; with an empty file both silently fall back to root:root and
    # u:object_r:system_file. That produces a flashable image that cannot boot,
    # so an empty config aborts the build instead (issue #2).
    [[ -s $fsc ]] || die "$name: fs_config is empty/missing -> repack would lose every owner/mode (do not flash this build)"
    [[ -s $fcc ]] || die "$name: file_contexts is empty/missing -> repack would label every file system_file (do not flash this build)"
    mkdir -p "$root/$name/lost+found"
    touch -t 200901010000.00 "$root/$name/lost+found"
    python3 "$PYBIN/fspatch.py"     "$root/$name" "$fsc" >/dev/null
    python3 "$PYBIN/contextpatch.py" "$root/$name" "$fcc" >/dev/null
}

# count regular files inside an EROFS image (dump.erofs -S). Empty output if unavailable.
erofs_file_count() { # img
    local img=$1 t n
    for t in "${EXTRACT_EROFS:+$(dirname "$EXTRACT_EROFS")/dump.erofs}" "$BIN/dump.erofs" "$BIN/erofs/dump.erofs"; do
        [[ -x $t ]] || continue
        n=$("$t" -S "$img" 2>/dev/null | awk '/Filesystem regular file count/ {print $NF; exit}')
        if [[ ${n:-} =~ ^[0-9]+$ ]]; then echo "$n"; return 0; fi
    done
    return 1
}

repack_erofs() { # root name out_img
    local root=$1 name=$2 img=$3 src_n img_n lg
    prep_config "$root" "$name"
    lg="$WORK/mkfs_${name}.log"
    if ! mkfs.erofs -z"$EROFS_COMP" -T"$FIXED_TS" --mount-point "/$name" \
            --fs-config-file "$root/config/${name}_fs_config" \
            --file-contexts  "$root/config/${name}_file_contexts" \
            "$img" "$root/$name" > "$lg" 2>&1; then
        tail -n 20 "$lg" >&2
        die "mkfs.erofs $name failed (the image would be incomplete -> bootloop). Log: $lg"
    fi
    # mkfs.erofs only warns (and uses the built-in defaults) when a path is not
    # in fs_config: that is exactly how every file ended up root:root in issue #2.
    if grep -qE 'failed to (find|lookup)' "$lg"; then
        grep -E 'failed to (find|lookup)' "$lg" | head -n 5 >&2
        die "mkfs.erofs $name: fs_config lookup failed -> files would be packed with default owner/mode (do not flash this build). Log: $lg"
    fi
    # a "successful" mkfs is not proof that every file made it into the image
    src_n=$(find "$root/$name" -type f | wc -l)
    if img_n=$(erofs_file_count "$img"); then
        if [[ $img_n -ne $src_n ]]; then
            die "erofs $name: the image has $img_n files but the folder has $src_n -> packing lost files (do not flash this build)"
        fi
        log "  $name erofs: $img_n files, $(( $(stat -c%s "$img") / 1048576 )) MB"
    fi
}

# one-line content summary of a port partition, printed before packing. It is the
# reference for "files are missing from the final image" reports: compare the log
# numbers with the image (both mkfs.erofs and e2fsdroid verify the packed count).
content_summary() { # partition
    local p=$1 d="$P_FS/$1" a=""
    [[ -d $d ]] || return 0
    [[ -d $d/overlay ]] && a+=" overlay=$(find "$d/overlay" -type f -name '*.apk' | wc -l)apk"
    [[ -d $d/lib ]] && a+=" lib=$(find "$d/lib" -maxdepth 1 -type f | wc -l)"
    [[ -d $d/lib64 ]] && a+=" lib64=$(find "$d/lib64" -maxdepth 1 -type f | wc -l)"
    [[ -d $d/framework ]] && a+=" framework=$(find "$d/framework" -maxdepth 1 -type f | wc -l)"
    log "  $p content: $(find "$d" -type f | wc -l) files$a"
}

# ext4: size = content x EXT4_MARGIN_PCT% (+ inodes, + headroom if rw). e2fsdroid out of
# space -> grow by EXT4_RETRY_PCT% and retry. rw images without resize_inode (like AOSP builds)
# so dozens of MB are not wasted on backup GDTs.
repack_ext4() { # root name out_img rw(true/false)
    local root=$1 name=$2 img=$3 rw=$4 inodes blocks try=0 share=(-s) feat="^has_journal"
    prep_config "$root" "$name"
    inodes=$(( $(wc -l < "$root/config/${name}_fs_config") + 64 ))
    blocks=$(du -s --block-size=4096 "$root/$name" | cut -f1)
    blocks=$(( blocks * EXT4_MARGIN_PCT / 100 + inodes / 16 + 2048 ))
    if is_true "$rw"; then
        share=()
        feat+=",^resize_inode"
        blocks=$(( blocks + EXT4_HEADROOM_MB * 256 ))
    fi
    while :; do
        rm -f "$img"
        mke2fs -q -O "$feat" -L "$name" -I 256 -N "$inodes" -M "/$name" -m 0 \
               -t ext4 -b 4096 "$img" "$blocks" >/dev/null
        if e2fsdroid -e -T "$FIXED_TS" "${share[@]}" \
               -C "$root/config/${name}_fs_config" \
               -S "$root/config/${name}_file_contexts" \
               -f "$root/$name" -a "/$name" "$img" >/dev/null 2>"$WORK/e2fsdroid.log"; then
            break
        fi
        try=$((try + 1))
        [[ $try -lt 7 ]] || { cat "$WORK/e2fsdroid.log" >&2; die "e2fsdroid $name failed"; }
        warn "$name: ext4 space too small, growing by ${EXT4_RETRY_PCT}% (attempt $try)"
        blocks=$(( blocks * EXT4_RETRY_PCT / 100 ))
    done
    if ! is_true "$rw"; then
        resize2fs -f -M "$img" >/dev/null 2>&1 || true
    fi
    log "  $name ext4: $(( $(stat -c%s "$img") / 1048576 )) MB (rw=$rw)"
}

# erofs_extract_target <img> <path in image> <outdir>
# Extract part of an EROFS image. extract.erofs 2.0.0 (erofs-utils v1.9.4) can exit 0
# without extracting anything for -X, and '-X ... -r' segfaults on arm64 after extracting.
# So the result is checked from the files (not the exit code), then retried with -r and the toolkit binary.
erofs_extract_target() {
    local img=$1 target=$2 out=$3 tool extra
    local -a tools=()
    [[ -n ${EXTRACT_EROFS:-} ]] && tools+=("$EXTRACT_EROFS")
    tools+=("$BIN/extract.erofs")
    for tool in "${tools[@]}"; do
        [[ -x $tool ]] || continue
        for extra in "" "-r"; do
            rm -rf "$out"
            # shellcheck disable=SC2086  # $extra is intentionally empty or '-r'
            timeout "${EXTRACT_TIMEOUT:-1800}" "$tool" -i "$img" -X "$target" $extra -o "$out" >/dev/null 2>&1 || true
            if [[ -n $(find "$out" -type f ! -path '*/config/*' -print -quit 2>/dev/null) ]]; then return 0; fi
        done
    done
    rm -rf "$out"
    return 1
}

# ------------------------------------------------------------------ VINTF check
# the vendor/odm manifest target-level must exist in the FRAMEWORK compatibility matrix
# (/system/etc/vintf/compatibility_matrix.<level>.xml). If missing, that level's matrix is
# copied from the base system into the port /system/etc/vintf. vendor/odm vintf files are untouched.
check_vintf() {
    local levels="" lv f matrices sysd="$P_FS/system/system/etc/vintf" missing="" plat
    plat=$(get_prop "$B_FS/vendor/build.prop" ro.board.platform)
    while IFS= read -r -d '' f; do
        lv=$(grep -oE 'target-level="[0-9]+"' "$f" | grep -oE '[0-9]+' | head -n1 || true)
        [[ -n $lv ]] && levels+=" $lv"
    done < <(find "$B_FS/vendor/etc/vintf" "$B_FS/odm/etc/vintf" -maxdepth 2 -type f -name 'manifest*.xml' -print0 2>/dev/null || true)
    levels=$(tr ' ' '\n' <<< "$levels" | grep -v '^$' | sort -u | tr '\n' ' ' || true)
    if [[ ! -d $sysd ]]; then warn "VINTF: $sysd does not exist"; return 0; fi
    matrices=$(find "$sysd" -maxdepth 1 -name 'compatibility_matrix.*.xml' -printf '%f ' | sed 's/compatibility_matrix\.//g; s/\.xml//g')
    log "VINTF: vendor/odm target-level: ${levels:-?} (platform ${plat:-?}, sku $TARGET_DEVICE)"
    log "VINTF: donor framework supports levels: $matrices"
    if [[ -z ${levels// /} ]]; then warn "VINTF: vendor target-level not found"; return 0; fi
    for lv in $levels; do
        if in_list "$lv" "$matrices"; then ok "VINTF: level $lv supported by the donor framework"; else missing+=" $lv"; fi
    done
    [[ -n $missing ]] || return 0

    if ! is_true "$VINTF_COMPAT"; then
        warn "VINTF: level$missing NOT in the donor framework -> bootloop risk / 'internal problem' dialog"
        return 0
    fi
    # take compatibility_matrix.<level>.xml from the base system ROM (older Android still has it)
    local img="$B_IMG/system.img" tmp="$WORK/base_vintf" t src
    if [[ ! -f $img ]]; then warn "VINTF: base system.img does not exist, level$missing cannot be patched"; return 0; fi
    rm -rf "$tmp"; mkdir -p "$tmp"
    t=$(gettype -i "$img" 2>/dev/null || true)
    if [[ $t == erofs ]]; then
        erofs_extract_target "$img" system/etc/vintf "$tmp" \
            || warn "VINTF: extractor failed to extract system/etc/vintf from the base system (check the extract.erofs version)"
    else
        python3 "$PYBIN/imgextractor/imgextractor.py" "$img" "$tmp" >/dev/null 2>&1 || true
    fi
    for lv in $missing; do
        src=$(find "$tmp" -type f -path "*/etc/vintf/compatibility_matrix.$lv.xml" | head -n1)
        if [[ -n $src ]]; then
            cp -f "$src" "$sysd/compatibility_matrix.$lv.xml"
            chmod 0644 "$sysd/compatibility_matrix.$lv.xml"
            ok "VINTF: compatibility_matrix.$lv.xml copied from the base system (level $lv now recognized)"
        else
            warn "VINTF: level $lv is NOT in the donor framework or the base system -> bootloop risk"
        fi
    done
    rm -rf "$tmp"
    warn "VINTF: vendor level$missing older than what the donor Android supports. Matrix already patched, but old HALs can still be unrecognized by the new framework - check logcat after boot"
}

# ------------------------------------------------------------------ VNDK / linker
# prebuilt VNDK APEX fallback: the base ROM is the preferred source, this only
# helps when the base does not ship the version the vendor links against.
vndk_find_fallback() { # ver -> path
    local ver=$1
    [[ -d ${VNDK_FALLBACK_DIR:-} ]] || return 0
    find "$VNDK_FALLBACK_DIR" -maxdepth 1 -type f \
        -name "com.android.vndk.v$ver.*apex" | sort | head -n1
}

# older vendors (ro.vndk.version <= 34) link VNDK libraries from the com.android.vndk.vNN APEX
# in system_ext/system. New Android no longer ships it -> take it from the base ROM.
vndk_compat() {
    local ver apexd have f tmp="$WORK/base_apex" t img sub found
    ver=$(get_prop "$B_FS/vendor/build.prop" ro.vndk.version)
    if [[ ! $ver =~ ^[0-9]+$ ]]; then log "VNDK: vendor ro.vndk.version '${ver:-empty}' (does not use VNDK), skipped"; return 0; fi
    have=$(find "$P_FS/system_ext/apex" "$P_FS/system/system/apex" -maxdepth 1 -name "com.android.vndk.v$ver.*apex" -printf '%f ' 2>/dev/null || true)
    if [[ -n ${have// /} ]]; then ok "VNDK: vendor needs v$ver, already present in the port ($have)"; vndk_declare "$ver"; return 0; fi
    log "VNDK: vendor needs VNDK v$ver, the APEX is missing from the donor system -> copied from the base"
    rm -rf "$tmp"; mkdir -p "$tmp"
    for img in system_ext system; do
        [[ -f $B_IMG/$img.img ]] || continue
        if [[ $img == system ]]; then sub=system/apex; else sub=apex; fi
        t=$(gettype -i "$B_IMG/$img.img" 2>/dev/null || true)
        if [[ $t == erofs ]]; then
            erofs_extract_target "$B_IMG/$img.img" "$sub" "$tmp/$img" \
                || warn "VNDK: extractor failed to extract $sub from the base $img.img (check the extract.erofs version)"
        else
            python3 "$PYBIN/imgextractor/imgextractor.py" "$B_IMG/$img.img" "$tmp/$img" >/dev/null 2>&1 || true
        fi
    done
    found=$(find "$tmp" -type f -name "com.android.vndk.v$ver.*apex" | head -n1)
    local from=base
    if [[ -z $found ]]; then
        found=$(vndk_find_fallback "$ver")
        from="prebuilt fallback"
        if [[ -n $found ]]; then
            log "VNDK: com.android.vndk.v$ver not in the base, using the prebuilt $(basename "$found")"
        fi
    fi
    if [[ -z $found ]]; then
        warn "VNDK: com.android.vndk.v$ver is not in the base ROM or $VNDK_FALLBACK_DIR -> very likely a bootloop / dead HAL"
        rm -rf "$tmp"; return 0
    fi
    apexd="$P_FS/system_ext/apex"; mkdir -p "$apexd"
    cp -f "$found" "$apexd/"; chmod 0644 "$apexd/$(basename "$found")"
    ok "VNDK: $(basename "$found") ($(( $(stat -c%s "$found") / 1048576 )) MB) copied from the $from into system_ext/apex"
    rm -rf "$tmp"
    vndk_declare "$ver"
}

# the framework manifest must declare the <vendor-ndk> version the vendor device matrix asks for.
# New Android no longer writes old vendor-ndk -> add a framework manifest fragment.
vndk_declare() {
    local ver=$1 d f
    for d in "$P_FS/system/system" "$P_FS/system_ext" "$P_FS/product"; do
        [[ -d $d/etc/vintf ]] || continue
        if grep -lsE "<version>[[:space:]]*${ver}[[:space:]]*</version>" "$d"/etc/vintf/manifest.xml "$d"/etc/vintf/manifest/*.xml 2>/dev/null \
            | xargs -r grep -l '<vendor-ndk>' 2>/dev/null | grep -q .; then
            ok "VINTF: vendor-ndk $ver already declared by the framework ($(basename "$d"))"
            return 0
        fi
    done
    d="$P_FS/system/system/etc/vintf/manifest"
    if [[ ! -d $P_FS/system/system/etc/vintf ]]; then warn "VINTF: port system/etc/vintf missing, vendor-ndk $ver cannot be declared"; return 0; fi
    mkdir -p "$d"; f="$d/vendor_ndk_v$ver.xml"
    printf '<manifest version="1.0" type="framework">\n    <vendor-ndk>\n        <version>%s</version>\n    </vendor-ndk>\n</manifest>\n' "$ver" > "$f"
    chmod 0644 "$f"; chmod 0755 "$d"
    ok "VINTF: vendor-ndk $ver declared in system/etc/vintf/manifest/$(basename "$f")"
}

# reverse direction: what the vendor/odm device matrix REQUIRES (vendor-ndk, system-sdk,
# required framework HALs) must be provided by the port framework manifest.
vintf_device_check() {
    local args=() f d n
    while IFS= read -r -d '' f; do args+=(--device-matrix "$f"); done \
        < <(find "$B_FS/vendor/etc/vintf" "$B_FS/odm/etc/vintf" -maxdepth 1 -type f -name 'compatibility_matrix*.xml' -print0 2>/dev/null || true)
    if [[ ${#args[@]} -eq 0 ]]; then warn "VINTF: vendor/odm device compatibility matrix not found, check skipped"; return 0; fi
    for d in "$P_FS/system/system" "$P_FS/system_ext" "$P_FS/product"; do
        if [[ -d $d ]]; then args+=(--framework "$d"); fi
    done
    python3 "$SCRIPT_DIR/vintf_check.py" "${args[@]}" > "$WORK/vintf_device.log" 2>&1 || true
    while IFS= read -r d; do printf '    %s\n' "$d"; done < "$WORK/vintf_device.log"
    n=$(sed -n 's/^RESULT //p' "$WORK/vintf_device.log" | tail -n1)
    if [[ ${n:-0} =~ ^[0-9]+$ ]] && (( ${n:-0} > 0 )); then
        warn "VINTF: $n vendor device matrix requirements not met by the port framework -> 'internal problem' dialog / related HAL failure (see MISSING)"
    else
        ok "VINTF: all vendor/odm device matrix requirements met by the port framework"
    fi
}

linker_check() {
    local args=() d
    for d in vendor odm; do
        if [[ -d $B_FS/$d ]]; then args+=(--check "$B_FS/$d" --apex "$B_FS/$d/apex"); fi
    done
    for d in "$P_FS/system/system" "$P_FS/system_ext" "$P_FS/product"; do
        if [[ -d $d ]]; then args+=(--provide "$d"); fi
    done
    for d in "$P_FS/system/system/apex" "$P_FS/system_ext/apex"; do
        if [[ -d $d ]]; then args+=(--apex "$d"); fi
    done
    log "linker: checking vendor/odm ELF dependencies (DT_NEEDED) ..."
    timeout 900 python3 "$SCRIPT_DIR/linker_check.py" "${args[@]}" \
        --erofs-extract "${EXTRACT_EROFS:-$BIN/extract.erofs}" > "$WORK/linker_check.log" 2>&1 || true
    while IFS= read -r d; do printf '    %s\n' "$d"; done < "$WORK/linker_check.log"
    if grep -q 'MISSING' "$WORK/linker_check.log"; then
        warn "linker: a library required by vendor/odm is missing from the ROM (see the MISSING list) -> the related HAL may fail to start"
    fi
}

# ------------------------------------------------------------------ props device
merge_device_props() {
    local bp="$B_FS/product/etc/build.prop" pp="$P_FS/product/etc/build.prop" n
    if [[ ! -f $bp || ! -f $pp ]]; then warn "props: base/port product build.prop missing, skipped"; return 0; fi
    python3 "$SCRIPT_DIR/prop_merge.py" "$bp" "$pp" > "$WORK/prop_merge.log"
    n=$(wc -l < "$WORK/prop_merge.log")
    ok "props: $n device-specific props copied from the base product into the port product"
    if [[ $n -gt 0 ]]; then sed 's/^/    /' "$WORK/prop_merge.log" | head -n 80; fi
    if [[ $n -gt 80 ]]; then log "    ... ($((n - 80)) more in the work log)"; fi
}

# ------------------------------------------------------------------ overlay
# donor overlays whose name/package contains the donor codename -> dropped
# base overlays containing the marble codename and not yet in the port -> copied
fix_overlays() { # donor base
    local donor=${1,,} base=${2,,} f rel pkg name removed=0 added=0 donor_only=""
    local pod="$P_FS/product/overlay" bod="$B_FS/product/overlay"
    [[ -d $pod ]] || return 0
    [[ -n $donor ]] || { warn "overlay: donor codename unknown, skipped"; return 0; }
    while IFS= read -r -d '' f; do
        rel=${f#"$pod"/}; name=$(basename "$f" .apk)
        pkg=$(python3 "$SCRIPT_DIR/apk_index.py" --apk "$f")
        if [[ ${name,,} == *"$donor"* || ${pkg,,} == *"$donor"* ]]; then
            if is_kept "product/overlay/$rel" "$name" "$pkg"; then continue; fi
            rm -f "$f"; rmdir "$(dirname "$f")" 2>/dev/null || true
            removed=$((removed + 1)); ok "donor overlay dropped: $rel ($pkg)"
        elif [[ ! -e $bod/$rel ]]; then
            donor_only+=" $rel"
        fi
    done < <(find "$pod" -maxdepth 3 -type f -name '*.apk' -print0)
    if [[ -d $bod ]]; then
        while IFS= read -r -d '' f; do
            rel=${f#"$bod"/}; name=$(basename "$f" .apk)
            [[ -e $pod/$rel ]] && continue
            pkg=$(python3 "$SCRIPT_DIR/apk_index.py" --apk "$f")
            if [[ ${name,,} == *"$base"* || ${pkg,,} == *"$base"* ]]; then
                mkdir -p "$(dirname "$pod/$rel")"; cp -a "$f" "$pod/$rel"
                added=$((added + 1)); ok "marble overlay copied: $rel ($pkg)"
            fi
        done < <(find "$bod" -maxdepth 3 -type f -name '*.apk' -print0)
    fi
    ok "overlay: $removed dropped, $added copied from the base"
    if [[ -n $donor_only ]]; then
        log "overlays that only exist in the donor (check manually, add to debloat if $donor-specific):"
        tr ' ' '\n' <<< "$donor_only" | grep -v '^$' | sed 's|^|    product/overlay/|'
    fi
}

# Static Google framework overlays point a framework config at a GMS package
# that the donor does not ship when it only carries the sminus variants. With
# the overlay in place and the package missing, system_server dies before
# zygote ("Required services extension package is missing" in
# startBootstrapServices, or "getInstalledModules before metadata loaded" in
# systemReady) -> bootloop to recovery (issue #2). Drop the overlay instead of
# leaving a config that references a package that is not in the ROM. When the
# Google package is present (GMS donor / gms_from_base), the overlay is kept.
drop_broken_google_overlays() {
    local f name pkg key need removed=0 found=0
    local pkgs apexes installed
    pkgs=$(python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" 2>/dev/null | cut -f1 | sort -u)
    # The Google ExtServices package can also live inside an APEX
    # (com.google.android.extservices.apex or a suffixed variant such as
    # com.google.android.extservices_tplus_compressed.apex); apk_index only reads
    # APKs, so add the package when its APEX is present instead of dropping a
    # working overlay.
    apexes=$(find "$P_FS" -type f \( -name '*.apex' -o -name '*.capex' \) -printf '%f\n' 2>/dev/null | sort -u)
    installed=$pkgs
    if grep -qE '^com\.google\.android\.extservices([@_][^/]*)?\.(apex|capex)$' <<< "$apexes"; then
        installed+=$'\ncom.google.android.ext.services'
    fi
    if grep -qE '^com\.google\.android\.modulemetadata([@_][^/]*)?\.(apex|capex)$' <<< "$apexes"; then
        installed+=$'\ncom.google.android.modulemetadata'
    fi
    while IFS= read -r -d '' f; do
        name=$(basename "$f" .apk)
        pkg=$(python3 "$SCRIPT_DIR/apk_index.py" --apk "$f" 2>/dev/null || true)
        key="${name,,} ${pkg,,}"
        need=""
        if [[ $key == *google* && $key == *extservices* && $key == *overlay* ]]; then
            need=com.google.android.ext.services
        elif [[ $key == *google* && $key == *modulemetadata* && $key == *overlay* ]]; then
            need=com.google.android.modulemetadata
        fi
        [[ -n $need ]] || continue
        found=$((found + 1))
        if grep -qxF "$need" <<< "$installed"; then
            log "overlay: $name kept ($need is in the ROM)"
            continue
        fi
        rm -f "$f"; rmdir "$(dirname "$f")" 2>/dev/null || true
        removed=$((removed + 1))
        ok "overlay: $name dropped ($need is not in the ROM; its static overlay would crash system_server)"
        # OverlayConfigParser aborts zygote when overlay/config/*.xml still lists
        # an APK that is no longer in the overlay directory, so remove the entry
        # together with the APK.
        if [[ -n $pkg ]]; then
            python3 "$SCRIPT_DIR/overlay_config_clean.py" "$P_FS" "$pkg" || \
                warn "overlay: $name dropped but overlay/config cleanup failed -> the dangling entry can stop zygote (OverlayConfigParser)"
        else
            warn "overlay: $name dropped but its package name is unreadable -> remove its <overlay> entry from overlay/config manually"
        fi
    done < <(find "$P_FS" -type f -path '*/overlay/*.apk' -print0 2>/dev/null)
    if [[ $found -eq 0 ]]; then
        log "overlay: no Google ext.services/modulemetadata static overlay found"
    elif [[ $removed -eq 0 ]]; then
        log "overlay: every Google static overlay target is installed, nothing dropped"
    fi
}

# The donor product prop persist.sys.stability.PrereadEnable=true starts iorapd on
# Android 17. iorapd needs /dev/iorap_dev, which the marble 5.10 kernel does not
# provide: init restarts it every few seconds (crash loop, log spam, wasted CPU).
# It does not block boot, but disabling it avoids the crash loop on every boot.
# IORAPD: auto = force false for API >= 37 donors | off = force false always | keep = donor value
iorapd_fix() {
    local mode=${IORAPD:-auto} key=persist.sys.stability.PrereadEnable f cur sdk
    case $mode in
        auto)
            sdk=$(get_prop "$P_FS/system/system/build.prop" ro.build.version.sdk)
            if [[ ${sdk:-0} -lt 37 ]]; then
                log "props: $key kept from donor (Android ${sdk:-?} is not A17)"
                return 0
            fi
            ;;
        off) ;;
        keep)
            log "props: $key kept from donor (IORAPD=keep)"
            return 0 ;;
        *) die "IORAPD=$mode is invalid (use auto, off or keep)" ;;
    esac
    local found=0
    for f in "$P_FS/product/etc/build.prop" "$P_FS/system/system/build.prop" \
             "$P_FS/system_ext/etc/build.prop" "$P_FS/mi_ext/etc/build.prop"; do
        [[ -f $f ]] || continue
        grep -qE "^${key}=" "$f" || continue
        found=1
        cur=$(get_prop "$f" "$key")
        if [[ $cur == false ]]; then
            log "props: $key already false in ${f#"$P_FS"/}"
        else
            set_prop "$f" "$key" false
            ok "props: $key ${cur:-unset} -> false in ${f#"$P_FS"/} (iorapd needs /dev/iorap_dev, missing on the marble 5.10 kernel)"
        fi
    done
    if [[ $found -eq 0 ]]; then
        f="$P_FS/product/etc/build.prop"
        if [[ -f $f ]]; then
            set_prop "$f" "$key" false
            ok "props: $key added as false in product/etc/build.prop (iorapd needs /dev/iorap_dev, missing on the marble 5.10 kernel)"
        else
            warn "props: $key: product/etc/build.prop missing, iorapd not disabled"
        fi
    fi
}

# Android 17's strict multiArch ABI check rejects a donor shared-library APK that
# declares multiArch=true but only ships 64-bit native libs on the 64-32 marble
# target. The APK is not scanned, so every package that requires its <library>
# loses all shared libraries (issue #2: com.android.phone requires
# continuity_sdk_app and then cannot load ExtTelephonyManager). Register the
# library directly in system_ext/etc/permissions, which SystemConfig accepts even
# when the providing package itself was not scanned.
# SHARED_LIB_FIX: auto = only API 37+ donors | true = always | false = off
shared_lib_fix() {
    local mode=${SHARED_LIB_FIX:-auto} sdk abilist out dir part xml name path count=0
    case ${mode,,} in
        auto)
            sdk=$(get_prop "$P_FS/system/system/build.prop" ro.build.version.sdk)
            if [[ ${sdk:-0} -lt 37 ]]; then
                log "shared libs: $mode kept (Android ${sdk:-?} is not A17)"
                return 0
            fi
            ;;
        true|1|yes) ;;
        false|0|no)
            log "shared libs: multiArch fallback disabled (SHARED_LIB_FIX=$mode)"
            return 0 ;;
        *) die "SHARED_LIB_FIX=$mode is invalid (use auto, true or false)" ;;
    esac
    abilist=$(base_abilist)
    if [[ -z $abilist ]]; then
        warn "shared libs: base cpu abilist unknown, multiArch fallback skipped"
        return 0
    fi
    out=$(python3 "$SCRIPT_DIR/apk_shared_libs.py" "$P_FS" --abilist "$abilist") || \
        die "shared libs: scanning the port APKs failed"
    if [[ -z $out ]]; then
        log "shared libs: no 64-bit-only multiArch shared-library APK found (abilist $abilist)"
        return 0
    fi
    if [[ -d $P_FS/system_ext ]]; then
        part=system_ext
        dir="$P_FS/system_ext/etc/permissions"
    else
        part=system
        dir="$P_FS/system/system/etc/permissions"
    fi
    if [[ ! -d $dir ]]; then
        warn "shared libs: no system_ext/system permissions directory, mapping skipped"
        return 0
    fi
    xml="$dir/hyperos-port-shared-libs.xml"
    {
        printf '<?xml version="1.0" encoding="utf-8"?>\n<permissions>\n'
        while IFS=$'\t' read -r name path; do
            [[ -n $name && -n $path ]] || continue
            printf '    <library name="%s" file="%s" />\n' "$name" "$path"
            ok "shared libs: legacy library $name -> $path (the multiArch APK lacks a supported 32-bit ABI)"
            count=$((count + 1))
        done <<< "$out"
        printf '</permissions>\n'
    } > "$xml"
    if [[ $count -eq 0 ]]; then
        rm -f "$xml"
        return 0
    fi
    ok "shared libs: wrote ${xml#"$P_FS"/} ($count mapping(s))"
    # keep the fs_config/file_contexts label of a sibling permissions XML (prep_config
    # would otherwise guess a label for a file added after extraction). configfix.py
    # writes file_contexts keys SELinux-escaped ("foo\.xml"), so the lookup has to
    # unescape them and the new key is written escaped as well.
    local fsc="$P_FS/config/${part}_fs_config" fcc="$P_FS/config/${part}_file_contexts"
    local ref="" rel refrel rest label fckey
    if [[ -f $fsc && -f $fcc ]]; then
        ref=$(find "$dir" -maxdepth 1 -type f -name '*.xml' ! -name "${xml##*/}" 2>/dev/null | sort | head -n1 || true)
        if [[ -n $ref ]]; then
            rel=${xml#"$P_FS"/}; refrel=${ref#"$P_FS"/}
            rest=$(awk -v k="$refrel" '$1 == k { $1 = ""; sub(/^ /, ""); print; exit }' "$fsc")
            if [[ -n $rest ]] && ! awk -v k="$rel" '$1 == k { f=1 } END { exit !f }' "$fsc"; then
                printf '%s %s\n' "$rel" "$rest" >> "$fsc"
            fi
            label=$(awk -v k="/$refrel" '{ key = $1; gsub(/\\/, "", key); if (key == k) { $1 = ""; sub(/^ /, ""); print; exit } }' "$fcc")
            fckey=$(printf '/%s' "$rel" | sed 's|[^-_/a-zA-Z0-9]|\\&|g')
            if [[ -z $rest || -z $label ]]; then
                warn "shared libs: ${refrel} has no fs_config/file_contexts entry, the new XML may get a guessed owner/label"
            fi
            if [[ -n $label ]] && ! awk -v k="/$rel" '{ key = $1; gsub(/\\/, "", key); if (key == k) { f = 1 } } END { exit !f }' "$fcc"; then
                printf '%s %s\n' "$fckey" "$label" >> "$fcc"
            fi
        fi
    fi
}

# ------------------------------------------------------------------ launcher home
# The donor system_ext init.miui.ext.rc sets ro.miui.product.home from the BASE brand:
# the marble base is POCO, so the donor rc takes its POCO branch and sets
# com.mi.android.globallauncher, while the assembled image only ships the donor
# launcher (com.miui.home). SystemUI/WMShell then treat home as a third-party
# launcher ("switch task by recents on 3p home", LauncherProxyService proxy=null)
# and Recents/overview does not open (issue #2). "on init" runs after the build.prop
# files, and ro.* props are write-once, so the value an early build.prop already set
# wins (the rc setprop then fails with "Failed to set property"). Write the value
# into product/etc/build.prop like the reference port does, keep every other
# build.prop that carries the key in sync, and rewrite the rc setprop lines too so
# an image where no build.prop sets the key still ends up with the right launcher.
launcher_package() { # -> package name of the installed MIUI/HyperOS launcher
    local pkgs has_home=0 has_glob=0 cur f
    pkgs=$(python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" 2>/dev/null | cut -f1 || true)
    grep -qx 'com.miui.home' <<< "$pkgs" && has_home=1
    grep -qx 'com.mi.android.globallauncher' <<< "$pkgs" && has_glob=1
    if [[ $has_home -eq 1 && $has_glob -eq 1 ]]; then
        # both launchers installed: keep the donor's own choice when it points at one of them
        for f in "$P_FS/mi_ext/etc/build.prop" "$P_FS/product/etc/build.prop" \
                 "$P_FS/system_ext/etc/build.prop" "$P_FS/system/system/build.prop"; do
            cur=$(get_prop "$f" ro.miui.product.home)
            case $cur in
                com.miui.home|com.mi.android.globallauncher) echo "$cur"; return 0 ;;
            esac
        done
        echo com.miui.home
    elif [[ $has_home -eq 1 ]]; then
        echo com.miui.home
    elif [[ $has_glob -eq 1 ]]; then
        echo com.mi.android.globallauncher
    fi
}

launcher_home_fix() {
    local key=ro.miui.product.home ek pkg f rel n=0
    pkg=$(launcher_package)
    if [[ -z $pkg ]]; then
        warn "launcher: no known MIUI/HyperOS launcher (com.miui.home, com.mi.android.globallauncher) in the image, $key left as is"
        return 0
    fi
    ek=${key//./\\.}
    # the init rc value wins over every build.prop ("on init" runs after the props are loaded)
    while IFS= read -r -d '' f; do
        grep -qE "^[[:space:]]*setprop[[:space:]]+${ek}[[:space:]]" "$f" || continue
        sed -i -E "s|^([[:space:]]*setprop[[:space:]]+${ek}[[:space:]]+)[^[:space:]]+|\1$pkg|" "$f"
        rel=${f#"$P_FS"/}; rel=${rel#"$B_FS"/}
        ok "launcher: $key -> $pkg in $rel"
        n=$((n + 1))
    done < <(find "$P_FS/system" "$P_FS/system_ext" "$P_FS/product" "$P_FS/mi_ext" \
                  "$B_FS/vendor" "$B_FS/odm" -type f -name '*.rc' -print0 2>/dev/null)
    # any prop file that already carries the key, so no stale value stays behind
    while IFS= read -r -d '' f; do
        grep -qE "^[[:space:]]*${ek}=" "$f" || continue
        sed -i -E "s|^[[:space:]]*${ek}=.*|$key=$pkg|" "$f"
        rel=${f#"$P_FS"/}; rel=${rel#"$B_FS"/}
        ok "launcher: $key=$pkg in $rel"
        n=$((n + 1))
    done < <(find "$P_FS/system" "$P_FS/system_ext" "$P_FS/product" "$P_FS/mi_ext" \
                  "$B_FS/vendor" "$B_FS/odm" -type f -name '*build.prop' -print0 2>/dev/null)
    # product/etc/build.prop is where the reference marble port keeps the override;
    # write it there first, then fall back to the other port props.
    for f in "$P_FS/product/etc/build.prop" "$P_FS/mi_ext/etc/build.prop" \
             "$P_FS/system_ext/etc/build.prop" "$P_FS/system/system/build.prop"; do
        [[ -f $f ]] || continue
        if [[ $(get_prop "$f" "$key") != "$pkg" ]]; then
            set_prop "$f" "$key" "$pkg"
            ok "launcher: $key=$pkg in ${f#"$P_FS"/}"
            n=$((n + 1))
        fi
        break
    done
    [[ $n -gt 0 ]] || log "launcher: $key is already $pkg"
}

# ------------------------------------------------------------------ kernel 6.6 (BaSO4X/marble_rom_build)
# The prebuilt Linux 6.6 kernel needs its matching boot.img, vendor_boot.img,
# dtbo.img, vendor and vendor_dlkm trees; the stock 5.10 modules cannot load.
# kernel66_fix.py deletes the stock modules, overlays the 6.6 trees and merges
# the SELinux/fs config entries (all vendor_dlkm modules must be vendor_file).
kernel66_resolve() {
    case ${KERNEL66,,} in
        auto)
            # boot_img=true selects the Melt-Rebase 5.10 kernel with the base
            # 5.10 modules; only use the bundled 6.6 kernel when it is not set.
            if [[ -z ${BOOT_IMG:-} && -f $KERNEL66_DIR/boot.zip ]]; then KERNEL66_ON=true; else KERNEL66_ON=false; fi ;;
        true|1|yes|on)
            if [[ -n ${BOOT_IMG:-} ]]; then
                die "kernel66: KERNEL66=$KERNEL66 cannot be combined with BOOT_IMG/boot_img=true (that selects a 5.10 kernel, incompatible with the bundled 6.6 modules). Set boot_img=false or KERNEL66=false"
            fi
            [[ -f $KERNEL66_DIR/boot.zip ]] || die "kernel66: KERNEL66=$KERNEL66 but $KERNEL66_DIR/boot.zip is missing"
            KERNEL66_ON=true ;;
        false|0|no|off) KERNEL66_ON=false ;;
        *) die "KERNEL66=${KERNEL66} is invalid (auto, true or false)" ;;
    esac
}

kernel66_replace_images() {
    is_true "${KERNEL66_ON:-false}" || return 0
    local dir=$KERNEL66_DIR img="$WORK/kernel66_boot.img" p src dst bsz nsz
    [[ -f $dir/boot.zip ]] || die "kernel66: $dir/boot.zip missing"
    if ! unzip -p "$dir/boot.zip" boot.img > "$img" || [[ ! -s $img ]]; then
        die "kernel66: cannot extract boot.img from $dir/boot.zip"
    fi
    [[ $(head -c 8 "$img") == "ANDROID!" ]] || die "kernel66: boot.img from boot.zip is not an Android boot image"
    for p in boot vendor_boot dtbo; do
        if [[ $p == boot ]]; then src=$img; else src="$dir/$p.img"; fi
        [[ -f $src ]] || die "kernel66: $src missing"
        case $p in
            vendor_boot) [[ $(head -c 8 "$src") == "VNDRBOOT" ]] || die "kernel66: $src is not an Android vendor_boot image" ;;
            dtbo) [[ $(head -c 4 "$src" | od -An -tx1 | tr -d ' \n') == d7b7ab1e ]] || die "kernel66: $src is not a DTBO image" ;;
        esac
        dst="$B_IMG/$p.img"
        if [[ -f $dst && $p != dtbo ]]; then
            bsz=$(stat -c%s "$dst"); nsz=$(stat -c%s "$src")
            [[ $nsz -le $bsz ]] || die "kernel66: $p.img ($nsz bytes) is larger than the base partition image ($bsz bytes)"
        fi
    done
    cp -f "$img" "$B_IMG/boot.img"
    cp -f "$dir/vendor_boot.img" "$B_IMG/vendor_boot.img"
    cp -f "$dir/dtbo.img" "$B_IMG/dtbo.img"
    rm -f "$img"
    ok "kernel66: boot.img (Linux 6.6), vendor_boot.img and dtbo.img replaced"
}

kernel66_apply() {
    is_true "${KERNEL66_ON:-false}" || return 0
    local logf="$WORK/kernel66.log" line
    [[ -d $B_FS/vendor_dlkm ]] || die "kernel66: $B_FS/vendor_dlkm was not extracted (the base must ship vendor_dlkm)"
    if ! python3 "$SCRIPT_DIR/kernel66_fix.py" "$B_FS" "$KERNEL66_DIR" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "kernel66: cannot apply the Linux 6.6 vendor/vendor_dlkm overlay (do not flash this build)"
    fi
    while IFS= read -r line; do log "$line"; done < "$logf"
    ok "kernel66: Linux 6.6 vendor/vendor_dlkm overlay applied"
}

# Android 17 (API 37) framework uses epoll_pwait2, which the Linux kernel only
# provides from 5.11 on. The marble stock kernel is 5.10.236: RenderThread's
# poll() fails with EINVAL/"Function not implemented" and the boot hangs at the
# launcher. Some 5.10 vendors (e.g. Glow-Kernel 5.10.265) backport the syscall;
# the version alone cannot tell, so only point at the requirement.
kernel_note() {
    local sdk
    sdk=$(get_prop "$P_FS/system/system/build.prop" ro.build.version.sdk)
    [[ ${sdk:-0} -ge 37 ]] || return 0
    if is_true "${KERNEL66_ON:-false}"; then
        log "kernel: Android $sdk donor, the bundled Linux 6.6 kernel provides epoll_pwait2"
        return 0
    fi
    if [[ -n $BOOT_IMG ]]; then
        log "kernel: Android $sdk donor, BOOT_IMG is set -> it must provide epoll_pwait2 (a 5.10 kernel with the backport, e.g. Glow-Kernel 5.10.265, is enough)"
    else
        warn "kernel: Android $sdk donor -> the framework calls epoll_pwait2 (Linux 5.11+), the base boot.img kernel (5.10.236) does not. RenderThread logs 'Poll failed ... Function not implemented' and the boot hangs. Set BOOT_IMG to a kernel that provides it (Glow-Kernel 5.10.265 is confirmed working), see README, If it bootloops"
    fi
}

# ------------------------------------------------------------------ HAL note
# An Android 16/17 framework probes AIDL HAL instances, while the marble base vendor
# (A15) still exposes some of them as HIDL or under a Xiaomi instance name. The
# vibrator bridge in devices/marble/vendor now provides IVibrator/default; whatever
# is still missing (the HIDL IR HAL) is reported instead of pretending it works
# (issues #3 and #4). Called after apply_device_files so the bridge manifest counts.
vendor_hal_note() {
    local sdk hal_out
    sdk=$(get_prop "$P_FS/system/system/build.prop" ro.build.version.sdk)
    [[ ${sdk:-0} -ge 36 ]] || return 0
    hal_out=$(python3 "$SCRIPT_DIR/vintf_hal_probe.py" \
                  "$B_FS/vendor/etc/vintf" "$B_FS/odm/etc/vintf" 2>/dev/null || true)
    if [[ -z $hal_out ]]; then
        log "HAL: the base has no vendor/odm VINTF manifest, HAL check skipped"
        return 0
    fi
    if grep -qxF 'android.hardware.vibrator.IVibrator/default' <<< "$hal_out"; then
        log "HAL: the vendor declares IVibrator/default"
    elif grep -qxF 'android.hardware.vibrator.IVibrator/vibratorfeature' <<< "$hal_out"; then
        warn "HAL: the vendor only declares android.hardware.vibrator.IVibrator/vibratorfeature, the Android $sdk framework waits for IVibrator/default -> vibration stays dead (issue #4). Needs the vendor AIDL bridge (devices/<device>/vendor) or a framework patch"
    fi
    if grep -qxF 'android.hardware.ir.IConsumerIr/default' <<< "$hal_out"; then
        log "HAL: the vendor declares IConsumerIr/default"
    elif grep -qxF 'android.hardware.ir@1.0::IConsumerIr/default' <<< "$hal_out"; then
        warn "HAL: the base vendor only provides the HIDL android.hardware.ir@1.0 HAL, the Android $sdk framework waits for the AIDL android.hardware.ir.IConsumerIr/default -> ConsumerIrManager.hasIrEmitter() stays false (issue #1)"
    fi
}

# A 0-byte APK is an intentional placeholder in some ROMs (xiaomi.eu stubs), but
# PackageManager logs "Failed to parse" for it on every boot (issue #8).
apk_stub_note() {
    local f rel n=0 shown=0
    while IFS= read -r -d '' f; do
        n=$((n + 1))
        if [[ $shown -lt 10 ]]; then
            shown=$((shown + 1))
            rel=${f#"$P_FS"/}
            log "stub: $rel is 0 bytes (placeholder, PackageManager logs 'Failed to parse' for it)"
        fi
    done < <(find "$P_FS" -type f -name '*.apk' -size 0 -print0 2>/dev/null)
    if [[ $n -eq 0 ]]; then
        log "stub: no 0-byte APK in the port"
    elif [[ $n -gt $shown ]]; then
        log "stub: ... $((n - shown)) more 0-byte APK(s)"
    fi
}

# ------------------------------------------------------------------ patch: port
# donor codename: skip generic names (new HyperOS uses "miproduct" in product)
detect_donor() {
    local c v hint
    hint=${PORT_ROM%%\?*}; hint=${hint##*/}; hint=${hint%%-ota*}; hint=${hint%%_*}
    for c in "$(get_prop "$P_FS/mi_ext/etc/build.prop" ro.product.mod_device)" \
             "$(get_prop "$P_FS/product/etc/build.prop" ro.product.product.device)" \
             "$(get_prop "$P_FS/product/etc/build.prop" ro.product.product.name)" \
             "$(get_prop "$P_FS/system_ext/etc/build.prop" ro.product.system_ext.device)" \
             "$hint"; do
        v=${c%%_*}
        case $v in ""|miproduct|mainline|generic|missi*|qssi*|mi_ext|xiaomi*) continue ;; esac
        echo "$v"; return 0
    done
    echo ""
}
base_hw_prop() { # key -> effective value in the base vendor+odm (follows the odm SKU import)
    python3 "$SCRIPT_DIR/prop_effective.py" --sku "$TARGET_DEVICE" --map "/odm=$B_FS/odm" --map "/vendor=$B_FS/vendor" \
        --get "$1" vendor="$B_FS/vendor/build.prop" odm="$B_FS/odm/etc/build.prop" 2>/dev/null || true
}

# The base can name the ABI list differently: the xiaomi.eu OS3.0.3 base only has
# ro.vendor.product.cpu.abilist (no unprefixed ro.product.cpu.abilist). Try the
# known spellings and fall back to the separate 64/32 lists.
base_abilist() {
    local k v a64="" a32=""
    for k in ro.product.cpu.abilist ro.vendor.product.cpu.abilist ro.odm.product.cpu.abilist; do
        v=$(base_hw_prop "$k")
        if [[ -n $v ]]; then echo "$v"; return 0; fi
    done
    for k in ro.product.cpu.abilist64 ro.vendor.product.cpu.abilist64 ro.odm.product.cpu.abilist64; do
        v=$(base_hw_prop "$k")
        if [[ -n $v ]]; then a64=$v; break; fi
    done
    for k in ro.product.cpu.abilist32 ro.vendor.product.cpu.abilist32 ro.odm.product.cpu.abilist32; do
        v=$(base_hw_prop "$k")
        if [[ -n $v ]]; then a32=$v; break; fi
    done
    if [[ -n $a64 && -n $a32 ]]; then echo "$a64,$a32"
    elif [[ -n $a64 ]]; then echo "$a64"
    elif [[ -n $a32 ]]; then echo "$a32"
    fi
}

patch_props() {
    local donor=$1 base=$2 f model brand market dens dens2
    # effective vendor + odm value (including the odm SKU file, e.g. model 23049PCD8G / POCO F5)
    model=$(base_hw_prop ro.product.vendor.model)
    brand=$(base_hw_prop ro.product.vendor.brand)
    market=$(base_hw_prop ro.product.vendor.marketname)
    for f in "$P_FS"/system/system/build.prop "$P_FS"/system_ext/etc/build.prop \
             "$P_FS"/product/etc/build.prop "$P_FS"/mi_ext/etc/build.prop; do
        [[ -f $f ]] || continue
        log "props: ${f#"$P_FS"/}"
        if [[ -n $donor && $donor != "$base" ]]; then
            # name boundary: not a letter/digit (underscore counts too, e.g. flourite_xiaomieu_global)
            sed -i -E "/^(ro\.product\.[a-z_]*\.(device|name)|ro\.build\.product|ro\.product\.mod_device|ro\.product\.board)=/ s/(^[^=]*=|[^A-Za-z0-9])${donor}([^A-Za-z0-9]|\$)/\1${base}\2/g" "$f"
        fi
        if [[ -n $model ]]; then
            sed -i -E "s/^(ro\.product\.(system|system_ext|product|odm)\.model)=.*/\1=${model//\//\\/}/" "$f"
        fi
        if [[ -n $brand ]]; then
            sed -i -E "s/^(ro\.product\.(system|system_ext|product|odm)\.brand)=.*/\1=${brand//\//\\/}/" "$f"
        fi
        if [[ -n $market ]]; then
            sed -i -E "s/^(ro\.product\.(system|system_ext|product|odm)\.marketname)=.*/\1=${market//\//\\/}/" "$f"
        fi
    done

    local pp="$P_FS/product/etc/build.prop"
    dens=$(get_prop "$B_FS/product/etc/build.prop" persist.miui.density_v2)
    dens2=$(get_prop "$B_FS/vendor/build.prop" ro.sf.lcd_density)
    if [[ -n $dens ]]; then set_prop "$pp" persist.miui.density_v2 "$dens"; fi
    if [[ -n $dens2 ]]; then set_prop "$pp" ro.sf.lcd_density "$dens2"; fi
    # marble has fixed internal storage: never turn it into adoptable storage
    set_prop "$pp" persist.sys.adoptable force_off

    if is_true "$DEBUG_ADB"; then
        local sp="$P_FS/system/system/build.prop"
        log "debug: adb enabled from boot (DEBUG_ADB=true, default off; set debug_adb true for debugging)"
        set_prop "$sp" ro.adb.secure 0
        set_prop "$sp" persist.sys.usb.config mtp,adb
        set_prop "$sp" persist.service.adb.enable 1
        set_prop "$sp" persist.service.debuggable 1
    fi
}

# hardware props (set by the marble vendor/odm) must not be overridden by the donor build.prop:
# init loads system -> system_ext -> vendor -> odm -> product -> mi_ext, the later one wins.
PROPS_HW_FIXED="ro.product.board ro.board.platform ro.vndk.version"
# Donor-selected CPU/GPU compute levels always win; never drop them from donor partitions.
PROPS_DONOR_PRESERVED="persist.sys.computility.cpulevel persist.sys.computility.gpulevel"
is_donor_preserved_prop() {
    local p
    for p in $PROPS_DONOR_PRESERVED; do
        [[ $p == "$1" ]] && return 0
    done
    return 1
}
props_effective() {
    local vkeys k f n=0 files=() lbl
    vkeys=$(cat "$B_FS/vendor/build.prop" "$B_FS"/odm/etc/*build.prop 2>/dev/null \
        | sed -n 's/^[[:space:]]*\([A-Za-z0-9_.-]*\)=.*/\1/p' \
        | grep -E '^(ro\.product\.vendor\.|ro\.vendor\.)' | sort -u || true)
    vkeys+=" $PROPS_HW_FIXED"
    # product identity same as the base ROM (new HyperOS: ro.product.product.device may be 'miproduct'
    # or a codename; ro.product.device is derived from it)
    local bp="$B_FS/product/etc/build.prop" pp="$P_FS/product/etc/build.prop" v
    if [[ -f $bp && -f $pp ]]; then
        for k in ro.product.product.device ro.product.product.name ro.product.product.model ro.product.product.brand \
                 ro.product.product.manufacturer ro.product.product.marketname ro.product.property_source_order; do
            v=$(get_prop "$bp" "$k")
            if [[ -n $v && $(get_prop "$pp" "$k") != "$v" ]]; then
                log "props: $k = $v (same as the base product)"
                set_prop "$pp" "$k" "$v"
            fi
        done
    fi
    # props set by vendor/odm but overridden by the DONOR product/mi_ext (the base product does not override them):
    # drop them, so the value matches marble stock (e.g. aaudio.mmap_policy, ringtone)
    local allv bk
    allv=$(cat "$B_FS/vendor/build.prop" "$B_FS"/odm/etc/*build.prop 2>/dev/null \
        | sed -n 's/^[[:space:]]*\([A-Za-z0-9_.-]*\)=.*/\1/p' | sort -u || true)
    bk=$(sed -n 's/^[[:space:]]*\([A-Za-z0-9_.-]*\)=.*/\1/p' "$bp" 2>/dev/null | sort -u || true)
    for f in "$pp" "$P_FS/mi_ext/etc/build.prop"; do
        [[ -f $f ]] || continue
        for k in $(comm -23 <(printf '%s\n' "$allv") <(printf '%s\n' "$bk")); do
            [[ $k == ro.product.first_api_level ]] && continue
            if is_donor_preserved_prop "$k"; then continue; fi
            if grep -q "^${k//./\\.}=" "$f"; then
                sed -i "/^${k//./\\.}=/d" "$f"
                log "props: $k dropped from ${f#"$P_FS"/} (marble stock uses the vendor/odm value)"
                n=$((n + 1))
            fi
        done
    done
    for f in "$P_FS/system/system/build.prop" "$P_FS/system_ext/etc/build.prop" "$P_FS/product/etc/build.prop" "$P_FS/mi_ext/etc/build.prop"; do
        [[ -f $f ]] || continue
        for k in $vkeys; do
            if is_donor_preserved_prop "$k"; then continue; fi
            if grep -q "^${k//./\\.}=" "$f"; then
                sed -i "/^${k//./\\.}=/d" "$f"
                log "props: $k dropped from ${f#"$P_FS"/} (the marble vendor/odm value is used)"
                n=$((n + 1))
            fi
        done
    done
    # ro.product.first_api_level = Android when the phone shipped. The donor value (e.g. 35) makes the
    # framework treat marble as a new device and demand missing vendor features -> use the marble value.
    local bfal pfal pp="$P_FS/product/etc/build.prop"
    bfal=$(get_prop "$B_FS/product/etc/build.prop" ro.product.first_api_level)
    [[ -n $bfal ]] || bfal=$(get_prop "$B_FS/vendor/build.prop" ro.product.first_api_level)
    if [[ -n $bfal && -f $pp ]]; then
        pfal=$(cat "$P_FS/system/system/build.prop" "$P_FS/system_ext/etc/build.prop" "$pp" 2>/dev/null \
            | sed -n 's/^ro\.product\.first_api_level=//p' | tail -n1)
        for f in "$P_FS/system/system/build.prop" "$P_FS/system_ext/etc/build.prop" "$P_FS/mi_ext/etc/build.prop"; do
            if [[ -f $f ]]; then sed -i '/^ro\.product\.first_api_level=/d' "$f"; fi
        done
        set_prop "$pp" ro.product.first_api_level "$bfal"
        if [[ -n $pfal && $pfal != "$bfal" ]]; then
            ok "props: ro.product.first_api_level $pfal (donor) -> $bfal (marble)"
        fi
    fi
    files=(system="$P_FS/system/system/build.prop" system_ext="$P_FS/system_ext/etc/build.prop"
           vendor="$B_FS/vendor/build.prop" odm="$B_FS/odm/etc/build.prop"
           product="$P_FS/product/etc/build.prop" mi_ext="$P_FS/mi_ext/etc/build.prop")
    python3 "$SCRIPT_DIR/prop_effective.py" --sku "$TARGET_DEVICE" --map "/odm=$B_FS/odm" --map "/vendor=$B_FS/vendor" \
        "${files[@]}" > "$WORK/prop_effective.log" 2>&1 || true
    log "props that apply at boot (init load order):"
    while IFS= read -r lbl; do
        case $lbl in RESULT*) ;; *) printf '    %s\n' "${lbl#KEY  }" ;; esac
    done < "$WORK/prop_effective.log"
    if grep -q '^OVERRIDE !!' "$WORK/prop_effective.log"; then
        warn "props: some vendor/odm hardware props are still overridden by donor partitions (OVERRIDE !! lines)"
    else
        if [[ $n -gt 0 ]]; then ok "props: all hardware props (vendor/odm) use the marble value, $n donor lines dropped"
        else ok "props: all hardware props (vendor/odm) use the marble value"; fi
    fi
}

first_existing() { # root rel... -> the first rel that exists
    local root=$1 r; shift
    for r in "$@"; do
        if [[ -e $root/$r ]]; then echo "$r"; return 0; fi
    done
    return 1
}

# res_from_base <label> <rel in the port product> <candidate base locations...>
#   base has it in product  -> replace the donor copy with the base copy
#   base has it in vendor/odm -> remove the donor copy in product (so the marble vendor/odm is read)
#   base does not have it   -> donor copy kept + warning
res_from_base() {
    local label=$1 dst=$2 src; shift 2
    if ! src=$(first_existing "$B_FS" "$@"); then
        warn "$label: not in the base ($*), donor copy kept. Can be supplied via devices/$TARGET_DEVICE/$dst"
        return 0
    fi
    if [[ $src == product/* ]]; then
        rm -rf "${P_FS:?}/$dst"
        mkdir -p "$(dirname "$P_FS/$dst")"
        cp -a "$B_FS/$src" "$P_FS/$dst"
        ok "$label: from base $src"
    else
        if [[ -e $P_FS/$dst ]]; then rm -rf "${P_FS:?}/$dst"; fi
        ok "$label: marble uses $src (base), donor copy in $dst removed"
    fi
}

# priv-apps taken from the base also need the base version's privapp-permissions allowlist.
# Without it, privileged permissions not recorded in the donor allowlist make system_server
# crash on boot (ro.control_privapp_permissions=enforce) -> bootloop.
base_privapp_perms() { # <rel app dir in the base, e.g. product/priv-app/MiuiCamera>
    local rel=$1 part apk pkg out n
    [[ $rel == */priv-app/* ]] || return 0
    part=${rel%%/*}
    apk=$(find "$B_FS/$rel" -maxdepth 1 -name '*.apk' | head -n1)
    [[ -n $apk ]] || return 0
    pkg=$(python3 "$SCRIPT_DIR/apk_index.py" --apk "$apk" || true)
    if [[ -z $pkg ]]; then warn "privapp: package of $(basename "$apk") unreadable, allowlist not copied"; return 0; fi
    out="$P_FS/$part/etc/permissions/privapp-permissions-${TARGET_DEVICE}-base-${pkg//./_}.xml"
    n=$(python3 - "$pkg" "$out" "$B_FS/$part/etc/permissions" <<'PY'
import glob, os, re, sys
pkg, out, d = sys.argv[1], sys.argv[2], sys.argv[3]
blocks = []
pat = re.compile(r'<privapp-permissions\s+package="%s"\s*>.*?</privapp-permissions>' % re.escape(pkg), re.S)
for f in sorted(glob.glob(os.path.join(d, "*.xml"))):
    try:
        s = open(f, encoding="utf-8", errors="replace").read()
    except OSError:
        continue
    s = re.sub(r'<!--.*?-->', '', s, flags=re.S)
    blocks += pat.findall(s)
if blocks:
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w", encoding="utf-8") as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n<!-- allowlist from the base ROM (port.sh) -->\n<permissions>\n')
        for b in blocks:
            f.write("    " + b.strip() + "\n")
        f.write("</permissions>\n")
    os.chmod(out, 0o644)
print(sum(len(re.findall(r'<(permission|deny-permission)\s', b)) for b in blocks))
PY
)
    if [[ ${n:-0} -gt 0 ]]; then
        ok "privapp: $n permissions for $pkg from the base allowlist -> ${out#"$P_FS"/}"
    else
        warn "privapp: allowlist for $pkg not found in the base $part/etc/permissions. If it bootloops with 'privapp-permissions allowlist' in logcat, this is the cause"
    fi
}

# other-device config overlays (toraidl/hyperos_port): framework/Settings/biometric resources
# specific to the hardware (brightness, camera cutout, screen corners, fingerprint sensor). Replaced with the base version if
# both exist. Telephony: copied from the base, or dropped if the base has none.
OVERLAYS_FROM_BASE="AospFrameworkResOverlay MiuiCarrierConfigOverlay SettingsRroDeviceSystemUiOverlay SettingsRroDeviceHideStatusBarOverlay MiuiBiometricResOverlay"
overlays_from_base() {
    local f b p
    # MiuiFrameworkResOverlay: keep the donor A17 APK as the shell (manifest/resource
    # scaffolding compatible with the donor framework-ext-res), but merge every value
    # from the marble base overlay into it (issue #5: base A16 APK breaks A17 idmaps).
    b=$(find "$B_FS/product" -type f -name "MiuiFrameworkResOverlay.apk" 2>/dev/null | head -n1)
    p=$(find "$P_FS/product" -type f -name "MiuiFrameworkResOverlay.apk" 2>/dev/null | head -n1)
    if [[ -n $b && -n $p ]]; then
        merge_overlay_values_from_base "$p" "$b" MiuiFrameworkResOverlay
    elif [[ -n $p ]]; then
        log "overlay: MiuiFrameworkResOverlay.apk not in the base, donor copy kept"
    elif [[ -n $b ]]; then
        mkdir -p "$P_FS/product/overlay"
        cp -f "$b" "$P_FS/product/overlay/MiuiFrameworkResOverlay.apk"
        ok "overlay from base: MiuiFrameworkResOverlay.apk"
    fi
    for f in $OVERLAYS_FROM_BASE; do
        b=$(find "$B_FS/product" -type f -name "$f.apk" 2>/dev/null | head -n1)
        p=$(find "$P_FS/product" -type f -name "$f.apk" 2>/dev/null | head -n1)
        if [[ -n $b && -n $p ]]; then
            cp -f "$b" "$p"; ok "overlay from base: $f.apk"
        elif [[ -n $p ]]; then
            log "overlay: $f.apk not in the base, donor copy kept"
        fi
    done
    b=$(find "$B_FS/product" -type f -name "MiuiFrameworkTelephonyResOverlay.apk" 2>/dev/null | head -n1)
    p=$(find "$P_FS/product" -type f -name "MiuiFrameworkTelephonyResOverlay.apk" 2>/dev/null | head -n1)
    if [[ -n $b ]]; then
        cp -f "$b" "${p:-$P_FS/product/overlay/MiuiFrameworkTelephonyResOverlay.apk}"
        ok "overlay from base: MiuiFrameworkTelephonyResOverlay.apk"
    elif [[ -n $p ]]; then
        rm -f "$p"; ok "overlay: donor MiuiFrameworkTelephonyResOverlay.apk dropped (the base has none)"
    fi
}

# app_from_base <folder name pattern>: the app folder in the base product replaces the donor one
# (toraidl: MiSound = audio/Dolby effects tied to the vendor HAL, *Biometric* = face unlock).
# MiSound is no longer in the default REPLACE_FROM_BASE list: the donor MiSound is kept.
app_from_base() {
    local pat=$1 b p rel
    b=$(find "$B_FS/product" -mindepth 2 -maxdepth 2 -type d -path "$B_FS/product/*app/*" -name "$pat" 2>/dev/null | head -n1)
    if [[ -z $b ]]; then log "$pat: not in the base, donor copy kept"; return 0; fi
    p=$(find "$P_FS/product" -mindepth 2 -maxdepth 2 -type d -path "$P_FS/product/*app/*" -name "$pat" 2>/dev/null | head -n1)
    rel=${b#"$B_FS"/}
    if [[ -n $p ]]; then rm -rf "$p"; fi
    mkdir -p "$P_FS/$(dirname "$rel")"
    cp -a "$b" "$P_FS/$rel"
    ok "$(basename "$b"): from base $rel${p:+ (replaces ${p#"$P_FS"/})}"
    base_privapp_perms "$rel"
}

# NFC from base: the donor NFC stack (XMNfcNci/Nfc_st) is built for the donor's
# NCI chip, while marble has the NXP SN100 controller. The base ROM ships the
# matching com.android.nfc app in product/pangu/system/app/NQNfcNci, so copy
# that over every donor NQNfcNci copy before debloat removes the donor apps.
# Without a base copy the donor NFC apps are kept (added to DEBLOAT_KEEP).
nfc_from_base() {
    local rel="" d p removed=0
    if [[ -d $B_FS/product/pangu/system/app/NQNfcNci ]]; then
        rel=product/pangu/system/app/NQNfcNci
    else
        d=$(find "$B_FS/product" -type d -name NQNfcNci 2>/dev/null | head -n1 || true)
        if [[ -n $d ]]; then rel=${d#"$B_FS"/}; fi
    fi
    if [[ -z $rel ]]; then
        # no replacement: protect the donor NFC apps from the debloat list
        DEBLOAT_KEEP="${DEBLOAT_KEEP:+$DEBLOAT_KEEP }XMNfcNci Nfc_st"
        warn "NFC: base has no product/.../NQNfcNci (searched product/pangu/system/app and product/), donor NFC apps kept"
        return 0
    fi
    while IFS= read -r -d '' p; do
        rm -rf "$p"; removed=$((removed + 1))
        log "NFC: donor NQNfcNci removed (${p#"$P_FS"/})"
    done < <(find "$P_FS" -type d -name NQNfcNci -prune -print0 2>/dev/null)
    mkdir -p "$P_FS/$(dirname "$rel")"
    rm -rf "${P_FS:?}/$rel"
    cp -a "$B_FS/$rel" "$P_FS/$rel"
    if [[ $removed -gt 0 ]]; then
        ok "NFC: NQNfcNci from base $rel (replaced $removed donor copy)"
    else
        ok "NFC: NQNfcNci from base $rel"
    fi
    base_privapp_perms "$rel"
}

# the donor stock Updater app offers OTAs for another ROM/device -> installing it on
# marble can brick. Always dropped (toraidl: Updater, MiuiUpdater).
remove_updater() {
    local d n=0
    while IFS= read -r -d '' d; do
        rm -rf "$d"; n=$((n + 1))
        ok "updater: ${d#"$P_FS"/} removed (a donor OTA must not be installed on marble)"
    done < <(find "$P_FS/product" "$P_FS/system_ext" "$P_FS/system/system" -mindepth 2 -maxdepth 2 -type d \
                \( -path '*/app/*' -o -path '*/priv-app/*' \) \( -name Updater -o -name MiuiUpdater \) -print0 2>/dev/null)
    if [[ $n -eq 0 ]]; then log "updater: no Updater app in the donor ROM"; fi
}

# xiaomi.eu donor ROM (not an official Xiaomi OTA)
donor_is_eu() {
    [[ ${PORT_ROM,,} == *xiaomi.eu* || ${PORT_ROM,,} == *xiaomieu* ]] && return 0
    grep -qsE '^ro\.build\.host=xiaomi\.eu$|^ro\.product\.mod_device=.*_xiaomieu' \
        "$P_FS/system/system/build.prop" "$P_FS/product/etc/build.prop" "$P_FS/mi_ext/etc/build.prop"
}

# xiaomi.eu donor specific steps, following toraidl/hyperos_port (is_eu_rom):
# - the SystemServerImpl constructor in miui-services.jar is emptied (calls the superclass only)
# - device_info.json (the "About phone" page) is taken from the base
# shellcheck disable=SC2034  # EU_SS_OK is read by branding_build_host (port_extras.sh)
eu_fixes() {
    local jar api res line bj sj
    log "xiaomi.eu donor detected -> xiaomi.eu specific steps"
    if [[ -f $B_FS/product/etc/device_info.json ]]; then
        cp -f "$B_FS/product/etc/device_info.json" "$P_FS/product/etc/device_info.json"
        ok "xiaomi.eu: device_info.json from the base"
    fi
    if ! is_true "${EU_SYSTEMSERVER_PATCH:-true}"; then log "xiaomi.eu: SystemServerImpl patch disabled (EU_SYSTEMSERVER_PATCH)"; return 0; fi
    jar=$(find "$P_FS/system_ext" "$P_FS/system/system" -type f -name miui-services.jar 2>/dev/null | head -n1)
    bj="$TOOLS_DIR/bin/apktool/baksmali-3.0.5.jar"; sj="$TOOLS_DIR/bin/apktool/smali-3.0.5.jar"
    if [[ -z $jar ]]; then warn "xiaomi.eu: miui-services.jar not found, SystemServerImpl patch skipped"; return 0; fi
    if ! command -v java >/dev/null || [[ ! -f $bj || ! -f $sj ]]; then
        warn "xiaomi.eu: java / smali not available -> SystemServerImpl NOT patched (toraidl always patches this for xiaomi.eu donors; bootloop risk)"
        return 0
    fi
    api=$(get_prop "$P_FS/system/system/build.prop" ro.build.version.sdk)
    python3 "$SCRIPT_DIR/jar_smali_patch.py" --jar "$jar" --cls com/android/server/SystemServerImpl \
        --baksmali "$bj" --smali "$sj" --api "${api:-34}" --work "$WORK/smali_ss" > "$WORK/eu_patch.log" 2>&1 || true
    while IFS= read -r line; do
        case $line in RESULT*|*JAVA_TOOL_OPTIONS*) ;; *) printf '    %s\n' "$line" ;; esac
    done < "$WORK/eu_patch.log"
    res=$(sed -n 's/^RESULT //p' "$WORK/eu_patch.log" | tail -n1)
    case $res in
        patched*)
            ok "xiaomi.eu: ${jar#"$P_FS"/}: SystemServerImpl constructor emptied (${res#patched })"
            EU_SS_OK=1
            # prebuilt odex/vdex were built from the OLD dex: checksums no longer match -> dropped,
            # ART uses the dex in the jar (then recompiled automatically by odrefresh)
            local o
            while IFS= read -r -d '' o; do
                rm -f "$o"; log "xiaomi.eu: ${o#"$P_FS"/} dropped (built from the old miui-services.jar)"
            done < <(find "$(dirname "$jar")/oat" -type f -name 'miui-services.*' -print0 2>/dev/null || true)
            ;;
        already*) ok "xiaomi.eu: SystemServerImpl is already minimal, no patch needed"; EU_SS_OK=1 ;;
        *) warn "xiaomi.eu: SystemServerImpl patch failed (${res:-no result}) -> bootloop risk, see the log" ;;
    esac
    rm -rf "$WORK/smali_ss"
}

patch_port_resources() {
    local item f src ms
    DEBLOAT_KEEP=$(debloat_keep)
    if [[ -n $GBOARD_APK ]]; then
        add_gboard
        DEBLOAT_KEEP+=" $GBOARD_DIR ${GBOARD_DIR##*/} $GBOARD_PACKAGE ${GBOARD_PKG_REAL:-}"
    fi
    if [[ -n ${DEBLOAT_KEEP// /} ]]; then log "debloat keep: $DEBLOAT_KEEP"; fi
    for item in $REPLACE_FROM_BASE; do
        case $item in
            device_features)
                res_from_base device_features product/etc/device_features \
                    product/etc/device_features vendor/etc/device_features odm/etc/device_features ;;
            displayconfig)
                res_from_base displayconfig product/etc/displayconfig \
                    product/etc/displayconfig vendor/etc/displayconfig odm/etc/displayconfig ;;
            overlay)
                for f in DevicesOverlay DevicesAndroidOverlay; do
                    if [[ -f $B_FS/product/overlay/$f.apk ]]; then
                        cp -a "$B_FS/product/overlay/$f.apk" "$P_FS/product/overlay/$f.apk"
                        ok "overlay from base: $f.apk"
                    else
                        warn "overlay: the base has no product/overlay/$f.apk"
                    fi
                done
                overlays_from_base ;;
            misound)
                app_from_base MiSound ;;
            biometric)
                app_from_base '*Biometric*' ;;
            camera)
                if src=$(first_existing "$B_FS" product/priv-app/MiuiCamera product/app/MiuiCamera product/data-app/MiuiCamera); then
                    rm -rf "$P_FS"/product/priv-app/MiuiCamera "$P_FS"/product/app/MiuiCamera "$P_FS"/product/data-app/MiuiCamera
                    mkdir -p "$P_FS/$(dirname "$src")"
                    cp -a "$B_FS/$src" "$P_FS/$src"
                    ok "camera: MiuiCamera from base $src"
                    base_privapp_perms "$src"
                else
                    warn "camera: the base has no MiuiCamera, the donor camera is used. If it crashes, fill devices/$TARGET_DEVICE/product/priv-app/MiuiCamera"
                fi ;;
            *) warn "REPLACE_FROM_BASE: unknown item '$item'" ;;
        esac
    done
    # MiSound is not in the default list: report which copy ends up in the ROM
    if ! in_list misound "$REPLACE_FROM_BASE"; then
        ms=$(find "$P_FS/product" -mindepth 2 -maxdepth 2 -type d -path "$P_FS/product/*app/*" -name MiSound 2>/dev/null | head -n1)
        if [[ -n $ms ]]; then
            log "MiSound: donor copy kept (${ms#"$P_FS"/})"
        else
            warn "MiSound: the donor has no MiSound app and the base copy is not used (REPLACE_FROM_BASE has no misound)"
        fi
    fi

    if [[ $DEBLOAT_PRESET == safe ]]; then
        local d freed=0 sz
        # all data-app folder contents removed, except those in DEBLOAT_SAFE_KEEP
        while IFS= read -r -d '' d; do
            if in_list "$(basename "$d")" "$DEBLOAT_SAFE_KEEP" || is_kept "${d#"$P_FS"/}" "$(basename "$d")"; then
                log "debloat (safe): ${d#"$P_FS"/} kept"; continue
            fi
            sz=$(du -sb "$d" | cut -f1); freed=$(( freed + sz ))
            log "debloat (safe): ${d#"$P_FS"/} ($(( sz / 1048576 )) MB)"
            rm -rf "$d"
        done < <(find "$P_FS" -mindepth 3 -maxdepth 5 -type d -path '*/data-app/*' -prune -print0)
        ok "debloat safe: data-app removed, saved $(( freed / 1048576 )) MB"
    fi

    nfc_from_base
    debloat_packages

    # path (contains '/'), from debloat_packages.txt and the debloat input, relative to the port partition root
    local sz
    while IFS= read -r item; do
        item=${item#/}
        case $item in *..*|"") warn "debloat: invalid path '$item', skipped"; continue ;; esac
        if [[ -e $P_FS/$item ]]; then
            if is_kept "$item" "$(basename "$item")"; then log "debloat: $item kept (keep/protected)"; continue; fi
            sz=$(du -sb "$P_FS/$item" | cut -f1)
            rm -rf "${P_FS:?}/$item"; ok "debloat: $item ($(( sz / 1048576 )) MB)"
        else
            log "debloat: $item does not exist, skipped"
        fi
    done < <(debloat_tokens | grep -v '^!' | grep '/' | sort -u || true)

    check_ime_left
    report_google
}

# Gboard as a system app. It becomes the default keyboard if other system keyboards
# (Sogou/Baidu) are debloated: Android picks the remaining system IME on first boot.
add_gboard() {
    local src dst="$P_FS/$GBOARD_DIR" name pkg n
    name=${GBOARD_DIR##*/}
    if [[ ! -d $P_FS/${GBOARD_DIR%%/*} ]]; then warn "Gboard: partition ${GBOARD_DIR%%/*} missing, skipped"; return 0; fi
    src=$(fetch "$GBOARD_APK" "$WORK/dl" "$name.apk")
    pkg=$(python3 "$SCRIPT_DIR/apk_index.py" --apk "$src")
    [[ -n $pkg ]] || die "GBOARD_APK is not a valid APK (AndroidManifest unreadable)"
    if [[ $pkg != "$GBOARD_PACKAGE" ]]; then
        log "Gboard: APK package '$pkg', not $GBOARD_PACKAGE (installing anyway)"
    fi
    GBOARD_PKG_REAL=$pkg
    # drop any other copy of this package so PackageManager sees a single Gboard
    python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" 2>/dev/null | awk -F'\t' -v p="$pkg" '$1 == p {print $2}' \
        > "$WORK/gboard_dirs.txt" || true
    local d
    while IFS= read -r d; do
        [[ -n $d && $d != "$GBOARD_DIR" ]] || continue
        rm -rf "${P_FS:?}/$d"
        warn "Gboard: duplicate copy in $d removed"
    done < "$WORK/gboard_dirs.txt"
    rm -rf "$dst"; mkdir -p "$dst"
    cp -f "$src" "$dst/$name.apk"
    chmod 0644 "$dst/$name.apk"
    # native libs extracted into lib/arm64 so it runs even if the APK libs are compressed
    # (uses python zipfile: unzip exits 1 on APKs with a v2/v3 signature block)
    n=$(python3 - "$src" "$dst" <<'PY'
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
)
    log "Gboard: $n native libs extracted into $GBOARD_DIR/lib"
    ok "Gboard: $pkg -> $GBOARD_DIR/$name.apk ($(( $(stat -c%s "$src") / 1048576 )) MB)"
}

# info: Google apps present in the ported ROM (CN donor ROMs usually lack a full Play Store/GMS)
report_google() {
    local idx="$WORK/google_index.tsv" list core p have=""
    # APEX-aware index: Android 17 global donors ship GMS Core inside the
    # com.google.android.gmssystem APEX, which a plain APK folder listing misses.
    gms_apk_index "$P_FS" "$idx"
    list=$(awk -F'\t' '$1 ~ /^com\.google\.|^com\.android\.vending$/ {print $1"\t"$2}' "$idx" | sort -u || true)
    for core in com.google.android.gms com.google.android.gsf com.android.vending; do
        if grep -q "^$core"$'\t' <<< "$list"; then have+=" $core"; fi
    done
    if [[ -n $list ]]; then
        log "Google: Google apps in the ported ROM:"
        while IFS=$'\t' read -r p d; do printf '    %-45s %s\n' "$p" "$d"; done <<< "$list"
    else
        log "Google: no Google apps in the ported ROM"
    fi
    for core in com.google.android.gms com.google.android.gsf com.android.vending; do
        in_list "$core" "$have" || warn "Google: $core missing -> Play Store/Google login must be installed manually after boot"
    done
}

# warn if all keyboards were removed (initial setup needs a keyboard for the Wi-Fi password)
IME_PACKAGES="com.charlie.android.inputmethod.latin com.sohu.inputmethod.sogou.xiaomi com.sohu.inputmethod.sogou com.baidu.input_mi \
com.iflytek.inputmethod.miui com.google.android.inputmethod.latin com.android.inputmethod.latin \
com.touchtype.swiftkey com.samsung.android.honeyboard"
check_ime_left() {
    local left
    local gb=${GBOARD_PKG_REAL:-$GBOARD_PACKAGE}
    left=$(python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" | cut -f1 | while read -r p; do
        if in_list "$p" "$IME_PACKAGES $gb"; then echo "$p"; fi; done | sort -u | tr '\n' ' ')
    if [[ -n ${left// /} ]]; then
        ok "remaining keyboards: $left"
        if [[ -n $GBOARD_APK && $(wc -w <<< "$left") -gt 1 ]] && in_list "$gb" "$left"; then
            warn "other system keyboards besides Gboard remain ($left). The first boot default may not be Gboard; debloat the other keyboards so Gboard is surely the default"
        fi
    else
        warn "NO keyboard left in the ROM (Sogou/Baidu/iFlytek/Gboard removed). Initial setup cannot type the Wi-Fi password. Keep one IME in debloat_packages.txt"
    fi
}

# packages that must not be removed even if listed (can cause a bootloop)
PROTECTED_PACKAGES="android com.android.systemui com.android.settings com.android.phone \
com.android.providers.settings com.android.providers.telephony com.android.shell \
com.miui.home com.miui.securitycenter com.miui.core com.miui.system com.miui.rom \
com.android.permissioncontroller com.google.android.webview com.android.webview \
com.google.android.gms com.google.android.gsf com.android.vending com.xiaomi.xmsf \
com.android.packageinstaller com.miui.packageinstaller com.android.inputmethod.latin"

# debloat by package name: from debloat_packages.txt + the debloat input.
# Free format: comma/line/space separated, the label after '|' or '#' is ignored.
# Packages not in the ROM are skipped (the build is not aborted).
# APK folders that must not be removed even if listed
PROTECTED_APPS="SystemUI MiuiSystemUI Settings MiuiHome SecurityCenter MIUISecurityCenter \
TeleService Telecom PermissionController GooglePermissionController GmsCore PrebuiltGmsCore \
Phonesky GoogleServicesFramework WebViewGoogle WebViewGoogle64 webview Shell \
SettingsProvider TelephonyProvider PackageInstaller MIUIPackageInstaller framework-res \
MiuiFrameworkResOverlay XiaomiServiceFramework"

# debloat list tokens: comma / line / space separated; the label after '|' or '#' is dropped
debloat_tokens() {
    { if [[ -f $DEBLOAT_PACKAGES_FILE ]]; then cat "$DEBLOAT_PACKAGES_FILE"; fi; printf '\n%s\n' "$DEBLOAT"; } \
        | sed -e 's/#.*//' | tr ',' '\n' | sed -e 's/|.*//' | tr -s '[:space:]' '\n' | grep -v '^$' || true
}

# keep list: '!'-prefixed tokens in debloat_packages.txt / the debloat input (package, folder, or path)
debloat_keep() { debloat_tokens | grep '^!' | sed 's/^!//' | sort -u | tr '\n' ' ' || true; }

is_kept() { # values... -> 0 if any is in the keep list / built-in protection
    local v
    for v in "$@"; do
        [[ -n $v ]] || continue
        if in_list "$v" "$DEBLOAT_KEEP $PROTECTED_APPS $PROTECTED_PACKAGES"; then return 0; fi
    done
    return 1
}

# debloat by package name (com.xxx) and APK folder name (MiuiCompass).
# Entries not in the ROM are skipped, the build is not aborted.
debloat_packages() {
    local toks pkgs apps idx="$WORK/apk_index.tsv" pkg app dir d sz freed=0 hit=0 miss=""
    toks=$(debloat_tokens | grep -v '^!' || true)
    pkgs=$(grep -E '^[a-z][a-z0-9_]*(\.[a-z0-9_]+)+$' <<< "$toks" | sort -u | tr '\n' ' ' || true)
    apps=$(grep -E '^[A-Za-z][A-Za-z0-9_-]*$' <<< "$toks" | sort -u | tr '\n' ' ' || true)
    [[ -n ${pkgs// /}${apps// /} ]] || return 0
    log "debloat: $(wc -w <<< "$pkgs") package names + $(wc -w <<< "$apps") APK folder names"

    # --- package names
    if [[ -n ${pkgs// /} ]]; then
        python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" > "$idx"
        log "  $(wc -l < "$idx") APKs indexed in the ported ROM"
        for pkg in $pkgs; do
            dir=$(awk -F'\t' -v p="$pkg" '$1 == p {print $2; exit}' "$idx")
            if is_kept "$pkg" "$dir" "${dir##*/}"; then log "debloat: $pkg kept (keep/protected)"; continue; fi
            if [[ -z $dir || ! -d $P_FS/$dir ]]; then miss+=" $pkg"; continue; fi
            sz=$(du -sb "$P_FS/$dir" | cut -f1); freed=$(( freed + sz )); hit=$((hit + 1))
            rm -rf "${P_FS:?}/$dir"
            ok "debloat: $pkg -> $dir ($(( sz / 1048576 )) MB)"
        done
    fi

    # --- APK folder names (in app/, priv-app/, data-app/ of every port partition)
    for app in $apps; do
        if is_kept "$app"; then log "debloat: $app kept (keep/protected)"; continue; fi
        local found=0
        while IFS= read -r -d '' d; do
            sz=$(du -sb "$d" | cut -f1); freed=$(( freed + sz )); hit=$((hit + 1)); found=1
            rm -rf "$d"
            ok "debloat: $app -> ${d#"$P_FS"/} ($(( sz / 1048576 )) MB)"
        done < <(find "$P_FS" -mindepth 3 -maxdepth 6 -type d \
                    \( -path "*/app/$app" -o -path "*/priv-app/$app" -o -path "*/data-app/$app" \) -prune -print0)
        if [[ $found == 0 ]]; then miss+=" $app"; fi
    done

    ok "debloat: $hit removed, saved $(( freed / 1048576 )) MB"
    if [[ -n $miss ]]; then log "  not in the ROM (skipped):$miss"; fi
}

report_app_sizes() { # 25 largest apps in the port partitions (material for manual debloat)
    log "25 largest apps/folders in the ported ROM (for the debloat input):"
    local rep="$WORK/app_sizes.txt"
    find "$P_FS" -mindepth 2 -maxdepth 5 -type d \( -path '*/app/*' -o -path '*/priv-app/*' -o -path '*/data-app/*' \) \
        -prune -print0 2>/dev/null | xargs -0 -r du -sm 2>/dev/null > "$rep.raw" || true
    sort -rn "$rep.raw" > "$rep" || true
    local n=0 sz d
    while read -r sz d; do
        n=$((n + 1)); [[ $n -le 25 ]] || break
        printf '    %6s MB  %s\n' "$sz" "${d#"$P_FS"/}"
    done < "$rep"
}

# extra files from the repo: devices/<device>/<partition>/... copied over the extracted result
apply_device_files() {
    local dir=$DEVICE_FILES_DIR part root n
    if [[ ! -d $dir ]]; then log "devices: $dir does not exist, skipped"; return 0; fi
    for part in system system_ext product mi_ext vendor odm; do
        [[ -d $dir/$part ]] || continue
        case $part in vendor|odm) root=$B_FS ;; *) root=$P_FS ;; esac
        if [[ ! -d $root/$part ]]; then warn "devices: $part not extracted, $dir/$part skipped"; continue; fi
        n=$(find "$dir/$part" -type f ! -name '.gitkeep' ! -name 'README*' | wc -l)
        [[ $n -gt 0 ]] || continue
        (cd "$dir/$part" && find . -type f ! -name '.gitkeep' ! -name 'README*' -print0 | \
            while IFS= read -r -d '' f; do
                mkdir -p "$root/$part/$(dirname "$f")"
                cp -f "$f" "$root/$part/$f"
            done)
        ok "devices: $n files copied over $part"
    done
}

# Label the marble vibrator bridge (devices/marble/vendor) and add the minimal
# hal_vibrator_default self-call rule to the vendor CIL; see
# scripts/vibrator_bridge_fix.py (issue #4).
vibrator_bridge_fix() {
    local bridge="$DEVICE_FILES_DIR/vendor/bin/hw/vibrator-bridge" logf="$WORK/vibrator_bridge.log" line
    [[ -f $bridge ]] || return 0
    if ! python3 "$SCRIPT_DIR/vibrator_bridge_fix.py" "$B_FS" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "vibrator-bridge: cannot label/patch the vendor tree (do not flash this build)"
    fi
    while IFS= read -r line; do log "$line"; done < "$logf"
    ok "vibrator-bridge: vendor AIDL bridge included (IVibrator/default -> vibratorfeature)"
}

# HWCodecFix v1.7 for Android 17 / HyperOS 4 donors: rank the hardware
# decoders first and provide every codec/perf XML variant the ported ROM may
# request in /vendor/etc (the stock marble vendor ships _ukee). Variant names
# come from the effective ro.media.xml_variant.* properties, the donor's
# original vendor/odm XML filenames and a _xxx_skuN string scan of the donor
# binaries; see scripts/hw_codec_fix.py. Runs on the extracted base vendor
# before repack, while the donor vendor/odm images are still available.
hw_codec_fix() {
    if ! is_true "$HW_CODEC_FIX"; then
        log "hw-codec: skipped (HW_CODEC_FIX=$HW_CODEC_FIX)"
        return 0
    fi
    local logf="$WORK/hw_codec.log" line dump=""
    local stock_variant=$HW_CODEC_STOCK_VARIANT
    [[ -z $stock_variant && $TARGET_DEVICE == marble ]] && stock_variant=_ukee
    for t in "${EXTRACT_EROFS:+$(dirname "$EXTRACT_EROFS")/dump.erofs}" "$BIN/dump.erofs" "$BIN/erofs/dump.erofs"; do
        [[ -x $t ]] && { dump=$t; break; }
    done
    if ! python3 "$SCRIPT_DIR/hw_codec_fix.py" --sku "$TARGET_DEVICE" "$B_FS" "$P_FS" \
            --stock-variant "$stock_variant" \
            --donor-vendor "$P_IMG/vendor.img" \
            --donor-odm "$P_IMG/odm.img" \
            --dump-erofs "$dump" \
            --extract-erofs "${EXTRACT_EROFS:-$BIN/extract.erofs}" \
            --imgextractor "$PYBIN/imgextractor/imgextractor.py" \
            --workdir "$WORK" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "hw-codec: cannot patch the vendor codec XMLs (do not flash this build)"
    fi
    while IFS= read -r line; do log "$line"; done < "$logf"
    ok "hw-codec: hardware decoders ranked first and codec XML variant(s) ready"
}

# ------------------------------------------------------------------ native marble tools
# Optional tools copied from BaSO4X/marble_rom_build (tools/): they need
# an Android NDK toolchain, plus Rust and 7z for the Bluetooth bridge.
# auto = run when the toolchain is available, true = require it, false = skip.
NATIVE_MARBLE_TOOLS=${NATIVE_MARBLE_TOOLS:-auto}

native_marble_tools_mode() { # -> 0 = enabled or auto, 1 = disabled; dies on an invalid value
    case ${NATIVE_MARBLE_TOOLS,,} in
        false|0|no|off) return 1 ;;
        auto|true|1|yes) return 0 ;;
        *) die "NATIVE_MARBLE_TOOLS=${NATIVE_MARBLE_TOOLS} is invalid (auto, true or false)" ;;
    esac
}

# Bluetooth Audio AIDL bridge (A17 framework -> legacy HIDL backend), including
# the LHDC v5 companion, the stale-port audio HAL and the audio policy patch.
# Builds from tools/bluetooth_audio_aidl_bridge/rom_integration.
bluetooth_audio_fix() {
    local logf="$WORK/bluetooth_audio.log" line cargo seven
    native_marble_tools_mode || { log "bt-audio: skipped (NATIVE_MARBLE_TOOLS=$NATIVE_MARBLE_TOOLS)"; return 0; }
    if [[ ! -f $P_FS/system/system/apex/com.android.bt.apex ]]; then
        log "bt-audio: the donor has no system/apex/com.android.bt.apex, skipped"; return 0
    fi
    if [[ ! -f $B_FS/vendor/etc/audio/sku_ukee_qssi/audio_policy_configuration.xml ]]; then
        log "bt-audio: the marble vendor has no sku_ukee_qssi audio policy, skipped"; return 0
    fi
    if [[ -z ${ANDROID_NDK:-} || ! -d ${ANDROID_NDK:-} ]]; then
        if is_true "$NATIVE_MARBLE_TOOLS"; then die "bt-audio: ANDROID_NDK is required (NATIVE_MARBLE_TOOLS=true)"; fi
        log "bt-audio: skipped (ANDROID_NDK not set)"; return 0
    fi
    cargo=$(command -v "${CARGO:-cargo}" 2>/dev/null || true)
    if [[ -n ${SEVEN_ZIP:-} ]]; then
        seven=$(command -v "$SEVEN_ZIP" 2>/dev/null || true)
    else
        seven=$(command -v 7zz 2>/dev/null || command -v 7z 2>/dev/null || true)
    fi
    if [[ -z $cargo || -z $seven ]]; then
        if is_true "$NATIVE_MARBLE_TOOLS"; then
            die "bt-audio: cargo and 7z are required (cargo=${cargo:-missing} 7z=${seven:-missing})"
        fi
        log "bt-audio: skipped (cargo/7z not available)"; return 0
    fi
    if ! bash "$SCRIPT_DIR/../tools/bluetooth_audio_aidl_bridge/rom_integration/build_and_install.sh" \
            "$ANDROID_NDK" "$cargo" "$seven" "$B_FS" "$P_FS/system/system" "$P_FS/config" \
            "$TARGET_DEVICE" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "bt-audio: Bluetooth Audio AIDL bridge install failed (do not flash this build)"
    fi
    while IFS= read -r line; do log "bt-audio: $line"; done < "$logf"
    ok "bt-audio: Bluetooth Audio AIDL bridge installed"
}

# Dolby AC-4 OMX compatibility: keep the marble vendor decoder usable on the
# newer framework. Builds from tools/ac4_compat.
ac4_compat_fix() {
    local logf="$WORK/ac4_compat.log" line sdk
    native_marble_tools_mode || { log "ac4: skipped (NATIVE_MARBLE_TOOLS=$NATIVE_MARBLE_TOOLS)"; return 0; }
    if [[ ! -f $B_FS/vendor/lib/libstagefright_soft_ac4dec.so ]]; then
        log "ac4: the marble vendor has no AC-4 decoder, skipped"; return 0
    fi
    if [[ -z ${ANDROID_NDK:-} || ! -d ${ANDROID_NDK:-} ]]; then
        if is_true "$NATIVE_MARBLE_TOOLS"; then die "ac4: ANDROID_NDK is required (NATIVE_MARBLE_TOOLS=true)"; fi
        log "ac4: skipped (ANDROID_NDK not set)"; return 0
    fi
    sdk=$(get_prop "$P_FS/system/system/build.prop" ro.build.version.sdk)
    if [[ ! $sdk =~ ^[0-9]+$ ]]; then
        if is_true "$NATIVE_MARBLE_TOOLS"; then die "ac4: cannot read the donor SDK from system/system/build.prop"; fi
        log "ac4: skipped (donor SDK unknown)"; return 0
    fi
    if ! bash "$SCRIPT_DIR/../tools/ac4_compat/build.sh" \
            "$ANDROID_NDK" "$B_FS/vendor" "$sdk" "$TARGET_DEVICE" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "ac4: AC-4 compatibility install failed (do not flash this build)"
    fi
    while IFS= read -r line; do log "ac4: $line"; done < "$logf"
    ok "ac4: Dolby AC-4 decoder kept with the compatibility wrapper"
}

# Label the marble IR AIDL bridge (devices/marble/vendor): the stock vendor
# policy already allows hal_ir_default to register hal_ir_service and use
# /dev/ir_spi, so only the vendor fs_config/file_contexts entries are needed;
# see scripts/ir_bridge_fix.py (issue #1).
ir_bridge_fix() {
    local bridge="$DEVICE_FILES_DIR/vendor/bin/hw/ir-bridge" logf="$WORK/ir_bridge.log" line
    [[ -f $bridge ]] || return 0
    if ! python3 "$SCRIPT_DIR/ir_bridge_fix.py" "$B_FS" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "ir-bridge: cannot label the vendor tree (do not flash this build)"
    fi
    while IFS= read -r line; do log "$line"; done < "$logf"
    ok "ir-bridge: vendor AIDL IConsumerIr/default service included"
}

# Label the marble micharge AIDL bridge (devices/marble/vendor): exposes the
# A17 AIDL vendor.xiaomi.hardware.micharge.IMiCharge/default HAL on top of the
# stock charging sysfs (including the AIDL-only common-info methods) and lets
# platform_app clients (PowerInsight) reach it. See scripts/micharge_bridge_fix.py.
micharge_bridge_fix() {
    local bridge="$DEVICE_FILES_DIR/vendor/bin/hw/micharge-bridge" logf="$WORK/micharge_bridge.log" line
    [[ -f $bridge ]] || return 0
    if ! python3 "$SCRIPT_DIR/micharge_bridge_fix.py" "$B_FS" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "micharge-bridge: cannot label/patch the vendor tree (do not flash this build)"
    fi
    while IFS= read -r line; do log "$line"; done < "$logf"
    ok "micharge-bridge: vendor AIDL IMiCharge/default service included"
}

# Label the bundled vendor libraries (devices/marble/vendor/lib64, e.g. the
# libvideoservice*.so files from BaSO4X/marble_rom_build) copied by
# apply_device_files; see scripts/vendor_lib_fix.py.
vendor_lib_fix() {
    local logf="$WORK/vendor_lib.log" line
    if ! python3 "$SCRIPT_DIR/vendor_lib_fix.py" "$B_FS" "$DEVICE_FILES_DIR" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "vendor-lib: cannot label the bundled vendor libraries (do not flash this build)"
    fi
    while IFS= read -r line; do log "$line"; done < "$logf"
    ok "vendor-lib: bundled vendor libraries labeled (same_process_hal_file)"
}

# Label the marble runtime tweak scripts/rc (devices/marble/vendor/etc) and add
# the marble_tweaks vendor domain with its narrow sysfs/toolbox rules; the
# package-disable service runs in the shell domain. Part of the EXTRA_PROPS
# switch: with EXTRA_PROPS off the files copied by apply_device_files are
# removed again, so init never loads an unlabeled service. See
# scripts/marble_tweaks_fix.py.
marble_tweaks_fix() {
    local rc="$DEVICE_FILES_DIR/vendor/etc/init/marble-tweaks.rc" logf="$WORK/marble_tweaks.log" line
    [[ -f $rc ]] || return 0
    case ${EXTRA_PROPS:-off} in
        [Tt][Rr][Uu][Ee]|[Oo][Nn]|1|[Yy][Ee][Ss]|[Aa][Ll][Ll]) ;;
        *)
            rm -f "$B_FS/vendor/etc/init/marble-tweaks.rc" \
                  "$B_FS/vendor/etc/marble-tweaks.sh" \
                  "$B_FS/vendor/etc/marble-tweaks-pm.sh"
            log "marble-tweaks: skipped (EXTRA_PROPS=${EXTRA_PROPS:-off}; the runtime tweaks follow the extra props switch)"
            return 0 ;;
    esac
    if ! python3 "$SCRIPT_DIR/marble_tweaks_fix.py" "$B_FS" "$P_FS" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "marble-tweaks: cannot label/patch the vendor tree (do not flash this build)"
    fi
    while IFS= read -r line; do log "$line"; done < "$logf"
    ok "marble-tweaks: runtime tweaks included (thermal profile, I/O scheduler, package disable)"
}

GPU_DRIVER=${GPU_DRIVER:-true}   # true = overlay the bundled Adreno driver, false = keep the base one
# Copy the bundled Adreno GPU driver (devices/marble/gpu_driver/vendor) over the
# base vendor tree, then label its files and append them to the runtime
# vendor_file_contexts. Same method as BaSO4X/marble_rom_build. See
# scripts/gpu_driver_fix.py.
gpu_driver_fix() {
    local mode=${GPU_DRIVER,,} src="$DEVICE_FILES_DIR/gpu_driver" logf="$WORK/gpu_driver.log" line f n=0
    case $mode in
        false|0|no|off) log "gpu-driver: disabled (GPU_DRIVER=$GPU_DRIVER)"; return 0 ;;
        true|1|yes|on|"") ;;
        *) warn "gpu-driver: GPU_DRIVER '$GPU_DRIVER' unknown (true|false), keeping the base driver"; return 0 ;;
    esac
    if [[ ! -d $src/vendor ]]; then log "gpu-driver: no driver files in $src/vendor, skipped"; return 0; fi
    if [[ ! -d $B_FS/vendor ]]; then warn "gpu-driver: vendor not extracted, skipped"; return 0; fi
    while IFS= read -r -d '' f; do
        mkdir -p "$B_FS/vendor/$(dirname "$f")"
        cp -f "$src/vendor/$f" "$B_FS/vendor/$f"
        n=$((n + 1))
    done < <(cd "$src/vendor" && find . -type f -print0)
    if ! python3 "$SCRIPT_DIR/gpu_driver_fix.py" "$B_FS" "$src" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "gpu-driver: cannot label the vendor tree (do not flash this build)"
    fi
    while IFS= read -r line; do log "$line"; done < "$logf"
    ok "gpu-driver: Adreno GPU driver applied ($n files)"
}

# 1000NitsUnlock marble panel fix (devices/marble/vendor/etc): the module's
# two mdss_dsi XMLs are copied over the base vendor tree by apply_device_files;
# this verifies the modded brightness values and labels both files. See
# scripts/nits_unlock_fix.py.
nits_unlock_fix() {
    local f logf="$WORK/nits_unlock.log" line
    for f in "$DEVICE_FILES_DIR/vendor/etc/mdss_dsi_m16t_36_02_0a_dsc_vid_mi.xml" \
             "$DEVICE_FILES_DIR/vendor/etc/mdss_dsi_m16t_36_0d_0b_dsc_vid_mi.xml"; do
        if [[ ! -f $f ]]; then
            log "nits-unlock: $(basename "$f") missing, skipped"
            return 0
        fi
    done
    if ! python3 "$SCRIPT_DIR/nits_unlock_fix.py" "$B_FS" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "nits-unlock: cannot apply/label the marble panel XMLs (do not flash this build)"
    fi
    while IFS= read -r line; do log "$line"; done < "$logf"
    ok "nits-unlock: 1000NitsUnlock marble panel XMLs installed"
}

# GPU stability (from BaSO4X/marble_rom_build): disable KGSL preemption in the
# vendor post-boot script and allow graphicsengine to read the hwservicemanager
# property (Vulkan pipeline cache). The optional frame-limit props are written
# only with DISPLAY_FRAME_UNLOCK=true; see scripts/gpu_stability_fix.py.
gpu_stability_fix() {
    local logf="$WORK/gpu_stability.log" line extra=()
    if is_true "$DISPLAY_FRAME_UNLOCK"; then extra+=(--display-unlock); fi
    if ! python3 "$SCRIPT_DIR/gpu_stability_fix.py" "$B_FS" "$P_FS" "${extra[@]}" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "gpu-fix: cannot patch the GPU stability settings (do not flash this build)"
    fi
    while IFS= read -r line; do log "$line"; done < "$logf"
    ok "gpu-fix: KGSL preemption disabled and Vulkan property rule applied"
}

# BaSO4X/marble_rom_build parity: keep MGLRU, remove the duplicate
# swapon_all, add the TurboSched property rules and refresh the system_ext
# sepolicy hash. Runs after gpu_stability_fix so the hash includes its rule.
# See scripts/marble_parity_fix.py.
marble_parity_fix() {
    local logf="$WORK/marble_parity.log" line
    if ! python3 "$SCRIPT_DIR/marble_parity_fix.py" "$B_FS" "$P_FS" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "parity-fix: cannot apply the MGLRU/swapon/TurboSched parity fixes (do not flash this build)"
    fi
    while IFS= read -r line; do log "$line"; done < "$logf"
    ok "parity-fix: MGLRU kept, swapon_all disabled, TurboSched rules + sepolicy hash updated"
}

# A17 donor: GMS runs in its own gmscore_app domain, which the base vendor
# policy omits from vendor_hal_qspmhal_client (only dontaudit rules exist).
# libadreno_app_profiles.so cannot find the stock HIDL QSPM HAL in that domain
# and skips Adreno app profiles; see scripts/qspm_fix.py.
qspm_fix() {
    local logf="$WORK/qspm_fix.log" line
    if ! python3 "$SCRIPT_DIR/qspm_fix.py" "$B_FS" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "qspm-fix: cannot patch vendor sepolicy (do not flash this build)"
    fi
    while IFS= read -r line; do log "$line"; done < "$logf"
    ok "qspm-fix: gmscore_app allowed to use HIDL vendor_hal_qspmhal"
}

# A17 donor: HyperOSCustFeatureResolve lives in system_server and is labelled
# hyperos_cust_feature_resolve_service in system_ext, but the donor policy only
# grants find to untrusted_app_all. Platform/vendor app domains get SELinux
# find denials and an NPE fallback on every call. Only domains declared in the
# base/port policy CIL are patched so a different donor cannot make the policy
# fail to compile; see scripts/cust_feature_resolve_fix.py.
cust_feature_resolve_fix() {
    local logf="$WORK/cust_feature_resolve_fix.log" line
    if ! python3 "$SCRIPT_DIR/cust_feature_resolve_fix.py" "$B_FS" "$P_FS" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "cust-feature-fix: cannot patch system_ext sepolicy (do not flash this build)"
    fi
    while IFS= read -r line; do log "$line"; done < "$logf"
    if grep -q 'skipped' "$logf"; then
        warn "cust-feature-fix: skipped (see log); app domains may still fall back on HyperOSCustFeatureResolve"
        return 0
    fi
    ok "cust-feature-fix: platform/vendor app domains allowed to find HyperOSCustFeatureResolve"
}

# BaSO4X: the donor FOD props describe the donor's fingerprint sensor. Drop them
# from the ported donor build.props so marble's stock vendor settings win; see
# scripts/fod_prop_cleanup.py.
fod_prop_cleanup() {
    local logf="$WORK/fod_prop_cleanup.log" line
    if ! python3 "$SCRIPT_DIR/fod_prop_cleanup.py" "$P_FS" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "fod-prop: cannot clean donor FOD properties (do not flash this build)"
    fi
    while IFS= read -r line; do log "$line"; done < "$logf"
    ok "fod-prop: donor FOD properties cleaned"
}

# ------------------------------------------------------------------ patch: vendor
# FSTAB_FLAGS: fstab_patch.py argument string (lists use commas, intentionally word-split)
build_fstab_flags() {
    FSTAB_FLAGS=""
    if is_true "$DISABLE_AVB"; then FSTAB_FLAGS+=" --no-avb"; fi
    if is_true "$DISABLE_ENCRYPTION"; then FSTAB_FLAGS+=" --no-encrypt"; fi
    FSTAB_FLAGS+=" --ext4=${EXT4_PARTITIONS// /,}"
    # MOUNT_RW, not RW_MOUNT: the images stay writable but boot read-only by
    # default (a rw system partition is detected by banking apps). Remount with
    # `mount -o remount,rw /system` etc. when you really need to edit.
    if is_true "$MOUNT_RW"; then FSTAB_FLAGS+=" --rw=${EXT4_PARTITIONS// /,}"; fi
}

patch_fstab_file() {
    # shellcheck disable=SC2086
    python3 "$SCRIPT_DIR/fstab_patch.py" "$1" $FSTAB_FLAGS
}

patch_vendor_fstab() {
    local f found=0 p
    while IFS= read -r -d '' f; do
        log "fstab vendor: ${f#"$B_FS"/}"
        patch_fstab_file "$f"; found=1
    done < <(if [[ -d $B_FS/vendor/etc ]]; then find "$B_FS/vendor/etc" -maxdepth 1 -type f -name 'fstab.*' -print0; fi)
    if [[ $found != 1 ]]; then
        warn "no fstab found in vendor/etc"
        return 0
    fi
    # every EXT4 partition must have a mount line in the vendor fstab; otherwise init will not mount it
    for p in $EXT4_PARTITIONS; do
        if ! grep -qE "^[^#]*[[:space:]]/${p}[[:space:]]" "$B_FS"/vendor/etc/fstab.* 2>/dev/null; then
            warn "fstab: mount point /$p missing from vendor/etc/fstab.* -> the $p EXT4 may not be mounted (bootloop). Remove $p from ext4_partitions"
        fi
    done
}

patch_vendor_boot() {
    local img="$B_IMG/vendor_boot.img" t="$WORK/vendor_boot" c ent fmt cp patched=0
    [[ -f $img ]] || { warn "vendor_boot.img missing, first-stage fstab not patched"; return 0; }
    rm -rf "$t"; mkdir -p "$t"
    (
        cd "$t"
        magiskboot unpack -h "$img" >/dev/null 2>&1 || exit 3
        shopt -s nullglob
        for c in ramdisk.cpio vendor_ramdisk/*.cpio; do
            [[ -f $c ]] || continue
            # the ramdisk may still be compressed (lz4_legacy/gzip) even if magiskboot reports raw
            fmt=$(magiskboot decompress "$c" "$c.dec" 2>&1 | sed -n 's/^Detected format: \[\(.*\)\]$/\1/p' | head -n1 || true)
            if [[ -s $c.dec ]]; then cp="$c.dec"; else cp="$c"; fmt=raw; rm -f "$c.dec"; fi
            rm -rf x; mkdir x
            (cd x && magiskboot cpio "../$cp" extract >/dev/null 2>&1) || true
            while IFS= read -r -d '' ent; do
                ent=${ent#x/}
                echo "  [vendor_boot] $c ($fmt): $ent"
                patch_fstab_file "x/$ent"
                magiskboot cpio "$cp" "add 0644 $ent x/$ent" >/dev/null 2>&1
                patched=1
            done < <(find x -type f -name 'fstab.*' -print0)
            if [[ $cp != "$c" ]]; then
                magiskboot compress="$fmt" "$cp" "$c.new" >/dev/null 2>&1 || exit 5
                mv -f "$c.new" "$c"; rm -f "$cp"
            fi
        done
        rm -rf x
        [[ $patched == 1 ]] || exit 4
        magiskboot repack "$img" new.img >/dev/null 2>&1 || exit 5
        mv -f new.img "$img"
    ) || {
        case $? in
            3) warn "magiskboot failed to unpack vendor_boot" ;;
            4) warn "no fstab in the vendor_boot ramdisk (the first-stage fstab may be in dtb/boot)" ;;
            *) warn "vendor_boot repack failed, using the original vendor_boot" ;;
        esac
        rm -rf "$t"; return 0
    }
    rm -rf "$t"
    ok "vendor_boot: first-stage fstab patched"
}

patch_vbmeta() {
    local v
    is_true "$DISABLE_AVB" || return 0
    for v in vbmeta vbmeta_system vbmeta_vendor; do
        [[ -f $B_IMG/$v.img ]] || continue
        python3 "$PYBIN/patch-vbmeta.py" "$B_IMG/$v.img" >/dev/null
        ok "$v: disable-verity+verification flags set"
    done
}

# ------------------------------------------------------------------ super
resolve_super() { # set SUPER_SIZE (angka), SUPER_GROUP, SUPER_GMAX
    [[ -z ${SUPER_GMAX:-} ]] || return 0
    if [[ $SUPER_SIZE == auto ]]; then
        if [[ -n ${LP_SUPER_SIZE:-} && $LP_SUPER_SIZE -gt 0 ]]; then
            SUPER_SIZE=$LP_SUPER_SIZE
            log "super_size from the base super.img: $SUPER_SIZE"
        elif [[ -n ${PAYLOAD_DYN_GROUPS:-} ]]; then
            # Xiaomi VAB: group qti_dynamic_partitions = super - 4 MiB
            local g0=${PAYLOAD_DYN_GROUPS%% *}
            SUPER_SIZE=$(( ${g0##*:} + 4194304 ))
            warn "super_size derived from the payload (group ${g0##*:} + 4 MiB) = $SUPER_SIZE. The installer aborts the flash if it does not match the phone super partition."
        else
            die "SUPER_SIZE=auto but the size cannot be read from the base. Set super_size manually: adb shell su -c 'blockdev --getsize64 /dev/block/by-name/super'"
        fi
    fi
    [[ $SUPER_SIZE =~ ^[0-9]+$ ]] || die "super_size must be a byte count, not '$SUPER_SIZE'"

    if [[ -n ${LP_GROUPS:-} ]]; then
        SUPER_GROUP=${LP_GROUPS%% *}; SUPER_GROUP=${SUPER_GROUP%:*}; SUPER_GROUP=${SUPER_GROUP%_a}
    elif [[ -n ${PAYLOAD_DYN_GROUPS:-} ]]; then
        SUPER_GROUP=${PAYLOAD_DYN_GROUPS%% *}; SUPER_GROUP=${SUPER_GROUP%:*}
    else
        SUPER_GROUP=qti_dynamic_partitions
    fi
    # the super metadata is fully rewritten, so the group limit = super size - 4 MiB
    # (the base ROM's own group can be smaller, e.g. xiaomi.eu 8 GiB)
    SUPER_GMAX=$(( SUPER_SIZE - 4194304 ))

}

sum_images() { # total bytes of all images in OUT_IMG_TMP
    local t=0 f
    for f in "$OUT_IMG_TMP"/*.img; do [[ -f $f ]] && t=$(( t + $(stat -c%s "$f") )); done
    echo "$t"
}

# if it does not fit in super: vendor/odm EXT4 are rebuilt as EROFS (smaller)
# only if FIT_FALLBACK_EROFS=true. If false, this function only reports and build_super fails.
fit_super() {
    local total p new="" sz cand=() root
    resolve_super
    total=$(sum_images)
    log "fit check: $(( total / 1048576 )) MB / $(( SUPER_GMAX / 1048576 )) MB"
    [[ $total -gt $SUPER_GMAX ]] || return 0
    if ! is_true "$FIT_FALLBACK_EROFS"; then
        warn "does not fit: short by $(( (total - SUPER_GMAX) / 1048576 )) MB (FIT_FALLBACK_EROFS=false, no automatic conversion to EROFS)"
        return 0
    fi
    # rebuild the largest EXT4 partitions as EROFS first, stop once it fits
    for p in $EXT4_PARTITIONS; do
        sz=$(stat -c%s "$OUT_IMG_TMP/$p.img" 2>/dev/null || echo 0)
        cand+=("$sz $p")
    done
    while read -r sz p; do
        [[ -n $p ]] || continue
        if [[ $total -le $SUPER_GMAX ]]; then new+="${new:+ }$p"; continue; fi
        case $p in vendor|odm|vendor_dlkm) root=$B_FS ;; *) root=$P_FS ;; esac
        if [[ -d $root/$p ]]; then
            warn "super does not fit: $p ($(( sz / 1048576 )) MB) rebuilt as EROFS (read-only, cannot be rw)"
            repack_erofs "$root" "$p" "$OUT_IMG_TMP/$p.img"
            total=$(sum_images)
        else
            new+="${new:+ }$p"
        fi
    done < <(printf '%s\n' "${cand[@]}" | sort -rn)
    EXT4_PARTITIONS=$new
    log "after EROFS fallback: $(( total / 1048576 )) MB / $(( SUPER_GMAX / 1048576 )) MB (still EXT4: ${EXT4_PARTITIONS:-none})"
}

build_super() {
    local parts=$1 out=$2 total=0 p img sz attr grp gmax meta slots args=()
    meta=${LP_METADATA_MAX:-65536}
    slots=3

    resolve_super
    grp=$SUPER_GROUP; gmax=$SUPER_GMAX
    log "super: size=$SUPER_SIZE group=${grp}_a/_b max=$gmax"
    args=(--metadata-size "$meta" --super-name super --metadata-slots "$slots"
          --device "super:$SUPER_SIZE"
          --group "${grp}_a:$gmax" --group "${grp}_b:$gmax")
    # Virtual A/B (marble: yes). Disabled only if the base is clearly not VAB.
    if [[ ${LP_VIRTUAL_AB:-${PAYLOAD_SNAPSHOT:-1}} != 0 ]]; then args+=(--virtual-ab); else warn "base is not Virtual A/B"; fi
    for p in $parts; do
        img="$OUT_IMG_TMP/$p.img"
        [[ -f $img ]] || continue
        sz=$(stat -c%s "$img")
        total=$(( total + sz ))
        attr="readonly"
        if in_list "$p" "$EXT4_PARTITIONS" && is_true "$RW_MOUNT"; then attr=none; fi
        printf '  %-14s %12d bytes  (%s)\n' "$p" "$sz" "$attr"
        args+=(--partition "${p}_a:$attr:$sz:${grp}_a" --image "${p}_a=$img"
               --partition "${p}_b:$attr:0:${grp}_b")
    done
    printf '  %-14s %12d / %d bytes (%d%%)\n' TOTAL "$total" "$gmax" $(( total * 100 / gmax ))
    printf '  %-14s %12d bytes (%d MB)\n' LEFT "$(( gmax - total ))" $(( (gmax - total) / 1048576 ))
    [[ $total -le $gmax ]] || die "partitions exceed super capacity ($(( total / 1048576 )) MB > $(( gmax / 1048576 )) MB, short by $(( (total - gmax) / 1048576 )) MB). Reduce EXT4_HEADROOM_MB / EXT4_MARGIN_PCT, add paths to the debloat input (see the '25 largest apps' list in stage 4), or reduce ext4_partitions."
    # our installer writes super with dd -> raw; the base installer (xiaomi.eu) uses sparse
    if [[ ${SUPER_SPARSE:-false} == true ]]; then args+=(--sparse); fi
    if ! lpmake "${args[@]}" --output "$out" >"$WORK/lpmake.log" 2>&1; then
        tail -n 30 "$WORK/lpmake.log" >&2; die "lpmake failed"
    fi
    ok "super.img created ($(du -h "$out" | cut -f1))"
}

# ------------------------------------------------------------------ boot custom
replace_boot() { # path of the base boot.img in the package
    local dst=$1 src magic ssz dsz hv
    # a relative repo path (prebuilts/boot/boot.img) is resolved against the repo root
    if [[ ! $BOOT_IMG =~ ^https?:// && ! -f $BOOT_IMG && -f $SCRIPT_DIR/../$BOOT_IMG ]]; then
        BOOT_IMG="$SCRIPT_DIR/../$BOOT_IMG"
    fi
    src=$(fetch "$BOOT_IMG" "$WORK/dl" boot_custom.img)
    magic=$(head -c 8 "$src" | od -An -c | tr -d ' ')
    [[ $magic == "ANDROID!" ]] || die "BOOT_IMG is not an Android boot image (first 8 bytes: $(head -c 8 "$src" | od -An -tx1 | tr -d '\n'))"
    ssz=$(stat -c%s "$src")
    if [[ -f $dst ]]; then
        dsz=$(stat -c%s "$dst")
        if [[ $ssz -gt $dsz ]]; then
            die "custom boot.img ($ssz bytes) is larger than the base boot.img ($dsz bytes = partition size)"
        fi
    fi
    hv=$(od -An -tu4 -j40 -N4 "$src" | tr -d ' ')
    if [[ -f $dst ]]; then boot_compat "$dst" "$src"; fi
    cp -f "$src" "$dst"
    ok "boot.img replaced: ${BOOT_IMG##*/} ($(( ssz / 1048576 )) MB, header v$hv)"
}

boot_ramdisk_size() { # boot.img -> ramdisk size (bytes) from the header
    local hv off
    hv=$(od -An -tu4 -j40 -N4 "$1" | tr -d ' ')
    if [[ $hv -ge 3 ]]; then off=12; else off=16; fi
    od -An -tu4 -j"$off" -N4 "$1" | tr -d ' '
}

boot_kver() { # boot.img -> "5.10.xxx-android12-9-..." (empty if unreadable)
    local d img
    img=$(realpath "$1")
    d=$(mktemp -d "$WORK/kv.XXXX")
    (cd "$d" && magiskboot unpack "$img" >/dev/null 2>&1) || true
    if [[ -f $d/kernel ]]; then
        strings -a "$d/kernel" | grep -m1 -oE 'Linux version [0-9]+\.[0-9]+\.[0-9]+[^ ]*' | sed 's/^Linux version //' || true
    fi
    rm -rf "$d"
}

# a custom boot.img must have a ramdisk (first-stage init, marble has no init_boot) and the
# same kernel major.minor as the base: the kernel modules in vendor_boot & vendor_dlkm were
# built for the base kernel. Mismatch -> modules fail to load / no init -> bootloop.
boot_compat() { # base.img custom.img
    local base=$1 new=$2 rb rn kb kn
    rb=$(boot_ramdisk_size "$base"); rn=$(boot_ramdisk_size "$new")
    if [[ ${rb:-0} -gt 0 && ${rn:-0} -eq 0 ]]; then
        die "custom boot.img has NO ramdisk (the base has ${rb} bytes). marble has no init_boot, so first-stage init lives in the boot ramdisk -> guaranteed bootloop. Use a full boot.img, not kernel-only"
    fi
    log "boot: base ramdisk ${rb:-?} bytes, custom ${rn:-?} bytes"
    kb=$(boot_kver "$base"); kn=$(boot_kver "$new")
    log "boot: base kernel   ${kb:-unreadable}"
    log "boot: custom kernel ${kn:-unreadable}"
    if [[ -n $kb && -n $kn ]]; then
        if [[ $(cut -d. -f1,2 <<< "$kb") != "$(cut -d. -f1,2 <<< "$kn")" ]]; then
            die "custom kernel version (${kn%%-*}) is a different series from the base (${kb%%-*}). Modules in vendor_boot/vendor_dlkm will not load -> bootloop"
        fi
        if [[ ${kb%%-*} != "${kn%%-*}" ]]; then
            log "boot: kernel sublevel differs (base ${kb%%-*}, custom ${kn%%-*}), GKI vendor modules still load. If the screen/touch is dead, check dmesg for 'disagrees about version'"
        fi
    else
        warn "kernel version unreadable from one of the boot.img files, kernel compatibility not checked"
    fi
}

# ------------------------------------------------------------------ installer base (xiaomi.eu)
installer_mode() { # -> base | ours | baso4x
    case $INSTALLER in
        base) [[ -d $WORK/base_META-INF ]] || die "INSTALLER=base but the base ROM has no META-INF"; echo base ;;
        ours) echo ours ;;
        baso4x) echo baso4x ;;
        auto) if [[ -d $WORK/base_META-INF ]]; then echo base; else echo ours; fi ;;
        *) die "INSTALLER must be auto, base, ours or baso4x, not '$INSTALLER'" ;;
    esac
}

# match the super layout to the base ROM: images/super.img.0..N (sparse) / super.img / .zst
match_super_layout() { # pkg
    local pkg=$1 sup="$1/images/super.img" first n prefix f
    [[ -n ${SUPER_LAYOUT:-} ]] || { warn "base super layout unknown, single sparse super.img"; return 0; }
    read -r -a SL <<< "$SUPER_LAYOUT"
    first=${SL[0]}; n=${#SL[@]}
    log "base super layout: ${SUPER_LAYOUT}"
    if [[ $n -gt 1 && $first =~ ^(.+)\.0$ ]]; then
        prefix=${BASH_REMATCH[1]}
        for f in "${SL[@]}"; do
            [[ $f == "$prefix".* ]] || die "unknown base super layout: $SUPER_LAYOUT"
        done
        mkdir -p "$pkg/$(dirname "$prefix")"
        python3 "$SCRIPT_DIR/sparse_split.py" "$sup" "$pkg/$prefix" "$n" >/dev/null
        rm -f "$sup"
        ok "super split into $n sparse pieces: $prefix.0 .. $prefix.$((n - 1))"
    elif [[ $n -eq 1 && ${SUPER_LAYOUT_MAGIC:-} == 28b52ffd ]]; then
        mkdir -p "$pkg/$(dirname "$first")"
        zstd -q -T0 -"${ZSTD_LEVEL:-3}" --rm "$sup" -o "$pkg/$first"
        ok "super compressed with zstd: $first"
    elif [[ $n -eq 1 ]]; then
        if [[ $first != images/super.img ]]; then mkdir -p "$pkg/$(dirname "$first")"; mv -f "$sup" "$pkg/$first"; fi
        ok "single sparse super: $first"
    fi
}

# the base installer writes super from the super.img.0..N pieces (sparse). Replaced with a single line:
# raw images/super.img via package_extract_file (streams straight to the block, no unsparse).
installer_single_super() { # pkg
    local us="$1/META-INF/com/google/android/updater-script" res
    [[ -f $us ]] || die "SUPER_SINGLE: base updater-script missing"
    res=$(python3 - "$us" <<'PY'
import re, sys
p = sys.argv[1]
lines = open(p, encoding="utf-8").read().split("\n")
pat = re.compile(r'^\s*package_(?:unsparse|extract)_file\(\s*"images/super\.img(?:\.\d+)?"\s*,\s*"([^"]+)"\s*\)\s*;\s*$')
out, n = [], 0
for line in lines:
    m = pat.match(line)
    if m:
        n += 1
        if n == 1:
            # package_extract_file returns "t" on success and "" on failure.
            # Without an ifelse/abort wrapper, the base installer keeps going and
            # reports success even though super was only partially written (broken ZIP).
            out.append(
                'ifelse(\n'
                '    package_extract_file("images/super.img", "%s"),\n'
                '    ui_print("- super.img written"),\n'
                '    abort("super.img write failed: ZIP damaged/corrupt, download again")\n'
                ');' % m.group(1)
            )
        continue
    out.append(line)
left = [l for l in out if re.search(r'super\.img\.\d', l) and not l.lstrip().startswith(("#", "ui_print"))]
if n == 0 or left:
    print("ERR %d %s" % (n, " | ".join(left)[:300]))
    sys.exit(0)
open(p, "w", encoding="utf-8").write("\n".join(out))
print("OK %d" % n)
PY
)
    case $res in
        OK*) ok "installer: ${res#OK } super.img.N flash lines -> 1 images/super.img line (raw, package_extract_file, failure = abort)" ;;
        *)   die "SUPER_SINGLE: super flash lines in the base updater-script not recognized (${res#ERR }). Set SUPER_SINGLE=false" ;;
    esac
}

# remove the recovery.img flash commands from the base installer (the phone recovery is kept)
strip_recovery_refs() { # pkg
    local pkg=$1 f changed
    for f in "$pkg/META-INF/com/google/android/updater-script" "$pkg/META-INF/com/google/android/update-binary"; do
        [[ -f $f ]] || continue
        grep -q 'recovery\.img' "$f" 2>/dev/null || continue
        if ! grep -Iq . "$f"; then
            die "$(basename "$f") (binary) references recovery.img and cannot be edited. Set RECOVERY_IMG or use INSTALLER=ours"
        fi
        changed=$(python3 - "$f" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p, encoding="utf-8", errors="surrogateescape").read()
edify = not s.startswith("#!")
n = 0
if edify:
    # package_extract_file("...recovery.img", "...") -> ui_print (the expression stays valid inside ifelse).
    # Edify is processed as a whole; an unrecognized form (e.g. a variable argument)
    # makes the build fail with a clear message instead of producing a broken updater-script.
    s, k = re.subn(r'package_extract_file\(\s*"[^"]*recovery\.img"\s*,\s*"[^"]*"\s*\)',
                   'ui_print("- recovery skipped (phone recovery kept)")', s)
    n += k
    if "recovery.img" in s:
        print("ERR %d" % n)
        sys.exit(0)
else:
    # shell script: lines using recovery.img -> no-op
    out = []
    for line in s.split("\n"):
        if "recovery.img" in line and "ui_print(" not in line:
            out.append(": # recovery.img skipped (phone recovery kept)")
            n += 1
        else:
            out.append(line)
    s = "\n".join(out)
open(p, "w", encoding="utf-8", errors="surrogateescape").write(s)
print(n)
PY
)
        case $changed in
            ERR*) die "$(basename "$f") still references recovery.img in a form that cannot be edited safely (not package_extract_file with two strings). Set RECOVERY_IMG or use INSTALLER=ours" ;;
        esac
        ok "installer: $changed recovery.img flash commands removed from $(basename "$f")"
    done
}

# drop recovery.img from the package when RECOVERY_IMG is empty (keep phone recovery)
drop_recovery_when_unset() { # pkg
    local pkg=$1
    if [[ -z $RECOVERY_IMG ]]; then
        rm -f "$pkg/images/recovery.img"
        log "recovery.img not included (the phone recovery is not overwritten)"
    fi
}

# guarantee: META-INF only flashes and clears the standard app/dalvik cache dirs.
# Any other format / wipe / data / internal-storage wipe and bootloader lock/unlock
# command is neutralized; only the exact safe cache cleanup line is allowed.
# The build fails if any unsafe commands remain.
installer_no_wipe() { # pkg
    local pkg=$1 res fixed left line
    python3 "$SCRIPT_DIR/installer_sanitize.py" "$pkg/META-INF" > "$WORK/installer_sanitize.log"
    while IFS= read -r line; do
        case $line in RESULT*) ;; *) printf '    %s\n' "$line" ;; esac
    done < "$WORK/installer_sanitize.log"
    res=$(sed -n 's/^RESULT //p' "$WORK/installer_sanitize.log" | tail -n1)
    fixed=${res%% *}; left=${res##* }
    if [[ ! ${fixed:-x} =~ ^[0-9]+$ || ! ${left:-x} =~ ^[0-9]+$ ]]; then die "installer: safety check failed to run"; fi
    if (( left > 0 )); then die "installer: $left unsafe data-wipe/format/bootloader-lock commands remain in META-INF (see LEFT above)"; fi
    if (( fixed > 0 )); then
        ok "installer: $fixed unsafe data-wipe/format/bootloader-lock commands neutralized -> the zip only flashes and clears app/dalvik cache, data and bootloader untouched"
    else
        ok "installer: no unsafe data-wipe/format/bootloader-lock commands -> the zip only flashes and clears app/dalvik cache, data and bootloader untouched"
    fi
}

# rom_zip_name <port_version> <date stamp>: output zip / artifact name.
# The optional ROM_VERSION (workflow input rom_version) is appended as -<version>.
rom_zip_name() {
    local ver=${ROM_VERSION:-}
    if [[ -n $ver ]]; then
        if [[ ! $ver =~ ^[A-Za-z0-9._-]+$ || $ver == *..* ]]; then
            die "ROM_VERSION '$ver' is not filename-safe (use letters, digits, . _ - only)"
        fi
    fi
    printf 'HyperYDOS%s_%s_%s_port_%s\n' "${ver:+-$ver}" "$1" "$TARGET_DEVICE" "$2"
}

# use the base ROM META-INF as-is, then check every file the installer references is in the package
# installer_branding <pkg> <version>: "by $ROM_AUTHOR" banner at the start & end of the updater-script (edify ui_print)
installer_branding() {
    local us="$1/META-INF/com/google/android/updater-script" who=${ROM_AUTHOR//[\"\\]/} ver=${2//[\"\\]/} tmp
    [[ -n $who ]] || return 0
    if [[ ! -f $us ]] || ! grep -qE 'package_(extract|unsparse)_file' "$us"; then
        log "installer: no edify updater-script, banner '$who' skipped"; return 0
    fi
    tmp="$us.new"
    {
        printf 'ui_print(" ");\nui_print("==========================================");\n'
        printf 'ui_print(" HyperYDOS %s port for %s");\nui_print(" by %s");\n' "$ver" "$TARGET_DEVICE" "$who"
        printf 'ui_print("==========================================");\nui_print(" ");\n'
        cat "$us"
        printf '\nui_print(" ");\nui_print("- Done. HyperYDOS port by %s");\n' "$who"
    } > "$tmp"
    mv -f "$tmp" "$us"
    ok "installer: banner 'by $who' added to the updater-script"
}

apply_base_installer() { # pkg
    local pkg=$1 ref missing="" unref="" f n=0
    local us="$pkg/META-INF/com/google/android/updater-script" ub="$pkg/META-INF/com/google/android/update-binary"
    log "installer: META-INF from the base ROM ($( { file -b "$ub" 2>/dev/null || echo "?"; } | cut -c1-60))"
    if [[ -f $us ]] && grep -qiE 'sha1_check|sha256|apply_patch|block_image_verify' "$us"; then
        warn "the base updater-script checks hashes/patches - modified files (super, boot, vbmeta) may be rejected by the installer"
    fi
    if [[ -f $us ]]; then
        local other
        other=$(grep -nvE '^[[:space:]]*(#|$)|^[[:space:]]*\)[[:space:]]*;?[[:space:]]*$|package_extract_file|ui_print|show_progress|set_progress|ifelse|abort' "$us" || true)
        if [[ -n $other ]]; then
            log "installer: commands other than image flashing:"
            while IFS= read -r f; do printf '    %s\n' "$f"; done <<< "$other"
        fi
    fi
    # referenced files (updater-script text + strings in update-binary)
    ref=$( { [[ -f $us ]] && cat "$us"; strings -n 6 "$ub" 2>/dev/null; } \
        | grep -oE '(images|firmware-update)/[A-Za-z0-9_.+-]+' | sort -u || true)
    # SUPER_SINGLE: super.img.N pieces that only appear as strings in the update-binary are ignored
    if is_true "$SUPER_SINGLE" && grep -qE '^images/super\.img\.[0-9]+$' <<< "$ref"; then
        if [[ -f $us ]] && grep -qE 'super\.img\.[0-9]' "$us"; then die "SUPER_SINGLE: updater-script still references super.img.N"; fi
        warn "installer: update-binary contains the name super.img.N (not from the updater-script), ignored because SUPER_SINGLE=true"
        ref=$(grep -vE '^images/super\.img\.[0-9]+$' <<< "$ref" || true)
    fi
    for f in $ref; do
        n=$((n + 1))
        if [[ ! -e $pkg/$f ]]; then
            # the file exists in another folder -> move it to the referenced path
            if [[ -e $pkg/images/${f##*/} ]]; then
                mkdir -p "$pkg/$(dirname "$f")"; mv -f "$pkg/images/${f##*/}" "$pkg/$f"
            else
                missing+=" $f"
            fi
        fi
    done
    for f in "$pkg"/images/*; do
        [[ -e $f ]] || continue
        if ! grep -qx "images/${f##*/}" <<< "$ref"; then unref+=" ${f##*/}"; fi
    done
    log "installer references $n files"
    if [[ -n $unref ]]; then log "  not referenced by the installer (not flashed):$unref"; fi
    if [[ -n $missing ]]; then
        die "the base installer references files missing from the package:$missing"
    fi
    ok "base installer: all referenced files present"
}

# ------------------------------------------------------------------ recovery zip
# write_recovery_pkg <pkg_dir> <port_ver> [style]
#   baso4x zip: META-INF/com/google/android/update-binary (no updater-script),
#               images/*.img, root super.img.zst (zst) + bin/zstd
#   ours zip:   META-INF/com/google/android/{update-binary,updater-script},
#               images/*.img (+ images/super.img or images/super.img.zst),
#               META-INF/zstd (zst mode)
write_recovery_pkg() {
    local dir=$1 ver=$2 style=${3:-${INSTALLER:-ours}} f p
    local ab=() nonab="cust rescue persist" late="boot init_boot vendor_boot dtbo recovery vbmeta_system vbmeta" ub tmpl
    [[ $style == baso4x || $style == ours ]] || die "write_recovery_pkg: unknown installer style '$style'"
    for f in "$dir"/images/*.img; do
        p=$(basename "$f" .img)
        # shellcheck disable=SC2086  # in_list word-splits its list arguments
        if [[ $p == super ]] || in_list "$p" $late $nonab; then continue; fi
        ab+=("$p")
    done
    for p in $late; do
        if [[ -f $dir/images/$p.img ]]; then ab+=("$p"); fi
    done
    local nonab_found=""
    for p in $nonab; do
        if [[ -f $dir/images/$p.img ]]; then nonab_found+="${nonab_found:+ }$p"; fi
    done

    local flash_rec=false
    if [[ -n $RECOVERY_IMG ]]; then flash_rec=true; fi

    if [[ $style == baso4x ]]; then
        if [[ $RECOVERY_SUPER == zst ]]; then
            if [[ ! -f $dir/super.img.zst && -f $dir/images/super.img.zst ]]; then
                mv -f "$dir/images/super.img.zst" "$dir/super.img.zst"
            fi
            [[ -f $dir/super.img.zst ]] || die "baso4x zst installer requires super.img.zst at the zip root"
        else
            [[ -f $dir/images/super.img ]] || die "baso4x raw installer requires images/super.img"
        fi
    fi

    mkdir -p "$dir/META-INF/com/google/android"
    ub="$dir/META-INF/com/google/android/update-binary"
    if [[ $style == baso4x ]]; then
        tmpl="$SCRIPT_DIR/update-binary-baso4x.in"
        rm -f "$dir/META-INF/com/google/android/updater-script"
    else
        tmpl="$SCRIPT_DIR/update-binary.in"
    fi
    local author=${ROM_AUTHOR:-Yudharn}
    author=${author//[\"|\\]/}
    sed -e "s|@TARGET_DEVICE@|$TARGET_DEVICE|g" \
        -e "s|@PORT_VERSION@|$ver|g" \
        -e "s|@ANTI_VER@|${ANTI_VER:-}|g" \
        -e "s|@SUPER_FORMAT@|$RECOVERY_SUPER|g" \
        -e "s|@SUPER_BYTES@|$SUPER_SIZE|g" \
        -e "s|@FLASH_RECOVERY@|$flash_rec|g" \
        -e "s|@AB_IMAGES@|${ab[*]}|g" \
        -e "s|@NONAB_IMAGES@|$nonab_found|g" \
        -e "s|@ROM_AUTHOR@|$author|g" \
        "$tmpl" > "$ub"
    if grep -q '@[A-Z_]*@' "$ub"; then die "update-binary placeholder not filled in"; fi
    chmod 0755 "$ub"
    if [[ $style == ours ]]; then
        echo '# dummy - installation is handled by update-binary (shell)' \
            > "$dir/META-INF/com/google/android/updater-script"
    fi

    if [[ $RECOVERY_SUPER == zst ]]; then
        [[ -f $TOOLS_DIR/bin/flash/zstd ]] || die "zstd arm64 (bin/flash/zstd) missing from the toolkit"
        if [[ $style == baso4x ]]; then
            mkdir -p "$dir/bin"
            cp "$TOOLS_DIR/bin/flash/zstd" "$dir/bin/zstd"
            chmod 0755 "$dir/bin/zstd"
        else
            cp "$TOOLS_DIR/bin/flash/zstd" "$dir/META-INF/zstd"
            chmod 0755 "$dir/META-INF/zstd"
        fi
    fi
    log "installer: $style"
    log "slot A+B : ${ab[*]}"
    log "non-AB   : ${nonab_found:-(none)}"
    log "recovery : $( [[ $flash_rec == true ]] && echo "replaced (RECOVERY_IMG)" || echo "not flashed (phone recovery kept)")"
}

# ================================================================== MAIN
main() {
    [[ $RECOVERY_SUPER == raw || $RECOVERY_SUPER == zst ]] || die "RECOVERY_SUPER must be raw or zst"
    need curl python3 unzip zip zstd tar gettype extract.erofs mkfs.erofs mke2fs e2fsdroid \
         resize2fs lpmake simg2img magiskboot payload-dumper-go
    rm -rf "$WORK" "$OUT"
    mkdir -p "$WORK/dl" "$OUT"
    WORK=$(readlink -f "$WORK"); OUT=$(readlink -f "$OUT")
    : > "$WORK/base.env"
    kernel66_resolve
    build_fstab_flags

    B_IMG="$WORK/base/images"; P_IMG="$WORK/port/images"
    B_FS="$WORK/base/fs";      P_FS="$WORK/port/fs"
    OUT_IMG_TMP="$WORK/super_parts"
    mkdir -p "$OUT_IMG_TMP"

    # base partitions extracted then rebuilt: vendor & odm always (patched),
    # vendor_dlkm if EXT4 is requested or when kernel66 overlays its 6.6 modules
    BASE_REBUILD="vendor odm"
    if in_list vendor_dlkm "$EXT4_PARTITIONS" || is_true "${KERNEL66_ON:-false}"; then BASE_REBUILD+=" vendor_dlkm"; fi
    for p in $EXT4_PARTITIONS; do
        if ! in_list "$p" "$PORT_PARTITIONS $BASE_REBUILD"; then
            die "ext4_partitions: '$p' unknown. Choices: $PORT_PARTITIONS $BASE_REBUILD"
        fi
    done

    # ---------------- 1. BASE
    group_start "0/7 Check inputs & URLs"
    if [[ $SUPER_SIZE != auto ]]; then
        [[ $SUPER_SIZE =~ ^[0-9]+$ ]] || die "super_size must be a byte count or 'auto', not '$SUPER_SIZE'"
        if [[ $(( SUPER_SIZE % 4096 )) -ne 0 ]]; then
            die "super_size $SUPER_SIZE is not a multiple of 4096. Use 'auto', or the exact number from: adb shell su -c 'blockdev --getsize64 /dev/block/by-name/super'"
        fi
    fi
    # marble 5.10 kernel: the EROFS driver can only read LZ4 (lz4 & lz4hc produce the same format).
    # lzma needs kernel 5.16+, deflate 6.6+, zstd 6.10+ -> partition fails to mount -> bootloop
    case ${EROFS_COMP%%,*} in
        lz4|lz4hc) ;;
        *) die "EROFS_COMP '${EROFS_COMP}' cannot be read by the marble 5.10 kernel (partition fails to mount = bootloop). Use lz4hc or lz4" ;;
    esac
    [[ $EXT4_MARGIN_PCT =~ ^[0-9]+$ && $EXT4_MARGIN_PCT -ge 100 ]] || die "EXT4_MARGIN_PCT must be a number >= 100, not '$EXT4_MARGIN_PCT'"
    [[ $EXT4_RETRY_PCT =~ ^[0-9]+$ && $EXT4_RETRY_PCT -gt 100 ]] || die "EXT4_RETRY_PCT must be a number > 100, not '$EXT4_RETRY_PCT'"
    [[ $EXT4_HEADROOM_MB =~ ^[0-9]+$ ]] || die "EXT4_HEADROOM_MB must be a number (MB), not '$EXT4_HEADROOM_MB'"
    # mi_ext must come from the donor too. If it is left out, the base mi_ext is kept
    # as-is and, on a cross-version port, it shadows the ported product at runtime
    # (stale priv-apps, 0-byte APK stubs, overlayfs mounts pointing at base files).
    if ! in_list mi_ext "$PORT_PARTITIONS"; then
        warn "mi_ext is not in PORT_PARTITIONS -> the base mi_ext is kept as-is. On a donor with a different Android version this shadows the ported product (stale apps, overlayfs mounts). Add mi_ext to PORT_PARTITIONS unless the donor really has no mi_ext"
    fi
    check_url BASE_ROM "$BASE_ROM"
    check_url PORT_ROM "$PORT_ROM"
    if [[ -n $RECOVERY_IMG ]]; then check_url RECOVERY_IMG "$RECOVERY_IMG"; fi
    if [[ -n $BOOT_IMG ]]; then check_url BOOT_IMG "$BOOT_IMG"; fi
    if [[ -n $GBOARD_APK ]]; then check_url GBOARD_APK "$GBOARD_APK"; fi
    if [[ -n ${CHROME_APK:-} ]]; then check_url CHROME_APK "$CHROME_APK"; fi
    apps_check_urls   # default YouTube/YouTube Music + GALLERY_APK / MEDIAEDITOR_APK / CAMERA_APK (GALLERY_OS4_APK is resolved later)
    group_end

    group_start "1/7 Base ROM ($TARGET_DEVICE)"
    local base_file port_file
    base_file=$(fetch "$BASE_ROM" "$WORK/dl" base_rom)
    unpack_rom "$base_file" "$B_IMG" base all
    load_base_env
    anti_rollback_check
    ls -la "$B_IMG"; dfree
    group_end

    local logical p
    if [[ -n ${LP_PARTITIONS:-} ]]; then
        logical=$(for p in $LP_PARTITIONS; do p=${p%_a}; echo "${p%_b}"; done | awk '!s[$0]++' | tr '\n' ' ')
    elif [[ -n ${PAYLOAD_DYN_PARTITIONS:-} ]]; then
        logical=$PAYLOAD_DYN_PARTITIONS
    else
        logical="system system_ext product vendor odm mi_ext vendor_dlkm system_dlkm odm_dlkm"
    fi
    log "base logical partitions: $logical"
    # without vendor/odm from the base the ROM cannot boot -> stop here
    for p in vendor odm; do
        if [[ ! -f $B_IMG/$p.img ]]; then
            die "the base ROM did not produce $p.img (super not found/unreadable). Use the xiaomi.eu marble recovery zip, a fastboot .tgz ROM, or an OTA zip (payload.bin). See the 'ROM contents' list above."
        fi
    done
    if { in_list vendor_dlkm "$EXT4_PARTITIONS" || is_true "${KERNEL66_ON:-false}"; } && [[ ! -f $B_IMG/vendor_dlkm.img ]]; then
        die "the base ROM has no vendor_dlkm.img (required by EXT4_PARTITIONS or kernel66)"
    fi
    # reject unknown installer mode early, and check INSTALLER=base's META-INF now,
    # not after a 20 minute build
    case $INSTALLER in
        auto|base|ours|baso4x) ;;
        *) die "INSTALLER must be auto, base, ours or baso4x, not '$INSTALLER'" ;;
    esac
    if [[ $INSTALLER == base && ! -d $WORK/base_META-INF ]]; then
        die "INSTALLER=base but the base ROM has no META-INF (fastboot .tgz / OTA payload has no recovery installer). Use the xiaomi.eu marble zip, or set INSTALLER: baso4x or ours in the workflow"
    fi

    # ---------------- 2. PORT
    group_start "2/7 Port ROM (donor)"
    port_file=$(fetch "$PORT_ROM" "$WORK/dl" port_rom)
    local port_unpack
    port_unpack=$(donor_unpack_partitions)
    if [[ $port_unpack != "${PORT_PARTITIONS// /,}" ]]; then
        log "also unpacking the donor vendor/odm images for the hw-codec variant scan"
    fi
    unpack_rom "$port_file" "$P_IMG" port "$port_unpack"
    for p in $PORT_PARTITIONS; do
        if [[ ! -f $P_IMG/$p.img ]]; then
            if [[ $p == mi_ext ]]; then
                warn "the donor has no mi_ext.img -> the base mi_ext is used as-is; if the base and the donor differ in Android version this shadows the ported product (see issue #2)"
            else
                warn "port has no $p.img, using the base one"
            fi
        fi
    done
    ls -la "$P_IMG"; dfree
    group_end

    # ---------------- 3. EXTRACT
    group_start "3/7 Extract filesystems"
    for p in $BASE_REBUILD product; do
        [[ -f $B_IMG/$p.img ]] || continue
        log "extract base $p"; extract_img "$B_IMG/$p.img" "$B_FS"
    done
    for p in $BASE_REBUILD; do rm -f "$B_IMG/$p.img"; done   # rebuilt
    for p in $PORT_PARTITIONS; do
        [[ -f $P_IMG/$p.img ]] || continue
        log "extract port $p"; extract_img "$P_IMG/$p.img" "$P_FS"; rm -f "$P_IMG/$p.img"
    done
    if is_true "${KERNEL66_ON:-false}"; then
        kernel66_replace_images
        kernel66_apply
    fi
    dfree
    group_end

    # ---------------- 4. PATCH
    group_start "4/7 Patch"
    local donor base_dev port_ver
    base_dev=$(get_prop "$B_FS/vendor/build.prop" ro.product.vendor.device)
    [[ -n $base_dev ]] || base_dev=$TARGET_DEVICE
    [[ $base_dev == "$TARGET_DEVICE" ]] || warn "base vendor device=$base_dev, not $TARGET_DEVICE - check BASE_ROM!"
    donor=$(detect_donor)
    port_ver=$(get_prop "$P_FS/mi_ext/etc/build.prop" ro.mi.os.version.incremental)
    [[ -n $port_ver ]] || port_ver=$(get_prop "$P_FS/product/etc/build.prop" ro.mi.os.version.incremental)
    [[ -n $port_ver ]] || port_ver=$(get_prop "$P_FS/system/system/build.prop" ro.build.version.incremental)
    [[ -n $port_ver ]] || port_ver=unknown
    log "donor=$donor  base=$base_dev  port version=$port_ver"

    # compatibility: sepolicy mapping & VINTF
    local sver
    sver=""
    if [[ -f $B_FS/vendor/etc/selinux/plat_sepolicy_vers.txt ]]; then
        sver=$(tr -d '[:space:]' < "$B_FS/vendor/etc/selinux/plat_sepolicy_vers.txt")
    fi
    if [[ -n $sver ]]; then
        if [[ -f $P_FS/system/system/etc/selinux/mapping/$sver.cil ]]; then ok "sepolicy mapping $sver.cil present"
        else warn "donor system has NO selinux/mapping/$sver.cil -> very likely a bootloop"; fi
        # system_ext/product with their own sepolicy are also loaded by init with the vendor version mapping
        local sp
        for sp in system_ext product; do
            ls "$P_FS/$sp/etc/selinux/"*_sepolicy.cil >/dev/null 2>&1 || continue
            if [[ -f $P_FS/$sp/etc/selinux/mapping/$sver.cil ]]; then ok "sepolicy mapping $sp/$sver.cil present"
            else warn "$sp in the donor has sepolicy but no mapping/$sver.cil -> if a vendor type references a $sp type, sepolicy fails to compile (bootloop to recovery)"; fi
        done
    fi
    check_vintf
    if is_true "$VNDK_COMPAT"; then vndk_compat; fi
    vintf_device_check
    if is_true "$LINKER_CHECK"; then linker_check; fi
    arch64_fix   # 64-bit-only donor on top of a 64-32 vendor (ARCH64_FIX=auto: only runs if the donor has no 32-bit libs)

    DEBLOAT_KEEP=$(debloat_keep)
    if is_true "$PROP_MERGE"; then merge_device_props; fi
    patch_props "$donor" "$base_dev"
    fod_prop_cleanup  # BaSO4X: drop donor FOD props, marble vendor fingerprint settings win
    sync_security_patch  # vendor security patch date = the donor system one
    props_effective
    iorapd_fix    # A17 donor: persist.sys.stability.PrereadEnable=false (no /dev/iorap_dev on 5.10)
    kernel_note   # A17 donor: epoll_pwait2 is provided by the 6.6 kernel, or needs BOOT_IMG on 5.10
    apk_stub_note    # 0-byte APK placeholders (PackageManager logs 'Failed to parse')
    if is_true "$OVERLAY_FIX"; then fix_overlays "$donor" "$base_dev"; fi
    report_app_sizes
    gms_from_base   # donor without GMS/Play Store -> copy from the base product (GMS_FROM_BASE=auto|true|false)
    patch_port_resources
    apply_device_files
    patch_base_overlays  # BaSO4X: eye-care integer=4 + credential provider -> com.miui.passwords when installed
    vibrator_bridge_fix  # label devices/marble/vendor vibrator bridge + add its vendor CIL rule (issue #4)
    ir_bridge_fix  # label devices/marble/vendor IR AIDL service (issue #1)
    micharge_bridge_fix  # label devices/marble/vendor AIDL IMiCharge bridge
    marble_tweaks_fix  # label devices/marble/vendor runtime tweaks + marble_tweaks SELinux domain
    gpu_driver_fix  # label the Adreno GPU driver files (BaSO4X method)
    vendor_lib_fix  # label bundled vendor libs (libvideoservice*.so) copied by apply_device_files
    nits_unlock_fix  # 1000NitsUnlock marble panel XMLs + labels
    qspm_fix       # A17 gmscore_app -> vendor_hal_qspmhal_client (Adreno profiles via HIDL QSPM)
    cust_feature_resolve_fix  # A17 donor: allow app domains to find HyperOSCustFeatureResolve
    gpu_stability_fix  # KGSL preemption off + Vulkan property rule (optional 120 Hz frame-limit props)
    marble_parity_fix  # BaSO4X parity: keep MGLRU, drop swapon_all, TurboSched rules + sepolicy hash
    hw_codec_fix  # HWCodecFix v1.7: patch vendor codec XMLs + create the requested variant XML(s)
    bluetooth_audio_fix  # BT Audio AIDL bridge + LHDC v5 (needs NDK, Rust, 7z)
    ac4_compat_fix  # Dolby AC-4 OMX compatibility (needs NDK)
    # The donor vendor/odm images were only a source for hw_codec_fix; the port
    # keeps the base vendor/odm partitions, so drop the temporary donor images.
    if ! in_list vendor "$PORT_PARTITIONS"; then rm -f "$P_IMG/vendor.img"; fi
    if ! in_list odm "$PORT_PARTITIONS"; then rm -f "$P_IMG/odm.img"; fi
    vendor_hal_note  # A17 donor + vendor HALs: report what is still missing (after devices/)
    apps_from_url      # default YouTube/YouTube Music + Gallery/Editor/Camera from URLs (APPS_FROM_URL), overrides debloat, devices/ and the base
    systemui_plugin_install  # default HyperOS 3/4 MIUISystemUIPlugin from prebuilts (no option), replaces the donor plugin
    framework_sigpatch_install  # build-time APK signature bypass patch (framework.jar, services.jar, miui-services.jar)
    powerkeeper_fps_fix  # PowerKeeper FPS/refresh caps removed (FPS Limitations Patcher v4.0, PowerKeeper part)
    default_apps_install  # default system APKs: launcher (HyperOS 3/4), Security Center, Theme Manager, Package Installer, AppVault
    lunaris_dolby_install  # optional (LUNARIS_DOLBY=off|true, default off): Lunaris Dolby Atmos from CraftyOS
    browser_fallback   # after debloat: ROM without a browser -> install Chrome (BROWSER_FALLBACK=auto|true|false)
    drop_broken_google_overlays   # GMS static overlays whose package the donor does not ship (issue #2)
    drop_autoinstall_packages     # remove Play Auto Install (PAI/VPA) stubs/configs: no post-setup app installs
    shared_lib_fix # A17 strict multiArch check: workers lose their shared libraries (issue #2)
    fix_aod_overlay
    fix_miui_idmap_policy  # A17: libmiui_runtime idmap policy + force re-sign MIUI overlays (WebView/GMS)
    fix_provision_pai_overlay  # static RRO on com.android.provision: no Play final hold / PAI-VPA installs
    fix_rro_signatures  # Android 16+ rejects v1-only/unsigned static overlays (issue #5)
    millet_fix
    unlock_device_features
    material_props     # HyperOS 4 "Advanced textures" / "Visual style" (issue #5)
    disable_setupwizard_pai  # hide Play "More apps" (VPA/PAI) screen during Google SetupWizard
    extra_props        # optional extra prop tweaks (issue #9, EXTRA_PROPS=off|true, default off)
    hide_ai_key        # marble has no AI key: hide the donor Settings entry (issue #6)
    drop_rear_screen   # marble has no second display: drop the donor rear-screen app (issue #7)
    cellbroadcast_from_base  # donor without the cell broadcast receiver -> take the base one (issue #8)
    files_from_base
    remove_updater
    if donor_is_eu; then eu_fixes; fi
    rom_branding   # "by xiaomi.eu" in About phone -> "by $ROM_AUTHOR" (empty ROM_AUTHOR = disabled)
    ydos_branding  # always on: About phone logo "HyperYDOS"
    launcher_home_fix # base POCO brand vs donor launcher: Recents/overview (issue #2)
    rm -rf "${B_FS:?}/product" "$B_FS/config/product_"*
    rm -f "$B_IMG/product.img"
    # the vendor fstab is only patched in 5/7 after fit_super: EXT4_PARTITIONS may
    # change (EROFS fallback), so the fstab must follow the final layout.
    patch_vbmeta
    group_end

    # ---------------- 5. REPACK
    group_start "5/7 Repack partitions"
    for p in $PORT_PARTITIONS; do
        [[ -d $P_FS/$p ]] || continue
        content_summary "$p"
        if in_list "$p" "$EXT4_PARTITIONS"; then
            log "repack port $p (ext4)"; repack_ext4 "$P_FS" "$p" "$OUT_IMG_TMP/$p.img" "$RW_MOUNT"
        else
            log "repack port $p (erofs)"; repack_erofs "$P_FS" "$p" "$OUT_IMG_TMP/$p.img"
            rm -rf "${P_FS:?}/$p"
        fi
    done
    for p in $BASE_REBUILD; do
        [[ -d $B_FS/$p ]] || continue
        if in_list "$p" "$EXT4_PARTITIONS"; then
            log "repack base $p (ext4, rw=$RW_MOUNT)"; repack_ext4 "$B_FS" "$p" "$OUT_IMG_TMP/$p.img" "$RW_MOUNT"
        else
            log "repack base $p (erofs)"; repack_erofs "$B_FS" "$p" "$OUT_IMG_TMP/$p.img"
        fi
    done
    # other base logical partitions used as-is (system_dlkm, odm_dlkm, vendor_dlkm if not EXT4, ...)
    for p in $logical; do
        [[ -f $OUT_IMG_TMP/$p.img ]] && continue
        if [[ -f $B_IMG/$p.img ]]; then mv "$B_IMG/$p.img" "$OUT_IMG_TMP/$p.img"; log "using base as-is: $p"; fi
    done
    for p in $logical; do rm -f "$B_IMG/$p.img"; done
    fit_super
    # FSTAB: patched AFTER fit_super so it follows the final layout. If super does not
    # fit, fit_super removes partitions from EXT4_PARTITIONS and rebuilds them
    # as EROFS; a fstab patched before that still points at ext4/rw and
    # makes the partition fail to mount (bootloop).
    build_fstab_flags
    patch_vendor_fstab
    patch_vendor_boot
    # the vendor.img above was built from the old (unpatched) fstab, so
    # rebuild it once with the final fstab. Format follows EXT4_PARTITIONS.
    if [[ -f $OUT_IMG_TMP/vendor.img && -d $B_FS/vendor ]]; then
        if in_list vendor "$EXT4_PARTITIONS"; then
            log "vendor: repack ext4 after the fstab patch"
            repack_ext4 "$B_FS" vendor "$OUT_IMG_TMP/vendor.img" "$RW_MOUNT"
        else
            log "vendor: repack erofs after the fstab patch"
            repack_erofs "$B_FS" vendor "$OUT_IMG_TMP/vendor.img"
        fi
    fi
    # EXT4 folders are kept until fit_super (they may be rebuilt as EROFS), then dropped
    for p in $PORT_PARTITIONS; do rm -rf "${P_FS:?}/$p"; done
    for p in $BASE_REBUILD; do rm -rf "${B_FS:?}/$p"; done
    ls -la "$OUT_IMG_TMP"; dfree
    group_end

    # ---------------- 6. SUPER
    group_start "6/7 Build super.img"
    local super_list
    # shellcheck disable=SC2086  # the list is intentionally split
    super_list=$(printf '%s\n' $logical $PORT_PARTITIONS | awk '!s[$0]++' | tr '\n' ' ')
    local pkg="$OUT/pkg" mode
    mkdir -p "$pkg/images"
    mode=$(installer_mode)
    log "installer: $mode"
    if [[ $mode == base ]] && ! is_true "$SUPER_SINGLE"; then SUPER_SPARSE=true; fi
    build_super "$super_list" "$pkg/images/super.img"
    rm -rf "$OUT_IMG_TMP"
    group_end

    # ---------------- 7. PACKAGE
    group_start "7/7 Flashable recovery package"
    for p in userdata cache metadata; do rm -f "$B_IMG/$p.img"; done
    mv "$B_IMG"/* "$pkg/images/" 2>/dev/null || true
    if [[ -n $RECOVERY_IMG ]]; then
        local rec
        rec=$(fetch "$RECOVERY_IMG" "$WORK/dl" recovery_custom.img)
        cp -f "$rec" "$pkg/images/recovery.img"
        ok "recovery.img replaced: $(basename "$RECOVERY_IMG")"
    fi
    if [[ -n $BOOT_IMG ]]; then replace_boot "$pkg/images/boot.img"; fi
    drop_recovery_when_unset "$pkg"
    if [[ $mode == base ]]; then
        if ! is_true "$SUPER_SINGLE"; then match_super_layout "$pkg"; fi
        rm -rf "$pkg/META-INF"; cp -a "$WORK/base_META-INF" "$pkg/META-INF"
        if is_true "$SUPER_SINGLE"; then installer_single_super "$pkg"; fi
        if [[ -z $RECOVERY_IMG ]]; then strip_recovery_refs "$pkg"; fi
        apply_base_installer "$pkg"
        installer_branding "$pkg" "$port_ver"
    else
        if [[ $RECOVERY_SUPER == zst ]]; then
            if [[ $mode == baso4x ]]; then
                log "compress super.img -> super.img.zst (zip root)"
                zstd -q -T0 -"${ZSTD_LEVEL:-3}" --rm "$pkg/images/super.img" -o "$pkg/super.img.zst"
            else
                log "compress super.img -> super.img.zst"
                zstd -q -T0 -"${ZSTD_LEVEL:-3}" --rm "$pkg/images/super.img" -o "$pkg/images/super.img.zst"
            fi
        fi
        write_recovery_pkg "$pkg" "$port_ver" "$mode"
    fi
    installer_no_wipe "$pkg"
    local stamp name
    stamp=$(date +%Y%m%d)
    name=$(rom_zip_name "$port_ver" "$stamp")
    {
        echo "device=$TARGET_DEVICE"; echo "donor=$donor"; echo "port_version=$port_ver"
        echo "port_partitions=$PORT_PARTITIONS"; echo "ext4_partitions=$EXT4_PARTITIONS"
        echo "disable_encryption=$DISABLE_ENCRYPTION"; echo "rw_mount=$RW_MOUNT"; echo "mount_rw=$MOUNT_RW"
        echo "disable_avb=$DISABLE_AVB"; echo "debug_adb=$DEBUG_ADB"
        echo "super_size=$SUPER_SIZE"; echo "super_format=$RECOVERY_SUPER"
        echo "boot_img=${BOOT_IMG:-base}"; echo "kernel66=$KERNEL66_ON"; echo "installer=$mode"
        echo "anti_ver=${ANTI_VER:-unknown}"; echo "build_date=$stamp"
    } > "$pkg/META-INF/port_info.txt"
    ls -la "$pkg/images"
    (cd "$pkg" && zip -q -r -"$ZIP_LEVEL" -n .zst "$OUT/$name.zip" .)
    rm -rf "$pkg"
    log "zip: checking the integrity of $name.zip (unzip -t)"
    if ! unzip -tq "$OUT/$name.zip" > "$WORK/unzip_test.log" 2>&1; then
        tail -n 30 "$WORK/unzip_test.log" >&2 || true
        die "build output zip is broken (unzip -t failed): $OUT/$name.zip"
    fi
    ok "zip: integrity OK"
    (cd "$OUT" && sha256sum "$name.zip" > "$name.zip.sha256")
    ok "DONE: $OUT/$name.zip ($(du -h "$OUT/$name.zip" | cut -f1))"
    if [[ -n ${GITHUB_OUTPUT:-} ]]; then
        { echo "zip=$OUT/$name.zip"; echo "name=$name"; echo "port_version=$port_ver"; echo "donor=$donor"; } >> "$GITHUB_OUTPUT"
    fi
    group_end
}

main "$@"
