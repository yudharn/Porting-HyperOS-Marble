#!/usr/bin/env bash
# Build devices/marble/vendor/bin/hw/run-with-libs from scripts/run_with_libs.c.
#
# Requires an Android NDK r27+ (aarch64 clang + sysroot, API 31+).
#
# Usage: ANDROID_NDK=/path/to/android-ndk-r27c bash scripts/build_run_with_libs.sh
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
ndk=${ANDROID_NDK:-${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}}
if [[ -z $ndk || ! -d $ndk ]]; then
    echo "android NDK not found; set ANDROID_NDK (e.g. ANDROID_NDK=\$HOME/android-ndk-r27c)" >&2
    exit 1
fi

host=linux-x86_64
cc="$ndk/toolchains/llvm/prebuilt/$host/bin/aarch64-linux-android31-clang"
strip="$ndk/toolchains/llvm/prebuilt/$host/bin/llvm-strip"
sysroot="$ndk/toolchains/llvm/prebuilt/$host/sysroot"
for f in "$cc" "$strip" "$sysroot"; do
    [[ -e $f ]] || { echo "missing NDK component: $f" >&2; exit 1; }
done

out="$repo/devices/marble/vendor/bin/hw/run-with-libs"
tmp=$(mktemp "${TMPDIR:-/tmp}/run-with-libs.XXXXXX")
trap 'rm -f "$tmp"' EXIT
mkdir -p "$(dirname "$out")"

"$cc" --target=aarch64-linux-android31 --sysroot="$sysroot" \
    -Os -fPIE -pie -Wall -Wextra -Werror \
    -o "$tmp" "$repo/scripts/run_with_libs.c"
chmod 0755 "$tmp"
"$strip" --strip-all "$tmp"
cp -f "$tmp" "$out"
chmod 0755 "$out"
rm -f "$tmp"
trap - EXIT
echo "built $out"
