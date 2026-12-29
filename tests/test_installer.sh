#!/usr/bin/env bash
# Regression tests for the recovery META-INF installer:
# the shell option follows the generated shell update-binary flow
# (English ui_print, A/B firmware loop, root super.img.zst + bin/zstd, cust
# flash) with Yudharn branding and no upstream author credits.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

tmpl="$repo/scripts/update-binary-shell.in"
check "installer template exists and is ASCII English with Yudharn branding" \
    python3 - "$tmpl" <<'PY'
import sys
raw = open(sys.argv[1], "rb").read()
assert all(b < 128 for b in raw), "non-ASCII text in installer template"
s = raw.decode("ascii")
assert "#!/sbin/bash" in s
for needle in (
    "Script by Yudharn",
    "ROM by @ROM_AUTHOR@",
    "Starting flash",
    "Flashing $partition partition",
    "Flashing super partition",
    "Clearing cache",
    "rm -rf /data/cache /data/dalvik-cache /data/system/package_cache",
    "Flash complete",
    'package_extract_zstd "super.img.zst"',
    "bin/zstd",
    "@AB_IMAGES@",
    "@NONAB_IMAGES@",
):
    assert needle in s, needle
for banned in ("BaSO" "4X", "Flashh", "rm -rf /sdcard", "/data/media"):
    assert banned not in s, banned
safe_cache = "rm -rf /data/cache /data/dalvik-cache /data/system/package_cache"
assert s.count(safe_cache) == 1
rm_data = [ln.strip() for ln in s.splitlines() if ln.strip().startswith("rm -rf /data")]
assert rm_data == [safe_cache], rm_data
PY

check "port.sh defaults to shell + zst and offers the mode" \
    python3 - "$repo/scripts/port.sh" <<'PY'
import sys
s = open(sys.argv[1], encoding="utf-8").read()
assert "INSTALLER=${INSTALLER:-shell}" in s
assert "RECOVERY_SUPER=${RECOVERY_SUPER:-zst}" in s
assert "shell) echo shell ;;" in s
assert 'o "$pkg/super.img.zst"' in s, "compressed super must be at zip root for shell"
assert 'cp "$TOOLS_DIR/bin/flash/zstd" "$dir/bin/zstd"' in s
assert 'update-binary-shell.in' in s
PY

check "workflow defaults to ours and exposes all installer options with <=25 inputs" \
    python3 - "$repo/.github/workflows/port-hyperos.yml" <<'PY'
import re, sys
s = open(sys.argv[1], encoding="utf-8").read()
block = s.split("  workflow_dispatch:", 1)[1].split("\npermissions:", 1)[0]
names = re.findall(r"^      ([A-Za-z0-9_-]+):\s*$", block, re.M)
assert len(names) <= 25, len(names)
inst = block.split("      installer:", 1)[1].split("      arch64_runtime:", 1)[0]
assert re.search(r"^\s+default: \"ours\"", inst, re.M), inst
assert re.search(r"^\s+- shell\s*$", inst, re.M)
assert re.search(r"^\s+- base\s*$", inst, re.M)
assert re.search(r"^\s+- ours\s*$", inst, re.M)
assert re.search(r"^\s+RECOVERY_SUPER:\s*zst\b", s, re.M)
assert not re.search(r"^\s+RECOVERY_SUPER:\s*raw\b", s, re.M)
PY

check "README documents the shell installer option with Yudharn branding" \
    python3 - "$repo/README.md" <<'PY'
import sys
s = open(sys.argv[1], encoding="utf-8").read()
assert "`shell`" in s
assert "Yudharn" in s
assert "update-binary-shell.in" in s
assert "updater-script" not in s.split("What's inside the zip", 1)[1].split("## Building", 1)[0]
PY

# Build a tiny package fixture through the real write_recovery_pkg().
eval "$(sed -n '/^write_recovery_pkg()/,/^}/p' "$repo/scripts/port.sh")"
# shellcheck disable=SC2317
log() { :; }
# shellcheck disable=SC2317
ok() { :; }
# shellcheck disable=SC2317
die() { printf 'DIE %s\n' "$*" >&2; exit 1; }
# shellcheck disable=SC2317
in_list() { local x=$1 i; shift; for i in "$@"; do [[ $i == "$x" ]] && return 0; done; return 1; }

mkdir -p "$work/tools/bin/flash"
printf '#!/bin/sh\necho fake arm64 zstd\n' > "$work/tools/bin/flash/zstd"
chmod 0755 "$work/tools/bin/flash/zstd"

make_pkg() { # dir mode
    local dir=$1 mode=$2 p
    rm -rf "$dir"
    mkdir -p "$dir/images"
    for p in abl boot cust dtbo vbmeta vendor_boot; do
        printf 'IMG-%s\n' "$p" > "$dir/images/$p.img"
    done
    if [[ $mode == zst ]]; then
        printf 'ZSTD-SUPER\n' > "$dir/super.img.zst"
    else
        printf 'RAW-SUPER\n' > "$dir/images/super.img"
    fi
}

# shellcheck disable=SC2034  # globals consumed by write_recovery_pkg
build_pkg() { # dir mode version [style] [author]
    TARGET_DEVICE=marble
    SCRIPT_DIR="$repo/scripts"
    TOOLS_DIR="$work/tools"
    RECOVERY_SUPER=$2
    SUPER_SIZE=9663676416
    ANTI_VER=5
    RECOVERY_IMG=""
    ROM_AUTHOR=${5-Yudharn}
    write_recovery_pkg "$1" "$3" "${4:-ours}"
}

pkg="$work/pkg-shell"
make_pkg "$pkg" zst
check "write_recovery_pkg (shell, zst) builds the META-INF installer" \
    build_pkg "$pkg" zst "OS4.0.100.1.XPICNXM" shell
ub="$pkg/META-INF/com/google/android/update-binary"
check "generated update-binary is executable shell" \
    bash -c "test -x '$ub' && bash -n '$ub'"
check "shell zip has no updater-script" \
    test ! -e "$pkg/META-INF/com/google/android/updater-script"
check "generated update-binary substitutes every placeholder" \
    bash -c "! grep -q '@[A-Z_]*@' '$ub'"
check "generated update-binary has Yudharn branding and English messages" \
    bash -c "grep -q 'Script by Yudharn' '$ub' && grep -q 'ROM by Yudharn' '$ub' && grep -q 'Starting flash' '$ub' && grep -q 'Flash complete' '$ub'"
check "generated update-binary has no upstream author credits or Chinese text" \
    python3 - "$ub" <<'PY'
import sys
s = open(sys.argv[1], "rb").read()
assert all(b < 128 for b in s), "non-ASCII text in generated installer"
for banned in (b"BaSO" + b"4X", b"Flashh"):
    assert banned not in s, banned
PY
check "generated update-binary flashes the discovered A/B images" \
    bash -c "grep -q 'for partition in abl boot vendor_boot dtbo vbmeta; do' '$ub'"
check "empty RECOVERY_IMG: installer has FLASH_RECOVERY=false" \
    grep -qx 'FLASH_RECOVERY="false"' "$ub"
check "empty RECOVERY_IMG: installer skips recovery even if present" \
    bash -c "grep -q 'if \[ \"\$partition\" = \"recovery\" \] && \[ \"\$FLASH_RECOVERY\" != \"true\" \]' '$ub'"
check "empty RECOVERY_IMG: recovery is not in the A/B flash list" \
    bash -c "! grep -q 'for partition in .*recovery' '$ub'"
check "generated update-binary flashes cust as non-AB" \
    bash -c "grep -q 'for partition in cust; do' '$ub'"
check "shell installer clears the three cache directories after flashing" \
    grep -qx 'rm -rf /data/cache /data/dalvik-cache /data/system/package_cache' "$ub"
check "shell installer announces cache clearing before completion" \
    python3 - "$ub" <<'PY'
import sys
s = open(sys.argv[1], encoding="utf-8").read()
line = "rm -rf /data/cache /data/dalvik-cache /data/system/package_cache"
assert s.count(line) == 1, s.count(line)
assert s.count("Clearing cache") == 1
assert s.index("Flashing super partition") < s.index("Clearing cache") < s.index(line) < s.index("Flash complete")
PY

check "port.sh defines drop_recovery_when_unset" \
    grep -q '^drop_recovery_when_unset()' "$repo/scripts/port.sh"
check "empty RECOVERY_IMG removes recovery.img from the package" bash -c '
    set -euo pipefail
    eval "$(sed -n "/^drop_recovery_when_unset()/,/^}/p" "$1")"
    log() { :; }
    mkdir -p "$2/p/images"
    printf x > "$2/p/images/recovery.img"
    RECOVERY_IMG="" drop_recovery_when_unset "$2/p"
    test ! -e "$2/p/images/recovery.img"
' _ "$repo/scripts/port.sh" "$work"
check "set RECOVERY_IMG keeps recovery.img in the package" bash -c '
    set -euo pipefail
    eval "$(sed -n "/^drop_recovery_when_unset()/,/^}/p" "$1")"
    log() { :; }
    mkdir -p "$2/q/images"
    printf x > "$2/q/images/recovery.img"
    RECOVERY_IMG="https://example.com/recovery.img" drop_recovery_when_unset "$2/q"
    test -f "$2/q/images/recovery.img"
' _ "$repo/scripts/port.sh" "$work"
check "port.sh calls drop_recovery_when_unset in the packaging step" \
    grep -q '^    drop_recovery_when_unset "\$pkg"' "$repo/scripts/port.sh"
check "shell zst mode ships arm64 zstd at bin/zstd (not META-INF/zstd)" \
    bash -c "test -x '$pkg/bin/zstd' && cmp -s '$pkg/bin/zstd' '$work/tools/bin/flash/zstd' && test ! -e '$pkg/META-INF/zstd'"
check "shell zst mode keeps super.img.zst at the zip root" \
    bash -c "test -f '$pkg/super.img.zst' && test ! -e '$pkg/images/super.img'"
check "generated installer passes the data-wipe sanitizer with zero changes" \
    python3 - "$repo/scripts/installer_sanitize.py" "$pkg/META-INF" <<'PY'
import subprocess, sys
out = subprocess.check_output([sys.executable, sys.argv[1], sys.argv[2]], text=True)
assert out.strip().endswith("RESULT 0 0"), out
PY

pkg_empty="$work/pkg-empty-author"
make_pkg "$pkg_empty" zst
check "empty ROM_AUTHOR still keeps Yudharn branding in the installer" \
    build_pkg "$pkg_empty" zst "OS4.0.100.1.XPICNXM" shell ""
check "empty ROM_AUTHOR generated banner falls back to Yudharn" \
    bash -c "grep -q 'ROM by Yudharn' '$pkg_empty/META-INF/com/google/android/update-binary'"

pkg_raw="$work/pkg-shell-raw"
make_pkg "$pkg_raw" raw
check "shell raw mode still builds a valid installer" \
    build_pkg "$pkg_raw" raw "OS4.0.100.1.XPICNXM" shell
ub_raw="$pkg_raw/META-INF/com/google/android/update-binary"
check "shell raw installer is shell and has no bin/zstd dependency" \
    bash -c "bash -n '$ub_raw' && test ! -e '$pkg_raw/bin/zstd' && grep -q 'package_extract_file \"images/super.img\"' '$ub_raw'"

pkg_ours="$work/pkg-ours"
make_pkg "$pkg_ours" zst
check "legacy ours mode still keeps its updater-script and META-INF/zstd" \
    build_pkg "$pkg_ours" zst "OS4.0.100.1.XPICNXM" ours
check "legacy ours zip layout unchanged" \
    bash -c "test -f '$pkg_ours/META-INF/com/google/android/updater-script' && test -x '$pkg_ours/META-INF/zstd' && test ! -e '$pkg_ours/bin/zstd'"
check "legacy ours installer clears the three cache directories after flashing super" \
    python3 - "$pkg_ours/META-INF/com/google/android/update-binary" <<'PY'
import sys
s = open(sys.argv[1], encoding="utf-8").read()
line = "rm -rf /data/cache /data/dalvik-cache /data/system/package_cache"
assert s.count(line) == 1, s.count(line)
assert s.index("\nwrite_super\n") < s.index(line) < s.index('rm -rf "$TMPD"')
PY
check "legacy ours installer passes the data-wipe sanitizer with zero changes" \
    python3 - "$repo/scripts/installer_sanitize.py" "$pkg_ours/META-INF" <<'PY'
import subprocess, sys
out = subprocess.check_output([sys.executable, sys.argv[1], sys.argv[2]], text=True)
assert out.strip().endswith("RESULT 0 0"), out
PY

# sanitizer: bootloader lock/unlock + unsafe data/internal-storage wipes are neutralized,
# while the exact deliberate cache-directory cleanup is preserved
check "installer_sanitize neutralizes unsafe wipes but keeps exact cache cleanup" \
    python3 - "$repo/scripts/installer_sanitize.py" "$work/badmeta" <<'PY'
import os, subprocess, sys
meta = os.path.join(sys.argv[2], "META-INF")
d = os.path.join(meta, "com", "google", "android")
os.makedirs(d, exist_ok=True)
safe = "rm -rf /data/cache /data/dalvik-cache /data/system/package_cache"
shell = """#!/sbin/sh
rm -rf /data/cache/
rm -rf /data/system
rm -rf /sdcard/
rm -rf /data/media/0/
rm -rf /data/cache /data/dalvik-cache /data/system/package_cache
fastboot flashing lock
fastboot oem unlock
dd if=/dev/zero of=/dev/block/bootdevice/by-name/userdata bs=1M
mke2fs /dev/block/bootdevice/by-name/cache
"""
edify = """format("userdata");
wipe_cache();
delete_recursive("/sdcard/DCIM");
delete_recursive("/data/cache");
package_extract_file("images/userdata.img", "/dev/block/bootdevice/by-name/userdata");
run_program("/sbin/fastboot", "flashing", "lock");
"""
with open(os.path.join(d, "update-binary"), "w") as f:
    f.write(shell)
with open(os.path.join(d, "updater-script"), "w") as f:
    f.write(edify)
out = subprocess.check_output([sys.executable, sys.argv[1], meta], text=True)
assert out.strip().endswith("RESULT 14 0"), out
sh = open(os.path.join(d, "update-binary")).read()
ed = open(os.path.join(d, "updater-script")).read()
for bad in ("rm -rf /data/cache/", "rm -rf /data/system", "rm -rf /sdcard", "fastboot", "mke2fs", "dd if="):
    assert bad not in sh, (bad, sh)
assert sh.count(safe) == 1, sh
for bad in ("format(", "wipe_cache(", "delete_recursive(", "package_extract_file(", "run_program("):
    assert bad not in ed, (bad, ed)
assert "ifelse(true, \"\", \"\")" in ed
for out in (sh, ed):
    low = out.lower()
    assert "bootloader lock" not in low and "wipe step skipped" not in low, out
    assert "data/storage wipe" not in low, out
PY

check "validate workflow runs test_installer.sh" \
    grep -q 'bash tests/test_installer.sh' "$repo/.github/workflows/validate.yml"

exit "$fail"
