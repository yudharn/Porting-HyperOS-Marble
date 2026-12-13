#!/usr/bin/env bash
# Regression test for the repack checks in port.sh:
#  - repack_erofs fails loudly when mkfs.erofs fails (partial image must not be used)
#  - repack_erofs fails when the image contains fewer files than the source folder
#  - a good image is packed with the same file count and logged
#  - verify_extract rejects an extraction that produced only empty files
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

# locate an mkfs.erofs/dump.erofs pair (CI installs erofs-utils, locally we may skip)
erofs_dir=""
candidates=()
[[ -n ${EROFS_TEST_DIR:-} ]] && candidates+=("$EROFS_TEST_DIR")
candidates+=("$repo/erofs-new" /tmp/erofs194 /tmp/erofs1810)
for d in "${candidates[@]}"; do
    if [[ -x $d/mkfs.erofs && -x $d/dump.erofs ]]; then erofs_dir=$d; break; fi
done
if [[ -z $erofs_dir ]] && command -v mkfs.erofs >/dev/null 2>&1 && command -v dump.erofs >/dev/null 2>&1; then
    erofs_dir=$(dirname "$(command -v mkfs.erofs)")
fi
if [[ -z $erofs_dir ]]; then echo "skip: mkfs.erofs/dump.erofs not available"; exit 0; fi

# --- fixture: a partition folder with 8 regular files
root="$work/root"
mkdir -p "$root/testp/overlay" "$root/testp/lib" "$root/config"
for i in $(seq 1 5); do printf 'apk%s\n' "$i" > "$root/testp/overlay/Overlay$i.apk"; done
for i in $(seq 1 3); do printf 'lib%s\n' "$i" > "$root/testp/lib/lib$i.so"; done
printf '' > "$root/config/testp_file_contexts"

# fs_config in the format mkfs.erofs expects: "<mount>/<path> uid gid mode"
gen_cfg() {
    local r=$1 name=$2 cfg=$3 p rel
    : > "$cfg"
    printf '/ 0 0 0755\n' >> "$cfg"
    printf '/%s 0 0 0755\n' "$name" >> "$cfg"
    while IFS= read -r -d '' p; do
        rel=${p#"$r/$name"}; rel=${rel#/}
        if [[ -d $p ]]; then printf '/%s/%s 0 0 0755\n' "$name" "$rel" >> "$cfg"
        else printf '/%s/%s 0 0 0644\n' "$name" "$rel" >> "$cfg"; fi
    done < <(find "$r/$name" -mindepth 1 -print0)
}

# --- load only the functions under test, plus the helpers they call
eval "$(sed -n '/^sanity_file()/,/^}/p;/^erofs_file_count()/,/^}/p;/^repack_erofs()/,/^}/p;/^verify_extract()/,/^}/p' "$repo/scripts/port.sh")"

# assigned here, read by the functions loaded with eval above (export: used there)
export WORK=$work
export BIN=$erofs_dir
export EXTRACT_EROFS=$erofs_dir/extract.erofs
export EROFS_COMP=lz4hc,9
export FIXED_TS=1230768000
PATH="$erofs_dir:$PATH"
die() { echo "die: $*" >&2; exit 1; }
warn() { echo "warn: $*" >&2; }
log() { printf "%s\n" "$*"; }
ok() { :; }
prep_config() { gen_cfg "$1" "$2" "$WORK/config_fs_config"; cp "$WORK/config_fs_config" "$1/config/${2}_fs_config"; }

# --- case A: a real pack keeps every file
( repack_erofs "$root" testp "$work/good.img" ) >"$work/a.out" 2>&1 && rc_a=0 || rc_a=$?
count_a=$(erofs_file_count "$work/good.img" 2>/dev/null || echo "?")
count_src=$(find "$root/testp" -type f | wc -l)

# --- case B: the packer silently drops a file -> count mismatch must abort the build.
# Simulate by wrapping mkfs.erofs to pack from a copy that is missing one file.
mkdir -p "$work/fakebin" "$work/partial"
cp -a "$root/testp" "$work/partial/testp"
rm -f "$work/partial/testp/lib/lib3.so"
printf '%s\n' '#!/usr/bin/env bash' \
    'args=()' \
    'for a in "$@"; do args+=("$a"); done' \
    'last=${#args[@]}' \
    'args[$((last-1))]="'"$work"'/partial/testp"' \
    'exec "'"$erofs_dir"'/mkfs.erofs" "${args[@]}"' > "$work/fakebin/mkfs.erofs"
chmod +x "$work/fakebin/mkfs.erofs"
( PATH="$work/fakebin:$PATH"; repack_erofs "$root" testp "$work/short.img" ) >"$work/b.out" 2>&1 && rc_b=0 || rc_b=$?

# --- case C: mkfs.erofs itself fails -> abort
printf '%s\n' '#!/usr/bin/env bash' 'echo "simulated mkfs failure" >&2' 'exit 1' > "$work/fakebin/mkfs.erofs"
chmod +x "$work/fakebin/mkfs.erofs"
( PATH="$work/fakebin:$PATH"; repack_erofs "$root" testp "$work/broken.img" ) >"$work/c.out" 2>&1 && rc_c=0 || rc_c=$?

# --- case D: verify_extract rejects an extraction that produced only empty files
bad="$work/badroot"
mkdir -p "$bad/testp" "$bad/config"
printf 'testp 0 0 0755\n' > "$bad/config/testp_fs_config"
for i in $(seq 1 300); do : > "$bad/testp/empty$i"; printf 'testp/empty%s 0 0 0644\n' "$i" >> "$bad/config/testp_fs_config"; done
( verify_extract "$bad" testp ) >"$work/d.out" 2>&1 && rc_d=0 || rc_d=$?

# --- case E: mkfs.erofs succeeds but complains that a path is missing from
# fs_config: it would pack the default root:root, so the build must abort
printf '%s\n' '#!/usr/bin/env bash' \
    'echo "failed to find testp/overlay in canned fs_config" >&2' \
    'exec "'"$erofs_dir"'/mkfs.erofs" "$@"' > "$work/fakebin/mkfs.erofs"
chmod +x "$work/fakebin/mkfs.erofs"
( PATH="$work/fakebin:$PATH"; repack_erofs "$root" testp "$work/misscfg.img" ) >"$work/e.out" 2>&1 && rc_e=0 || rc_e=$?

echo "--- case A (log)"; cat "$work/a.out"
echo "--- case B (log)"; cat "$work/b.out"
echo "--- case C (log)"; cat "$work/c.out"
echo "--- case D (log)"; cat "$work/d.out"
echo "--- case E (log)"; cat "$work/e.out"

check "good pack succeeds" test "$rc_a" = 0
check "good pack keeps every file" test "$count_a" = "$count_src"
check "good pack logs the count" grep -q "testp erofs: $count_src files" "$work/a.out"
check "dropped file aborts the build" test "$rc_b" = 1
check "dropped file message names the mismatch" grep -q 'packing lost files' "$work/b.out"
check "mkfs failure aborts the build" test "$rc_c" = 1
check "mkfs failure message is explicit" grep -q 'mkfs.erofs testp failed' "$work/c.out"
check "all-empty extraction is rejected" test "$rc_d" = 1
check "all-empty extraction message is explicit" grep -q 'files are empty' "$work/d.out"
check "config lookup warning aborts the build" test "$rc_e" = 1
check "config lookup message is explicit" grep -q 'fs_config lookup failed' "$work/e.out"

exit "$fail"
