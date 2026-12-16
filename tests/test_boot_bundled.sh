#!/usr/bin/env bash
# Regression test for the bundled boot.img (prebuilts/boot/boot.img) and the
# boot_img boolean that selects it.
#
# The bundled kernel is Melt-Rebase 5.10.276 (rebuilt by Yudharn). It is still
# Linux 5.10 but backports the epoll_pwait2 syscall, which the Android 17 donor
# framework needs (the stock marble 5.10.236 kernel lacks it and the boot hangs).
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

boot="$repo/prebuilts/boot/boot.img"
check "bundled boot.img exists" test -s "$boot"
# GitHub rejects files over 100 MB, the original dump was 192 MB
check "bundled boot.img is under GitHub's 100 MB file limit" \
    bash -c "test \$(stat -c%s '$boot') -lt 100000000"

# header: ANDROID! magic, header v4, ramdisk present (marble has no init_boot)
check "bundled boot.img is an Android boot image" \
    bash -c "test \"\$(head -c 8 '$boot')\" = ANDROID!"
check "bundled boot.img is header v4" \
    bash -c "test \$(od -An -tu4 -j40 -N4 '$boot' | tr -d ' ') -eq 4"
check "bundled boot.img has a ramdisk" \
    bash -c "test \$(od -An -tu4 -j12 -N4 '$boot' | tr -d ' ') -gt 0"

# kernel: Melt-Rebase 5.10.276 and the epoll_pwait2 syscall wrappers
strings -n 8 "$boot" > "$work/strings.txt" 2>/dev/null || true
check "kernel is Melt-Rebase 5.10.276" \
    grep -q 'Linux version 5\.10\.276-Melt-Rebase' "$work/strings.txt"
check "kernel provides __arm64_sys_epoll_pwait2" \
    grep -qx '__arm64_sys_epoll_pwait2' "$work/strings.txt"
check "kernel provides the compat __arm64_compat_sys_epoll_pwait2" \
    grep -qx '__arm64_compat_sys_epoll_pwait2' "$work/strings.txt"

# port.sh: boolean/alias mapping and relative repo path resolution
check "port.sh maps true/bundled to the repo boot.img" \
    grep -q 'bundled|true|1|yes) BOOT_IMG="$SCRIPT_DIR/../prebuilts/boot/boot.img"' "$repo/scripts/port.sh"
check "port.sh treats false/empty as no custom boot.img" \
    grep -q '""|false|0|no|off) BOOT_IMG=""' "$repo/scripts/port.sh"
check "port.sh resolves a relative BOOT_IMG against the repo root" \
    grep -q 'SCRIPT_DIR/../\$BOOT_IMG' "$repo/scripts/port.sh"

# workflow: boolean boot_img input, no boot_img_url, input cap respected
python3 - "$repo/.github/workflows/port-hyperos.yml" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
block = text.split("  workflow_dispatch:", 1)[1].split("\npermissions:", 1)[0]
names = re.findall(r"^      ([A-Za-z0-9_-]+):\s*$", block, re.M)
assert len(names) <= 25, "workflow_dispatch inputs = %d (>25): %s" % (len(names), names)
assert "boot_img" in names, names
assert "boot_img_url" not in names, names
assert re.search(r"^      boot_img:\n(?:        .*\n)*?        type: boolean", block, re.M), "boot_img must be boolean"
assert "BOOT_IMG: ${{ inputs.boot_img && 'prebuilts/boot/boot.img' || '' }}" in text
print("ok: boot_img boolean, %d inputs (<=25)" % len(names))
PY
check "workflow uses the boot_img boolean" true

exit "$fail"
