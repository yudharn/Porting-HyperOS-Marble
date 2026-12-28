#!/usr/bin/env bash
# Regression tests for kernel66 mode (prebuilt Linux 6.6 kernel assets):
# prebuilt Linux 6.6 boot/vendor_boot/dtbo + vendor/vendor_dlkm overlay,
# delete manifest, config label merge (all vendor_dlkm modules vendor_file),
# port.sh wiring, workflow defaults and validate registration.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

k66="$repo/prebuilts/kernel66"
for f in boot.zip vendor_boot.img dtbo.img delete-manifest.txt vendor_fs_config \
         vendor_file_contexts vendor_dlkm_file_contexts; do
    check "prebuilt kernel66 $f exists" test -s "$k66/$f"
done
check "prebuilt kernel66 vendor tree exists" test -d "$k66/vendor"
check "prebuilt kernel66 vendor_dlkm tree exists" test -d "$k66/vendor_dlkm"

# images really are Linux 6.6 / Android boot v4 / vendor_boot v4 / DTBO
check "boot.zip holds a Linux 6.6.165 Android boot v4 image" \
    python3 - "$k66/boot.zip" <<'PY'
import struct, sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
with z.open("boot.img") as f:
    head = f.read(4096)
    assert head[:8] == b"ANDROID!", head[:8]
    assert struct.unpack_from("<I", head, 40)[0] == 4
    assert struct.unpack_from("<I", head, 12)[0] > 0  # ramdisk
    found = b""
    total = 0
    needle = b"6.6.165-4k-marble-r1"
    while total < 24 * 1024 * 1024:
        chunk = f.read(1 << 20)
        if not chunk:
            break
        total += len(chunk)
        window = found + chunk
        if needle in window:
            found = window
            break
        found = window[-len(needle):]
    assert needle in found, "Linux 6.6.165 banner not found"
PY
check "vendor_boot.img is vendor_boot v4" \
    python3 - "$k66/vendor_boot.img" <<'PY'
import struct, sys
with open(sys.argv[1], "rb") as f:
    b = f.read(32)
assert b[:8] == b"VNDRBOOT", b[:8]
assert struct.unpack_from("<I", b, 8)[0] == 4
assert struct.unpack_from("<I", b, 24)[0] > 0  # vendor ramdisk
PY
check "dtbo.img has a DTBO table header" \
    python3 - "$k66/dtbo.img" <<'PY'
import struct, sys
with open(sys.argv[1], "rb") as f:
    b = f.read(32)
assert struct.unpack_from(">I", b, 0)[0] == 0xd7b7ab1e, b[:4].hex()
PY

# every prebuilt vendor_dlkm file has fs_config + vendor_file context (including the
# qca_cld3_qca6490.ko module that was missing from the upstream 446-line list)
check "every vendor_dlkm file is in fs_config and labeled vendor_file" \
    python3 - "$k66" <<'PY'
import os, sys
base = sys.argv[1]

def keys(path, contexts):
    out = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\n")
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            key, _, rest = line.strip().partition(" ")
            if contexts:
                key = key.replace("\\", "")
            out[key.lstrip("/")] = rest.strip()
    return out

fs = keys(os.path.join(base, "vendor_fs_config"), False)
fc = keys(os.path.join(base, "vendor_dlkm_file_contexts"), True)
files = []
for dp, _dns, fns in os.walk(os.path.join(base, "vendor_dlkm")):
    for fn in fns:
        files.append(os.path.relpath(os.path.join(dp, fn), base).replace(os.sep, "/"))
assert len(files) == 447, len(files)
for rel in files:
    assert rel in fs, "fs_config missing %s" % rel
    assert rel in fc, "vendor_dlkm_file_contexts missing %s" % rel
    assert fc[rel] == "u:object_r:vendor_file:s0", (rel, fc[rel])
PY

check "prebuilt kernel66 runtime vendor_file_contexts exists" \
    test -s "$k66/vendor/etc/selinux/vendor_file_contexts"
check "prebuilt kernel66 configs only use their own partition prefixes" \
    python3 - "$k66" <<'PY'
import os, sys
base = sys.argv[1]
for name, want in (("vendor_fs_config", ("vendor/", "vendor_dlkm/")),
                   ("vendor_file_contexts", ("/vendor/",)),
                   ("vendor_dlkm_file_contexts", ("/vendor_dlkm/",))):
    with open(os.path.join(base, name), encoding="utf-8") as f:
        for line in f:
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            key = s.replace("\\", "").split(None, 1)[0]
            assert key.startswith(want), "%s: %s" % (name, key)
PY

check "delete manifest has only safe vendor/vendor_dlkm module paths" \
    python3 - "$k66/delete-manifest.txt" <<'PY'
import sys
seen = 0
with open(sys.argv[1], encoding="utf-8") as f:
    for line in f:
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        part, rel = line.rstrip("\n").split("\t")
        assert part in ("vendor", "vendor_dlkm"), part
        assert rel.startswith("lib/modules/"), rel
        assert ".." not in rel.split("/") and not rel.startswith("/"), rel
        seen += 1
assert seen > 0
PY

check "gitignore keeps prebuilts/kernel66/boot.zip tracked" \
    grep -qxF '!prebuilts/kernel66/boot.zip' "$repo/.gitignore"

check "bundled GPU driver permission XMLs are valid (no NUL placeholders)" \
    python3 - "$repo/devices/marble/gpu_driver/vendor/etc/permissions" <<'PY'
import glob, os, sys, xml.etree.ElementTree as ET
files = sorted(glob.glob(os.path.join(sys.argv[1], "*.xml")))
assert files, "no GPU permission XMLs"
for path in files:
    data = open(path, "rb").read()
    assert data and b"\0" not in data, "%s contains NUL bytes" % path
    ET.fromstring(data)
tuning = os.path.join(sys.argv[1], "android.software.tuning-1.xml")
assert b'name="game-ready"' in open(tuning, "rb").read()
assert not os.path.exists(os.path.join(sys.argv[1], "android.hardware.vulkan.compute-0.xml"))
assert not os.path.exists(os.path.join(sys.argv[1], "android.hardware.vulkan.level-1.xml"))
PY

# --- kernel66_fix.py: delete manifest, overlay vendor/vendor_dlkm and merge configs
dev="$work/k66"
mkdir -p "$dev/vendor/bin" "$dev/vendor/lib64" "$dev/vendor/etc/selinux" \
         "$dev/vendor_dlkm/lib/modules"
printf 'new-tool\n' > "$dev/vendor/bin/newtool"
printf 'new-lib\n' > "$dev/vendor/lib64/libnew.so"
printf 'runtime-new\n' > "$dev/vendor/etc/selinux/vendor_file_contexts"
printf 'new-mod\n' > "$dev/vendor_dlkm/lib/modules/newmod.ko"
printf 'new-meta\n' > "$dev/vendor_dlkm/lib/modules/modules.load"
printf 'vendor_dlkm\tlib/modules/oldmod.ko\nvendor_dlkm\tlib/modules/delete-me.ko\n' \
    > "$dev/delete-manifest.txt"
cat > "$dev/vendor_fs_config" <<'EOF'
vendor/bin/newtool 0 0 0755
vendor/lib64/libnew.so 0 0 0755
vendor_dlkm/lib/modules/newmod.ko 0 0 0644
vendor_dlkm/lib/modules/modules.load 0 0 0644
EOF
cat > "$dev/vendor_file_contexts" <<'EOF'
/vendor/bin/newtool u:object_r:vendor_file:s0
/vendor/lib64/libnew\.so u:object_r:same_process_hal_file:s0
EOF
cat > "$dev/vendor_dlkm_file_contexts" <<'EOF'
/vendor_dlkm/lib/modules/newmod\.ko u:object_r:vendor_file:s0
/vendor_dlkm/lib/modules/modules\.load u:object_r:vendor_file:s0
EOF
printf 'zip-placeholder\n' > "$dev/boot.zip"

make_root() {
    local root=$1
    mkdir -p "$root/config" "$root/vendor/etc/selinux" "$root/vendor/lib" \
             "$root/vendor_dlkm/lib/modules"
    cat > "$root/config/vendor_fs_config" <<'EOF'
/ 0 0 0755
vendor/lib/libkeep.so 0 0 0755
vendor/etc/selinux/vendor_file_contexts 0 0 0644
EOF
    cat > "$root/config/vendor_dlkm_fs_config" <<'EOF'
/ 0 0 0755
vendor_dlkm/lib/modules/oldmod.ko 0 0 0644
vendor_dlkm/lib/modules/newmod.ko 0 0 0600
EOF
    cat > "$root/config/vendor_file_contexts" <<'EOF'
/ u:object_r:vendor_file:s0
/vendor/lib/libkeep\.so u:object_r:same_process_hal_file:s0
/vendor/etc/selinux/vendor_file_contexts u:object_r:vendor_configs_file:s0
/vendor/lib64/libnew\.so u:object_r:system_file:s0
EOF
    cat > "$root/config/vendor_dlkm_file_contexts" <<'EOF'
/ u:object_r:vendor_file:s0
/vendor_dlkm/lib/modules/newmod\.ko u:object_r:system_file:s0
EOF
    printf 'runtime-old\n' > "$root/vendor/etc/selinux/vendor_file_contexts"
    printf 'old\n' > "$root/vendor_dlkm/lib/modules/oldmod.ko"
    printf 'delete\n' > "$root/vendor_dlkm/lib/modules/delete-me.ko"
}

root="$work/base"
make_root "$root"
if python3 "$repo/scripts/kernel66_fix.py" "$root" "$dev" > "$work/fix1.out" 2>&1; then
    echo "ok: kernel66_fix succeeds on the fixture"
else
    echo "FAIL: kernel66_fix failed:"; sed 's/^/  /' "$work/fix1.out"; fail=1
fi
check "manifest removed old 5.10 module" test ! -e "$root/vendor_dlkm/lib/modules/oldmod.ko"
check "manifest removed delete-me module" test ! -e "$root/vendor_dlkm/lib/modules/delete-me.ko"
check "new vendor tool copied" grep -qx 'new-tool' "$root/vendor/bin/newtool"
check "new vendor lib copied" grep -qx 'new-lib' "$root/vendor/lib64/libnew.so"
check "new vendor_dlkm module copied" grep -qx 'new-mod' "$root/vendor_dlkm/lib/modules/newmod.ko"
check "runtime vendor_file_contexts replaced by kernel66 tree" \
    grep -qx 'runtime-new' "$root/vendor/etc/selinux/vendor_file_contexts"
check "fs_config adds new vendor tool 0755" \
    grep -qx 'vendor/bin/newtool 0 0 0755' "$root/config/vendor_fs_config"
check "fs_config does not mix vendor_dlkm entries into vendor_fs_config" \
    bash -c "! grep -q '^vendor_dlkm/' '$root/config/vendor_fs_config'"
check "vendor_dlkm fs_config adds new module 0644" \
    grep -qx 'vendor_dlkm/lib/modules/newmod.ko 0 0 0644' "$root/config/vendor_dlkm_fs_config"
check "vendor_dlkm fs_config overrides module mode to 0644" \
    bash -c "grep -qx 'vendor_dlkm/lib/modules/newmod.ko 0 0 0644' '$root/config/vendor_dlkm_fs_config' && ! grep -q 'vendor_dlkm/lib/modules/newmod.ko 0 0 0600' '$root/config/vendor_dlkm_fs_config'"
check "vendor_dlkm fs_config labels modules.load" \
    grep -qx 'vendor_dlkm/lib/modules/modules.load 0 0 0644' "$root/config/vendor_dlkm_fs_config"
check "fs_config keeps unrelated base entry" \
    grep -qx 'vendor/lib/libkeep.so 0 0 0755' "$root/config/vendor_fs_config"
check "file_contexts replaces stale lib label" \
    bash -c "grep -qxF '/vendor/lib64/libnew\.so u:object_r:same_process_hal_file:s0' '$root/config/vendor_file_contexts' && ! grep -qF '/vendor/lib64/libnew\.so u:object_r:system_file:s0' '$root/config/vendor_file_contexts'"
check "file_contexts keeps unrelated base entry" \
    grep -qxF '/vendor/lib/libkeep\.so u:object_r:same_process_hal_file:s0' "$root/config/vendor_file_contexts"
check "vendor_dlkm_file_contexts relabels module vendor_file" \
    bash -c "grep -qxF '/vendor_dlkm/lib/modules/newmod\.ko u:object_r:vendor_file:s0' '$root/config/vendor_dlkm_file_contexts' && ! grep -qF 'newmod\.ko u:object_r:system_file:s0' '$root/config/vendor_dlkm_file_contexts'"
check "vendor_dlkm_file_contexts labels modules.load" \
    grep -qxF '/vendor_dlkm/lib/modules/modules\.load u:object_r:vendor_file:s0' "$root/config/vendor_dlkm_file_contexts"
check "no duplicate newmod fs_config entry" \
    test "$(grep -c '^vendor_dlkm/lib/modules/newmod.ko ' "$root/config/vendor_dlkm_fs_config")" -eq 1
check "no duplicate newmod context entry" \
    test "$(grep -c 'newmod\\\.ko ' "$root/config/vendor_dlkm_file_contexts")" -eq 1

# idempotent: second run leaves both configs byte-identical
before=$(sha256sum "$root/config/vendor_fs_config" "$root/config/vendor_dlkm_fs_config" \
                  "$root/config/vendor_file_contexts" \
                  "$root/config/vendor_dlkm_file_contexts")
python3 "$repo/scripts/kernel66_fix.py" "$root" "$dev" > "$work/fix2.out" 2>&1 || true
after=$(sha256sum "$root/config/vendor_fs_config" "$root/config/vendor_dlkm_fs_config" \
                 "$root/config/vendor_file_contexts" \
                 "$root/config/vendor_dlkm_file_contexts")
check "kernel66_fix is idempotent" test "$before" = "$after"

# missing overlay asset fails loudly
bad="$work/k66bad"; cp -a "$dev" "$bad"; rm -f "$bad/vendor_dlkm_file_contexts"
root2="$work/base2"; make_root "$root2"
if python3 "$repo/scripts/kernel66_fix.py" "$root2" "$bad" > "$work/bad1.out" 2>&1; then
    echo "FAIL: missing vendor_dlkm_file_contexts should fail"; fail=1
else
    echo "ok: missing vendor_dlkm_file_contexts fails"
fi
check "missing asset named in error" grep -q 'vendor_dlkm_file_contexts' "$work/bad1.out"

# path traversal in manifest is refused and nothing is deleted
bad="$work/k66trav"; cp -a "$dev" "$bad"
printf 'vendor_dlkm\t../../escape.ko\n' > "$bad/delete-manifest.txt"
root3="$work/base3"; make_root "$root3"
printf 'keep\n' > "$work/escape.ko"
if python3 "$repo/scripts/kernel66_fix.py" "$root3" "$bad" > "$work/bad2.out" 2>&1; then
    echo "FAIL: path traversal in manifest should fail"; fail=1
else
    echo "ok: path traversal in manifest fails"
fi
check "path traversal left outside file intact" grep -qx keep "$work/escape.ko"
check "path traversal did not delete base module" test -f "$root3/vendor_dlkm/lib/modules/oldmod.ko"

# a base without the vendor_dlkm fs_config is refused (modes would be guessed)
root5="$work/base5"; make_root "$root5"; rm -f "$root5/config/vendor_dlkm_fs_config"
if python3 "$repo/scripts/kernel66_fix.py" "$root5" "$dev" > "$work/bad4.out" 2>&1; then
    echo "FAIL: missing base vendor_dlkm_fs_config should fail"; fail=1
else
    echo "ok: missing base vendor_dlkm_fs_config fails"
fi
check "missing target config named in error" grep -q 'vendor_dlkm_fs_config' "$work/bad4.out"

# an fs_config overlay path outside vendor/vendor_dlkm is refused
bad="junk"; mkdir -p "$work/$bad"; cp -a "$dev"/* "$work/$bad/"
printf 'system/etc/foo 0 0 0644\n' >> "$work/$bad/vendor_fs_config"
root6="$work/base6"; make_root "$root6"
if python3 "$repo/scripts/kernel66_fix.py" "$root6" "$work/$bad" > "$work/bad5.out" 2>&1; then
    echo "FAIL: foreign fs_config prefix should fail"; fail=1
else
    echo "ok: foreign fs_config prefix fails"
fi
check "foreign prefix named in error" grep -q 'system/etc/foo' "$work/bad5.out"

# a copied file with no base/delta config is refused (labels/modes would be lost)
bad="$work/k66unlabeled"; cp -a "$dev" "$bad"
printf 'extra\n' > "$bad/vendor/bin/unlabeled"
root4="$work/base4"; make_root "$root4"
if python3 "$repo/scripts/kernel66_fix.py" "$root4" "$bad" > "$work/bad3.out" 2>&1; then
    echo "FAIL: unlabeled overlay file should fail"; fail=1
else
    echo "ok: unlabeled overlay file fails"
fi
check "unlabeled file named in error" grep -q 'unlabeled' "$work/bad3.out"

# --- port.sh wiring + KERNEL66 option resolution
check "port.sh has KERNEL66 default auto" grep -q '^KERNEL66=${KERNEL66:-auto}' "$repo/scripts/port.sh"
for fn in kernel66_resolve kernel66_replace_images kernel66_apply; do
    check "port.sh defines $fn" grep -q "^$fn()" "$repo/scripts/port.sh"
done
check "port.sh extracts and rebuilds vendor_dlkm in kernel66 mode" \
    grep -q 'in_list vendor_dlkm "\$EXT4_PARTITIONS" || is_true "\${KERNEL66_ON:-false}"' "$repo/scripts/port.sh"

eval "$(sed -n '/^kernel66_resolve()/,/^}/p' "$repo/scripts/port.sh")"
# shellcheck disable=SC2034
die() { echo "die: $*" >&2; exit 1; }
# shellcheck disable=SC2034
KERNEL66_DIR="$dev"
BOOT_IMG=
KERNEL66=auto; kernel66_resolve
check "KERNEL66=auto enables when boot.zip exists" test "$KERNEL66_ON" = true
# shellcheck disable=SC2034
BOOT_IMG="$work/custom-boot.img"; KERNEL66=auto; kernel66_resolve
check "KERNEL66=auto disables when BOOT_IMG/boot_img=true is set" test "$KERNEL66_ON" = false
BOOT_IMG=
KERNEL66=false; kernel66_resolve
check "KERNEL66=false disables" test "$KERNEL66_ON" = false
# shellcheck disable=SC2034
KERNEL66_DIR="$work/missing"; KERNEL66=auto; kernel66_resolve
check "KERNEL66=auto disables when boot.zip is absent" test "$KERNEL66_ON" = false
if ( KERNEL66=true; KERNEL66_DIR="$work/missing"; kernel66_resolve ) > "$work/req.out" 2>&1; then
    echo "FAIL: KERNEL66=true without assets should die"; fail=1
else
    echo "ok: KERNEL66=true without assets dies"
fi
# shellcheck disable=SC2034
if ( BOOT_IMG="$work/custom-boot.img" KERNEL66=true; kernel66_resolve ) > "$work/conflict.out" 2>&1; then
    echo "FAIL: KERNEL66=true + BOOT_IMG should die"; fail=1
else
    echo "ok: KERNEL66=true + BOOT_IMG dies"
fi
check "conflict names BOOT_IMG" grep -q 'BOOT_IMG' "$work/conflict.out"
# shellcheck disable=SC2034
if ( KERNEL66=bogus; kernel66_resolve ) > "$work/bogus.out" 2>&1; then
    echo "FAIL: invalid KERNEL66 should die"; fail=1
else
    echo "ok: invalid KERNEL66 dies"
fi

# replace boot/vendor_boot/dtbo images from prebuilt kernel66
rep="$work/rep"; mkdir -p "$rep/k66" "$rep/base/images" "$rep/work"
printf 'ANDROID!fakeboot' > "$rep/k66/boot.img"
(cd "$rep/k66" && zip -q boot.zip boot.img)
printf 'VNDRBOOTfake-vendor-boot' > "$rep/k66/vendor_boot.img"
printf '\327\267\253\036fake-dtbo' > "$rep/k66/dtbo.img"
head -c 64 /dev/zero | tr '\0' x > "$rep/base/images/boot.img"
head -c 64 /dev/zero | tr '\0' x > "$rep/base/images/vendor_boot.img"
head -c 64 /dev/zero | tr '\0' x > "$rep/base/images/dtbo.img"
eval "$(sed -n '/^kernel66_replace_images()/,/^}/p' "$repo/scripts/port.sh")"
# shellcheck disable=SC2317
is_true() { [[ ${1,,} == true || $1 == 1 || $1 == yes ]]; }
# shellcheck disable=SC2317
ok() { :; }
# shellcheck disable=SC2317
die() { echo "die: $*" >&2; exit 1; }
# shellcheck disable=SC2034
KERNEL66_ON=true KERNEL66_DIR="$rep/k66" WORK="$rep/work" B_IMG="$rep/base/images"
kernel66_replace_images > "$work/rep.out" 2>&1
check "replace copies kernel66 boot.img" cmp -s "$rep/k66/boot.img" "$rep/base/images/boot.img"
check "replace copies kernel66 vendor_boot.img" cmp -s "$rep/k66/vendor_boot.img" "$rep/base/images/vendor_boot.img"
check "replace copies kernel66 dtbo.img" cmp -s "$rep/k66/dtbo.img" "$rep/base/images/dtbo.img"

# invalid vendor_boot/dtbo headers are refused before any image is replaced
bad="$work/repbad"; cp -a "$rep/k66" "$bad"
printf 'NOT-VEND' > "$bad/vendor_boot.img"
if ( KERNEL66_ON=true KERNEL66_DIR="$bad" WORK="$rep/work" B_IMG="$rep/base/images"; kernel66_replace_images ) > "$work/badvendor.out" 2>&1; then
    echo "FAIL: invalid vendor_boot header should die"; fail=1
else
    echo "ok: invalid vendor_boot header dies"
fi
check "invalid vendor_boot named in error" grep -q 'vendor_boot' "$work/badvendor.out"
bad="$work/repbad2"; cp -a "$rep/k66" "$bad"
printf 'NOPEfake-dtbo' > "$bad/dtbo.img"
# shellcheck disable=SC2034
if ( KERNEL66_ON=true KERNEL66_DIR="$bad" WORK="$rep/work" B_IMG="$rep/base/images"; kernel66_replace_images ) > "$work/baddtbo.out" 2>&1; then
    echo "FAIL: invalid dtbo header should die"; fail=1
else
    echo "ok: invalid dtbo header dies"
fi
check "invalid dtbo named in error" grep -q 'dtbo' "$work/baddtbo.out"

# --- workflow + validate registration
python3 - "$repo/.github/workflows/port-hyperos.yml" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
block = text.split("  workflow_dispatch:", 1)[1].split("\npermissions:", 1)[0]
names = re.findall(r"^      ([A-Za-z0-9_-]+):\s*$", block, re.M)
assert len(names) <= 25, len(names)
m = re.search(r"^      boot_img:\n((?:        .*\n)+)", block, re.M)
assert m, "boot_img input not found"
entry = m.group(1)
assert "default: false" in entry, entry
assert "6.6" in entry or "kernel66" in entry, entry
assert "KERNEL66: auto" in text, "workflow env should enable kernel66 auto"
print("ok: workflow boot_img default false + KERNEL66 auto (%d inputs)" % len(names))
PY
check "workflow keeps the boot_img boolean env mapping" \
    grep -q "BOOT_IMG: \${{ inputs.boot_img && 'true' || '' }}" "$repo/.github/workflows/port-hyperos.yml"
check "validate workflow runs test_kernel66.sh" \
    grep -q 'tests/test_kernel66.sh' "$repo/.github/workflows/validate.yml"

exit "$fail"
