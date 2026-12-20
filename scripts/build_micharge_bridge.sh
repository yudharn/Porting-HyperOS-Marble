#!/usr/bin/env bash
# Build devices/marble/vendor/bin/hw/micharge-bridge from scripts/micharge_bridge.cpp.
#
# Requires an Android NDK r27+ (aarch64 clang + sysroot, API 31+). The build
# only links NDK stub libraries; the LLNDK/systemapi libbinder_ndk entry points
# are resolved at runtime with dlopen/dlsym in micharge_bridge.cpp.
#
# Usage: ANDROID_NDK=/path/to/android-ndk-r27c bash scripts/build_micharge_bridge.sh
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
ndk=${ANDROID_NDK:-${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}}
if [[ -z $ndk || ! -d $ndk ]]; then
    echo "android NDK not found; set ANDROID_NDK (e.g. ANDROID_NDK=\$HOME/android-ndk-r27c)" >&2
    exit 1
fi

host=linux-x86_64
cxx="$ndk/toolchains/llvm/prebuilt/$host/bin/aarch64-linux-android31-clang++"
strip="$ndk/toolchains/llvm/prebuilt/$host/bin/llvm-strip"
sysroot="$ndk/toolchains/llvm/prebuilt/$host/sysroot"
for f in "$cxx" "$strip" "$sysroot"; do
    [[ -e $f ]] || { echo "missing NDK component: $f" >&2; exit 1; }
done

out="$repo/devices/marble/vendor/bin/hw/micharge-bridge"
tmp=$(mktemp "${TMPDIR:-/tmp}/micharge-bridge.XXXXXX")
trap 'rm -f "$tmp"' EXIT
mkdir -p "$(dirname "$out")"

"$cxx" --target=aarch64-linux-android31 --sysroot="$sysroot" \
    -std=c++17 -O2 -fPIE -pie -Wall -Wextra -Werror \
    -static-libstdc++ \
    -o "$tmp" "$repo/scripts/micharge_bridge.cpp" \
    -lbinder_ndk -llog -ldl
chmod 0755 "$tmp"
"$strip" --strip-all "$tmp"
cp -f "$tmp" "$out"
chmod 0755 "$out"
rm -f "$tmp"
trap - EXIT
echo "built $out"
