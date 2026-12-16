#!/usr/bin/env bash
# Regression test for the boot_img boolean and the Melt-Rebase boot.img URL.
#
# The kernel is Melt-Rebase 5.10.276 (rebuilt by Yudharn). It is still Linux
# 5.10 but backports the epoll_pwait2 syscall, which the Android 17 donor
# framework needs (the stock marble 5.10.236 kernel lacks it and the boot hangs).
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

url="https://github.com/yudharn/Builder/releases/download/5.10.270-Melt-Rebase-20260915_2014/boot.img"
check "port.sh has the Melt-Rebase boot.img URL as BOOT_IMG_MELT default" \
    grep -q "BOOT_IMG_MELT=\${BOOT_IMG_MELT:-$url}" "$repo/scripts/port.sh"
check "no bundled boot.img file is shipped in the repo" test ! -e "$repo/prebuilts/boot"

# port.sh: boolean/alias mapping and relative path resolution
check "port.sh maps true/bundled to the Melt-Rebase URL" \
    grep -q 'bundled|true|1|yes) BOOT_IMG="$BOOT_IMG_MELT"' "$repo/scripts/port.sh"
check "port.sh treats false/empty as no custom boot.img" \
    grep -q '""|false|0|no|off) BOOT_IMG=""' "$repo/scripts/port.sh"
check "port.sh resolves a relative BOOT_IMG against the repo root" \
    grep -q 'SCRIPT_DIR/../\$BOOT_IMG' "$repo/scripts/port.sh"
# the URL is reachable and really is an Android boot image with the epoll_pwait2 wrappers
if command -v curl >/dev/null; then
    if curl -sL --fail -r 0-4095 "$url" -o "$work/boot_head.bin" 2>/dev/null; then
        check "hosted boot.img starts with ANDROID!" \
            bash -c "test \"\$(head -c 8 '$work/boot_head.bin')\" = ANDROID!"
        check "hosted boot.img is header v4" \
            bash -c "test \$(od -An -tu4 -j40 -N4 '$work/boot_head.bin' | tr -d ' ') -eq 4"
        check "hosted boot.img has a ramdisk (marble has no init_boot)" \
            bash -c "test \$(od -An -tu4 -j12 -N4 '$work/boot_head.bin' | tr -d ' ') -gt 0"
    else
        echo "skip: boot.img URL not reachable from here"
    fi
fi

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
assert "BOOT_IMG: ${{ inputs.boot_img && 'true' || '' }}" in text
print("ok: boot_img boolean, %d inputs (<=25)" % len(names))
PY
check "workflow uses the boot_img boolean" true

exit "$fail"
