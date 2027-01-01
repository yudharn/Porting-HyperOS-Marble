#!/usr/bin/env bash
# Regression test for the optional native marble tools wiring:
#   - auto mode skips when the NDK/toolchain is missing
#   - with a toolchain, the AC-4 and Bluetooth bridge scripts get the right args
#   - true mode fails loudly without a toolchain, false mode always skips
#   - port.sh calls both and the workflow provides the NDK
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

mkdir -p "$work/scripts" "$work/work" "$work/base/vendor/lib" \
         "$work/base/vendor/etc/audio/sku_ukee_qssi" "$work/base/config" \
         "$work/base/images" "$work/port/system/system/apex" \
         "$work/port/product/etc" "$work/port/config" "$work/ndk" "$work/bin"
cat > "$work/tools_setup" <<'EOF'
EOF
mkdir -p "$work/tools/ac4_compat" \
         "$work/tools/bluetooth_audio_aidl_bridge/rom_integration"
cat > "$work/tools/ac4_compat/build.sh" <<'EOF'
#!/bin/sh
printf 'AC4 %s\n' "$*" >> "$CALLS"
EOF
cat > "$work/tools/bluetooth_audio_aidl_bridge/rom_integration/build_and_install.sh" <<'EOF'
#!/bin/sh
printf 'BT %s\n' "$*" >> "$CALLS"
printf 'BT_FW %s\n' "${FIRMWARE_IMAGES:-}" >> "$CALLS"
EOF
chmod +x "$work/tools/ac4_compat/build.sh" \
         "$work/tools/bluetooth_audio_aidl_bridge/rom_integration/build_and_install.sh"
CALLS="$work/calls"; export CALLS; : > "$CALLS"
NDK="$work/ndk"
CARGO="$work/bin/cargo"; SEVEN_ZIP="$work/bin/7z"
printf '#!/bin/sh\n' > "$CARGO"; printf '#!/bin/sh\n' > "$SEVEN_ZIP"; chmod +x "$CARGO" "$SEVEN_ZIP"
: > "$work/base/vendor/lib/libstagefright_soft_ac4dec.so"
: > "$work/base/vendor/etc/audio/sku_ukee_qssi/audio_policy_configuration.xml"
: > "$work/port/system/system/apex/com.android.bt.apex"
printf 'ro.build.version.sdk=37\n' > "$work/port/system/system/build.prop"
printf 'ro.audio.spatializer_enabled=false\nro.bluetooth.a2dp_offload.supported=false\n' \
    > "$work/port/product/etc/build.prop"

eval "$(sed -n '/^get_prop()/,/^}/p;/^set_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^native_marble_tools_mode()/,/^}/p;/^bluetooth_audio_props()/,/^}/p;/^bluetooth_audio_fix()/,/^}/p;/^ac4_compat_fix()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^set_port_prop()/,/^}/p' "$repo/scripts/port_extras.sh")"
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die()  { printf 'DIE %s\n' "$*" >&2; exit 1; }
is_true() { [[ ${1,,} == true || $1 == 1 || ${1,,} == yes ]]; }
# shellcheck disable=SC2034  # used by the eval'd port.sh functions
SCRIPT_DIR="$work/scripts"
# shellcheck disable=SC2034
WORK="$work/work"; B_FS="$work/base"; B_IMG="$work/base/images" \
    P_FS="$work/port"; export TARGET_DEVICE=marble

# --- auto without NDK: no native script is called
( NATIVE_MARBLE_TOOLS=auto ANDROID_NDK='' ac4_compat_fix ) > "$work/skip1.out" 2>&1
( NATIVE_MARBLE_TOOLS=auto ANDROID_NDK='' bluetooth_audio_fix ) > "$work/skip2.out" 2>&1
check "auto mode skips without NDK" test ! -s "$CALLS"
check "AC-4 skip is logged" grep -q 'ac4: skipped' "$work/skip1.out"
check "BT skip is logged" grep -q 'bt-audio: skipped' "$work/skip2.out"
check "BT skip leaves the audio props untouched" \
    grep -qx 'ro.audio.spatializer_enabled=false' "$work/port/product/etc/build.prop"

# --- with the toolchain: exact arguments
( NATIVE_MARBLE_TOOLS=auto ANDROID_NDK="$NDK" ac4_compat_fix ) > "$work/ac4.out" 2>&1
check "AC-4 build called with NDK, vendor root, SDK and device" \
    grep -qxF "AC4 $NDK $B_FS/vendor 37 marble" "$CALLS"
check "AC-4 success logged" grep -q 'ac4: Dolby AC-4 decoder kept' "$work/ac4.out"

( NATIVE_MARBLE_TOOLS=auto ANDROID_NDK="$NDK" CARGO="$CARGO" SEVEN_ZIP="$SEVEN_ZIP" \
  bluetooth_audio_fix ) > "$work/bt.out" 2>&1
check "BT build called with all roots and the toolchain" \
    grep -qxF "BT $NDK $CARGO $SEVEN_ZIP $B_FS $P_FS/system/system $P_FS/config marble" "$CALLS"
check "BT build receives the base images directory for bluetooth.img" \
    grep -qxF "BT_FW $B_IMG" "$CALLS"
check "BT success logged" grep -q 'bt-audio: Bluetooth Audio AIDL bridge installed' "$work/bt.out"
check "BT spatializer prop applied" \
    grep -qx 'ro.audio.spatializer_enabled=true' "$P_FS/product/etc/build.prop"
check "BT binaural spatializer prop applied" \
    grep -qx 'ro.audio.stereo_spatialization_binaural_enabled=true' "$P_FS/product/etc/build.prop"
check "BT A2DP offload prop applied" \
    grep -qx 'ro.bluetooth.a2dp_offload.supported=true' "$P_FS/product/etc/build.prop"
check "BT A2DP offload codec cap applied" \
    grep -qx 'persist.bluetooth.a2dp_offload.cap=aptx-aptxhd-ldac' "$P_FS/product/etc/build.prop"
check "BT MIHC disabled" \
    grep -qx 'persist.bluetooth.disable.mihc=true' "$P_FS/product/etc/build.prop"
check "BT LE Audio offload disabled" \
    grep -qx 'ro.bluetooth.leaudio_offload.supported=false' "$P_FS/product/etc/build.prop"

# --- false always skips, true requires the toolchain
: > "$CALLS"
( NATIVE_MARBLE_TOOLS=false ANDROID_NDK="$NDK" ac4_compat_fix ) > "$work/off.out" 2>&1
check "false mode skips even with the NDK" test ! -s "$CALLS"
check "false mode is logged" grep -q 'NATIVE_MARBLE_TOOLS=false' "$work/off.out"
if ( NATIVE_MARBLE_TOOLS=true ANDROID_NDK='' ac4_compat_fix ) > "$work/die.out" 2>&1; then
    echo "FAIL: true mode without NDK fails loudly"; fail=1
else
    echo "ok: true mode without NDK fails loudly"
fi
check "true mode error names ANDROID_NDK" grep -q 'ANDROID_NDK is required' "$work/die.out"

# --- prerequisites missing: skip in auto mode
rm -f "$work/port/system/system/apex/com.android.bt.apex"
( NATIVE_MARBLE_TOOLS=auto ANDROID_NDK="$NDK" CARGO="$CARGO" SEVEN_ZIP="$SEVEN_ZIP" \
  bluetooth_audio_fix ) > "$work/nobt.out" 2>&1
check "no donor BT APEX: skipped" grep -q 'no system/apex/com.android.bt.apex' "$work/nobt.out"

# --- wiring
check "port.sh calls bluetooth_audio_fix" grep -q '^    bluetooth_audio_fix' "$repo/scripts/port.sh"
check "port.sh calls ac4_compat_fix" grep -q '^    ac4_compat_fix' "$repo/scripts/port.sh"
check "port.sh defaults NATIVE_MARBLE_TOOLS to auto" \
    grep -q '^NATIVE_MARBLE_TOOLS=${NATIVE_MARBLE_TOOLS:-auto}' "$repo/scripts/port.sh"
check "port workflow sets up the NDK" \
    grep -q 'nttld/setup-ndk@' "$repo/.github/workflows/port-hyperos.yml"
check "port workflow passes ANDROID_NDK" \
    grep -qF 'ANDROID_NDK: ${{ steps.setup-ndk.outputs.ndk-path }}' "$repo/.github/workflows/port-hyperos.yml"
check "port workflow installs 7z" grep -q 'p7zip-full' "$repo/.github/workflows/port-hyperos.yml"
check "port workflow installs patchelf" grep -q 'patchelf' "$repo/.github/workflows/port-hyperos.yml"
check "port workflow adds the Rust Android target" \
    grep -q 'rustup target add aarch64-linux-android' "$repo/.github/workflows/port-hyperos.yml"

exit "$fail"
