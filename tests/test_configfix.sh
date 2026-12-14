#!/usr/bin/env bash
# Regression test for scripts/configfix.py and the prep_config guard in port.sh.
#
# Issue #2: the latest extract.erofs writes fs_config/file_contexts keys with the
# mount point stripped ("/bin/init"). fspatch/contextpatch, e2fsdroid and
# mkfs.erofs look them up as "system/bin/init", missed every entry and fell back
# to root:root + u:object_r:system_file for every file. The images packed fine
# and could not boot (SELinux enforcing).
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
exe="$repo/scripts/configfix.py"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

# a system tree with 60 files: 3 core execs, a build.prop, an APK and filler
make_tree() { # root
    local root=$1 i
    mkdir -p "$root/system/bin" "$root/system/etc" "$root/system/app/Foo" "$root/config"
    : > "$root/system/bin/init"
    : > "$root/system/bin/servicemanager"
    : > "$root/system/bin/surfaceflinger"
    printf 'ro.product.device=marble\n' > "$root/system/etc/build.prop"
    printf 'apk\n' > "$root/system/app/Foo/Foo.apk"
    for i in $(seq 1 55); do : > "$root/system/etc/f$i.conf"; done
}

# write_fs_config <root> <strip>
# strip=1: extract.erofs 2.0.0 format, mount point stripped ("/bin/init")
# strip=0: imgextractor format, partition prefix kept ("system/bin/init")
write_fs_config() { # root strip
    local root=$1 strip=$2 i
    {
        printf '/ 0 0 0755\n'
        if [[ $strip == 1 ]]; then
            printf '/lost+found 0 0 0700\n'
            printf '/bin 0 2000 0755\n'
            printf '/bin/init 0 2000 0755\n'
            printf '/bin/servicemanager 0 2000 0755\n'
            printf '/bin/surfaceflinger 0 2000 0755\n'
            printf '/etc 0 0 0755\n'
            printf '/etc/build.prop 0 0 0644\n'
            for i in $(seq 1 55); do printf '/etc/f%s.conf 0 0 0644\n' "$i"; done
            printf '/app 0 0 0755\n'
            printf '/app/Foo 0 0 0755\n'
            printf '/app/Foo/Foo.apk 0 0 0644\n'
        else
            printf 'system 0 0 0755\n'
            printf 'system/lost+found 0 0 0700\n'
            printf 'system/bin 0 2000 0755\n'
            printf 'system/bin/init 0 2000 0755\n'
            printf 'system/bin/servicemanager 0 2000 0755\n'
            printf 'system/bin/surfaceflinger 0 2000 0755\n'
            printf 'system/etc 0 0 0755\n'
            printf 'system/etc/build.prop 0 0 0644\n'
            for i in $(seq 1 55); do printf 'system/etc/f%s.conf 0 0 0644\n' "$i"; done
            printf 'system/app 0 0 0755\n'
            printf 'system/app/Foo 0 0 0755\n'
            printf 'system/app/Foo/Foo.apk 0 0 0644\n'
        fi
    } > "$root/config/system_fs_config"
}

# write_contexts <root> <strip> <healthy|flat>
# healthy: distinct labels for the core execs and two labels for the filler
# flat:    every file u:object_r:system_file (what the bug produced)
write_contexts() { # root strip mode
    local root=$1 strip=$2 mode=$3 i lbl pre f
    pre="/system"
    [[ $strip == 1 ]] && pre=""
    {
        printf '/ u:object_r:rootfs:s0\n'
        # only the canonical extractor writes the mount point entry itself;
        # 1.9.4 has no /system key (the repackers look the root up as /system)
        [[ $strip == 0 ]] && printf '%s u:object_r:system_file:s0\n' "$pre"
        printf '%s/lost\\+found u:object_r:rootfs:s0\n' "$pre"
        printf '%s/bin u:object_r:system_file:s0\n' "$pre"
        for f in init:init_exec servicemanager:servicemanager_exec surfaceflinger:surfaceflinger_exec; do
            lbl=${f#*:}
            [[ $mode == flat ]] && lbl=system_file
            printf '%s/bin/%s u:object_r:%s:s0\n' "$pre" "${f%%:*}" "$lbl"
        done
        printf '%s/etc u:object_r:system_file:s0\n' "$pre"
        printf '%s/etc/build.prop u:object_r:system_file:s0\n' "$pre"
        for i in $(seq 1 55); do
            lbl=system_file
            [[ $mode == healthy && $(( i % 2 )) -eq 0 ]] && lbl=system_config_file
            printf '%s/etc/f%s.conf u:object_r:%s:s0\n' "$pre" "$i" "$lbl"
        done
        printf '%s/app u:object_r:system_file:s0\n' "$pre"
        printf '%s/app/Foo u:object_r:system_file:s0\n' "$pre"
        printf '%s/app/Foo/Foo\\.apk u:object_r:system_file:s0\n' "$pre"
    } > "$root/config/system_file_contexts"
}

# --- case A: stripped keys are rewritten to the canonical form and verified
a="$work/a"; make_tree "$a"; write_fs_config "$a" 1; write_contexts "$a" 1 healthy
( python3 "$exe" normalize "$a" system ) >"$work/a.norm" 2>&1 && rc_a=0 || rc_a=$?
( python3 "$exe" verify "$a" system ) >"$work/a.ver" 2>&1 && rc_av=0 || rc_av=$?

# --- case B: already-canonical keys (imgextractor) are kept, no duplicates
b="$work/b"; make_tree "$b"; write_fs_config "$b" 0; write_contexts "$b" 0 healthy
( python3 "$exe" normalize "$b" system ) >"$work/b.norm" 2>&1 && rc_b=0 || rc_b=$?
( python3 "$exe" verify "$b" system ) >"$work/b.ver" 2>&1 && rc_bv=0 || rc_bv=$?

# --- case C: empty configs are refused by both normalize and verify (the build
#            must abort instead of packing root:root/system_file)
c="$work/c"; make_tree "$c"; : > "$c/config/system_fs_config"; : > "$c/config/system_file_contexts"
( python3 "$exe" normalize "$c" system ) >"$work/c.norm" 2>&1 && rc_c=0 || rc_c=$?
( python3 "$exe" verify "$c" system ) >"$work/c.ver" 2>&1 && rc_cv=0 || rc_cv=$?

# --- case D: verify rejects the exact symptom from issue #2 (every file system_file)
d="$work/d"; make_tree "$d"; write_fs_config "$d" 0; write_contexts "$d" 0 flat
( python3 "$exe" verify "$d" system ) >"$work/d.ver" 2>&1 && rc_d=0 || rc_d=$?

# --- case E: prep_config dies when a config is empty (port.sh guard)
e="$work/e"; make_tree "$e"; : > "$e/config/system_fs_config"; : > "$e/config/system_file_contexts"
eval "$(sed -n '/^prep_config()/,/^}/p' "$repo/scripts/port.sh")"
# shellcheck disable=SC2034  # read inside the prep_config function loaded above
PYBIN="$work/nobin"
die() { echo "die: $*" >&2; exit 1; }
log() { printf '%s\n' "$*"; }
( prep_config "$e" system ) >"$work/e.out" 2>&1 && rc_e=0 || rc_e=$?

# --- case F: donor system images that nest the tree one level down
#            ($root/system/system/bin/init). The core-binary guard must still
#            find the binaries by suffix and reject all-system_file labels.
f="$work/f"; mkdir -p "$f/system/system/bin" "$f/system/etc" "$f/config"
for bin in init servicemanager surfaceflinger; do : > "$f/system/system/bin/$bin"; done
printf 'ro.product.device=marble\n' > "$f/system/etc/build.prop"
for i in $(seq 1 55); do : > "$f/system/etc/f$i.conf"; done
{
    printf '/ 0 0 0755\n'
    printf '/system 0 0 0755\n'
    printf '/system/bin 0 2000 0755\n'
    printf '/system/bin/init 0 2000 0755\n'
    printf '/system/bin/servicemanager 0 2000 0755\n'
    printf '/system/bin/surfaceflinger 0 2000 0755\n'
    printf '/etc 0 0 0755\n'
    printf '/etc/build.prop 0 0 0644\n'
    for i in $(seq 1 55); do printf '/etc/f%s.conf 0 0 0644\n' "$i"; done
} > "$f/config/system_fs_config"
{
    printf '/system u:object_r:system_file:s0\n'
    printf '/system/bin u:object_r:system_file:s0\n'
    for bin in init servicemanager surfaceflinger; do
        printf '/system/bin/%s u:object_r:system_file:s0\n' "$bin"
    done
    printf '/etc u:object_r:system_file:s0\n'
    printf '/etc/build.prop u:object_r:system_file:s0\n'
    for i in $(seq 1 55); do printf '/etc/f%s.conf u:object_r:system_file:s0\n' "$i"; done
} > "$f/config/system_file_contexts"
( python3 "$exe" normalize "$f" system ) >"$work/f.norm" 2>&1 && rc_f=0 || rc_f=$?
( python3 "$exe" verify "$f" system ) >"$work/f.ver" 2>&1 && rc_fv=0 || rc_fv=$?

echo "--- case A normalize"; cat "$work/a.norm"
echo "--- case A verify";    cat "$work/a.ver"
echo "--- case B normalize"; cat "$work/b.norm"
echo "--- case C normalize"; cat "$work/c.norm"
echo "--- case C verify";    cat "$work/c.ver"
echo "--- case D verify";    cat "$work/d.ver"
echo "--- case E prep";      cat "$work/e.out"
echo "--- case F normalize"; cat "$work/f.norm"
echo "--- case F verify";    cat "$work/f.ver"

check "stripped keys normalize" test "$rc_a" = 0
check "stripped keys report full match" grep -qE 'fs_config 64/64, file_contexts 64/64' "$work/a.norm"
check "stripped fs_config key rewritten" grep -qx 'system/bin/init 0 2000 0755' "$a/config/system_fs_config"
check "stripped context key rewritten" grep -qx '/system/bin/init u:object_r:init_exec:s0' "$a/config/system_file_contexts"
check "old stripped key is gone" bash -c "! grep -qx '/bin/init 0 2000 0755' '$a/config/system_fs_config'"
check "normalized config verifies" test "$rc_av" = 0
check "image root label is applied to /system" grep -qx '/system u:object_r:rootfs:s0' "$a/config/system_file_contexts"
check "image root keeps the / entry" grep -qx '/ u:object_r:rootfs:s0' "$a/config/system_file_contexts"
check "canonical keys are accepted" test "$rc_b" = 0
check "canonical keys verify" test "$rc_bv" = 0
check "canonical keys are not duplicated" test "$(grep -c 'system/bin/init ' "$b/config/system_fs_config")" = 1
check "empty config is refused by normalize" test "$rc_c" = 1
check "empty config is refused by verify" test "$rc_cv" = 1
check "empty config message is explicit" grep -q 'fs_config is empty' "$work/c.ver"
check "system_file-only labels are rejected" test "$rc_d" = 1
check "system_file-only message names the binaries" grep -q 'core system binaries are labeled system_file' "$work/d.ver"
check "wrong image root label is rejected" grep -q 'not u:object_r:rootfs:s0' "$work/d.ver"
check "prep_config aborts on empty fs_config" test "$rc_e" = 1
check "prep_config message is explicit" grep -q 'fs_config is empty/missing' "$work/e.out"
check "nested donor tree normalizes" test "$rc_f" = 0
check "nested keys use the full tree path" grep -qx 'system/system/bin/init 0 2000 0755' "$f/config/system_fs_config"
check "nested all-system_file labels are rejected" test "$rc_fv" = 1
check "nested guard names the real paths" grep -q 'core system binaries are labeled system_file (system/bin/init' "$work/f.ver"
check "nested image root label is rootfs" grep -qx '/system u:object_r:rootfs:s0' "$f/config/system_file_contexts"
check "nested internal system dir keeps its label" grep -qx '/system/system u:object_r:system_file:s0' "$f/config/system_file_contexts"

# --- optional round trip with a real mkfs.erofs: normalized keys must reach the
#     image as uid/gid/mode and labels (set EROFS_TEST_DIR to the static tools)
if [[ -n ${EROFS_TEST_DIR:-} && -x $EROFS_TEST_DIR/mkfs.erofs && -x $EROFS_TEST_DIR/dump.erofs ]]; then
    img="$work/system.img"; out="$work/out"
    mkdir -p "$out"
    "$EROFS_TEST_DIR/mkfs.erofs" -zlz4hc -T1230768000 --mount-point /system \
        --fs-config-file "$a/config/system_fs_config" \
        --file-contexts "$a/config/system_file_contexts" \
        "$img" "$a/system" >"$work/mkfs.log" 2>&1 && rc_mk=0 || rc_mk=$?
    stat_out=$("$EROFS_TEST_DIR/dump.erofs" --path=/bin/init "$img" 2>/dev/null || true)
    # extract.erofs 2.0.0 can segfault after writing the configs; the files are valid
    ( "$EROFS_TEST_DIR/extract.erofs" -x -i "$img" -o "$out" ) >/dev/null 2>&1 || true
    echo "--- erofs stat"; printf '%s\n' "$stat_out"
    echo "--- erofs labels"; cat "$out"/config/*file_contexts 2>/dev/null || true
    check "image packs with normalized keys" test "$rc_mk" = 0
    check "image keeps gid 2000" grep -q 'Gid: 2000' <<<"$stat_out"
    check "image keeps mode 0755" grep -q 'Access: 0755' <<<"$stat_out"
    check "image keeps init_exec label" grep -q 'init_exec' "$out"/config/*file_contexts
    check "image root is rootfs" grep -q '^/ u:object_r:rootfs:s0' "$out"/config/*file_contexts
else
    echo "skip: EROFS_TEST_DIR not set, no erofs round trip"
fi

exit "$fail"
