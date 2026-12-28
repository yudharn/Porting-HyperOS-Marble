#!/usr/bin/env bash
# Regression test for extra_props (port_extras.sh).
#
# Issue #9: optional extra build.prop tweaks. EXTRA_PROPS defaults to off;
# true applies only the original 42 CraftyOS RC1.0 props (scheduler/affinity/
# minfree, perf HAL/input boost, audio HIFI/offload and haptics). The later
# Prop.txt additions, SkiaGL render props and runtime device tweaks are not
# applied; EXTRA_PROPS=all is kept as a compatibility alias for true.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

eval "$(sed -n '/^get_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^set_prop()/,/^}/p' "$repo/scripts/port.sh")"
SCRIPT_DIR="$repo/scripts"
export SCRIPT_DIR
# shellcheck source=../scripts/port_extras.sh
source "$repo/scripts/port_extras.sh"
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
export TARGET_DEVICE=marble

make_tree() { # root
    local root=$1
    mkdir -p "$root/system/system" "$root/system_ext/etc" "$root/product/etc" \
             "$root/mi_ext/etc" "$root/base/vendor" "$root/base/odm/etc"
    printf 'ro.build.version.sdk=37\nro.control_privapp_permissions=enforce\n' > "$root/system/system/build.prop"
    printf 'ro.product.test=1\npersist.miui.density_v2=480\npersist.sys.enable_templimit=true\nro.miui.affinity.sfui=0-5\n' \
        > "$root/product/etc/build.prop"
    printf 'ro.system_ext.test=1\n' > "$root/system_ext/etc/build.prop"
    printf 'ro.vendor.vendor_test=1\naaudio.mmap_policy=1\nro.surface_flinger.set_touch_timer_ms=200\n' \
        > "$root/base/vendor/build.prop"
    printf 'ro.odm.odm_test=1\n' > "$root/base/odm/etc/build.prop"
}

pp_props=(persist.sys.miui_animator_sched.sched_threads persist.sys.miui.sf_cores
    ro.miui.affinity.sfui ro.miui.affinity.sfre ro.miui.affinity.sfuireset
    persist.sys.minfree_def persist.sys.minfree_6g persist.sys.minfree_8g
    dalvik.vm.image-dex2oat-threads dalvik.vm.image-dex2oat-filter
    ro.audio.hifi persist.audio.hifi persist.audio.hifi.volume
    audio.offload.enable audio.offload.pcm.enable audio.offload.pcm.16bit.enable
    audio.offload.pcm.24bit.enable audio.offload.gapless.enabled aaudio.mmap_policy
    sys.haptic.media sys.haptic.lowPowerMode sys.haptic.onetrack)
pp_vals=(2 4-7 4-6 4-6 0-6 "73728,92160,110592,154832,482560,579072"
    "73728,92160,110592,258048,663552,903168" "73728,92160,110592,387072,1105920,1451520"
    8 speed true true 87 true true true true false 2 true true true)

vb_props=(vendor.mm.enable.qcom_parser persist.vendor.display.miui.composer_boost
    persist.vendor.qti.input_boost_freq persist.vendor.qti.input_boost_ms
    vendor.perf.gesture_fling_boost.enable persist.vendor.cpucore.device_level
    ro.vendor.qti.soc_name ro.vendor.qti.soc_model ro.vendor.audio.sfx.harmankardon
    ro.vendor.audio.speaker.surround.boost ro.vendor.audio.surround.support
    ro.vendor.audio.vocal.support ro.vendor.audio.bass.enhancer.enable
    ro.vendor.audio.virtualizer.enable ro.vendor.audio.volume.modeler.enable
    ro.vendor.audio.scenario.support ro.vendor.audio.voice.volume.boost
    ro.vendor.audio.ring.filter vendor.audio.offload.buffer.size.kb)
vb_vals=(16776951 "4-7" "0:1382400 4:1804800 7:2016000" 120 true 3 sm7475 SM7475
    1 110 true true true true true true none false 64)

# A: default is off -> files untouched
make_tree "$work/off"
mkdir -p "$work/off.before"
cp -a "$work/off/." "$work/off.before/"
P_FS="$work/off" B_FS="$work/off/base" extra_props >"$work/off.out" 2>&1
check "default off: product build.prop untouched" cmp -s "$work/off.before/product/etc/build.prop" "$work/off/product/etc/build.prop"
check "default off: vendor build.prop untouched" cmp -s "$work/off.before/base/vendor/build.prop" "$work/off/base/vendor/build.prop"
check "default off: logged" grep -q 'disabled' "$work/off.out"

# B: explicit off and unknown value -> untouched
make_tree "$work/no"
cp "$work/no/product/etc/build.prop" "$work/no.before.product"
P_FS="$work/no" B_FS="$work/no/base" EXTRA_PROPS=off extra_props >"$work/no.out" 2>&1
check "off: product untouched" cmp -s "$work/no.before.product" "$work/no/product/etc/build.prop"
P_FS="$work/no" B_FS="$work/no/base" EXTRA_PROPS=bogus extra_props >"$work/bogus.out" 2>&1
check "unknown value: warns and stays off" grep -q 'unknown (off|true)' "$work/bogus.out"
check "unknown value: product untouched" cmp -s "$work/no.before.product" "$work/no/product/etc/build.prop"

# C: true -> the safe subset lands in its partition, conflicts on kept keys corrected
make_tree "$work/on"
P_FS="$work/on" B_FS="$work/on/base" EXTRA_PROPS=true extra_props >"$work/on.out" 2>&1
i=0
for k in "${pp_props[@]}"; do
    check "product: $k=${pp_vals[$i]}" test "$(get_prop "$work/on/product/etc/build.prop" "$k")" = "${pp_vals[$i]}"
    i=$((i + 1))
done
i=0
for k in "${vb_props[@]}"; do
    check "vendor: $k=${vb_vals[$i]}" test "$(get_prop "$work/on/base/vendor/build.prop" "$k")" = "${vb_vals[$i]}"
    i=$((i + 1))
done
check "odm: haptic support" test "$(get_prop "$work/on/base/odm/etc/build.prop" ro.odm.mm.vibrator.audio_haptic_support)" = true
check "kept existing affinity prop corrected" test "$(get_prop "$work/on/product/etc/build.prop" ro.miui.affinity.sfui)" = 4-6
check "kept existing aaudio value corrected" test "$(get_prop "$work/on/base/vendor/build.prop" aaudio.mmap_policy)" = 2
check "unrelated product prop kept" grep -q '^ro.product.test=1$' "$work/on/product/etc/build.prop"
check "unrelated vendor prop kept" grep -q '^ro.vendor.vendor_test=1$' "$work/on/base/vendor/build.prop"
check "unrelated odm prop kept" grep -q '^ro.odm.odm_test=1$' "$work/on/base/odm/etc/build.prop"
check "Prop.txt audio addition not applied (product)" bash -c "! grep -q '^ro.audio.spatializer_enabled=' '$work/on/product/etc/build.prop'"
check "Prop.txt audio addition not applied (vendor)" bash -c "! grep -q '^persist.vendor.audio.hifi=' '$work/on/base/vendor/build.prop'"
check "Prop.txt offload addition not applied (product)" bash -c "! grep -q '^audio.offload.disable=' '$work/on/product/etc/build.prop'"
check "Prop.txt media addition not applied" bash -c "! grep -q '^ro.vendor.media.video.frc.support=' '$work/on/base/vendor/build.prop'"
check "Prop.txt Bluetooth addition not applied" bash -c "! grep -q '^bluetooth.profile.a2dp.source.enabled=' '$work/on/product/etc/build.prop'"
check "Prop.txt USB audio addition not applied" bash -c "! grep -q '^vendor.audio.usb.perio=' '$work/on/base/vendor/build.prop'"
check "Prop.txt UX addition not applied" bash -c "! grep -q '^view.scroll_friction=' '$work/on/product/etc/build.prop'"
check "Prop.txt dalvik addition not applied" bash -c "! grep -q '^persist.sys.dalvik.multithread=' '$work/on/product/etc/build.prop'"
check "SkiaGL renderer not applied" bash -c "! grep -q '^debug.hwui.renderer=' '$work/on/product/etc/build.prop'"
check "SkiaGL backend not applied" bash -c "! grep -q '^debug.renderengine.backend=' '$work/on/product/etc/build.prop'"
check "existing audio surround boost value preserved" test "$(get_prop "$work/on/base/vendor/build.prop" ro.vendor.audio.speaker.surround.boost)" = 110
check "existing offload gapless value preserved" test "$(get_prop "$work/on/product/etc/build.prop" audio.offload.gapless.enabled)" = false
check "applied count logged" grep -q 'extra props: 42 applied' "$work/on.out"
check "original-only behavior logged" grep -q 'original CraftyOS props only' "$work/on.out"

# D: the not-recommended / risky props are never written and keep their current values
check "privapp enforcement stays enforce" test "$(get_prop "$work/on/system/system/build.prop" ro.control_privapp_permissions)" = enforce
check "thermal limit stays true" test "$(get_prop "$work/on/product/etc/build.prop" persist.sys.enable_templimit)" = true
check "density stays 480" test "$(get_prop "$work/on/product/etc/build.prop" persist.miui.density_v2)" = 480
check "touch timer stays 200" test "$(get_prop "$work/on/base/vendor/build.prop" ro.surface_flinger.set_touch_timer_ms)" = 200
for k in debug.sf.hw debug.egl.hw debug.hwui.use_hint_manager debug.hwui.render_dirty_regions \
         debug.hwui.disable_vsync debug.sf.disable_client_composition_cache debug.sf.auto_latch_unsignaled \
         debug.sf.early.app.duration debug.sf.early.sf.duration debug.sf.late.app.duration debug.sf.late.sf.duration \
         vendor.debug.sf.dynamic_duration.switch vendor.debug.sf.dynamic_duration.app.decouple \
         vendor.debug.sf.dynamic_duration.sf.decouple vendor.debug.sf.fbthint vendor.debug.sf.validate_separate \
         persist.sys.shutdown.mode \
         ro.config.hw_quickpoweron vendor.display.enable_dpps_dynamic_fps \
         ro.vendor.display.cwb.supported ro.vendor.display.svi \
         vendor.display.enable_default_color_mode video.disable.ubwc audio.safemedia.bypass \
         ro.surface_flinger.set_idle_timer_ms ro.surface_flinger.set_display_power_timer_ms \
         ro.product.mod_device ro.mi.xms.version.incremental ro.miui.build.region \
         debug.config.media.video.frc.support debug.hwui.fps_limit \
         debug.hwui.force_hw_accel debug.hwui.render_thread persist.sys.hdr_enabled \
         ro.vendor.display.hdr.enabled persist.sys.background_blur_supported \
         persist.vendor.audio.safe.volume ro.config.nocheckin dalvik.vm.checkjni \
         ro.com.google.ime.theme_id; do
    check "excluded prop absent: $k" bash -c "! grep -qE '^${k//./\\.}=' '$work/on/product/etc/build.prop' '$work/on/system/system/build.prop' '$work/on/base/vendor/build.prop' '$work/on/base/odm/etc/build.prop'"
done

# E: a base without vendor build.prop skips vendor props and still applies product ones
make_tree "$work/nov"
rm -f "$work/nov/base/vendor/build.prop"
P_FS="$work/nov" B_FS="$work/nov/base" EXTRA_PROPS=true extra_props >"$work/nov.out" 2>&1
check "no vendor build.prop: warns" grep -q 'does not exist' "$work/nov.out"
check "no vendor build.prop: product prop still applied" test "$(get_prop "$work/nov/product/etc/build.prop" sys.haptic.media)" = true
check "no vendor build.prop: vendor prop skipped" bash -c "! grep -q 'vendor.audio.offload.buffer.size.kb' '$work/nov/product/etc/build.prop'"

# F: all is a compatibility alias for true and applies only the original 42
make_tree "$work/all"
P_FS="$work/all" B_FS="$work/all/base" EXTRA_PROPS=all extra_props >"$work/all.out" 2>&1
ap="$work/all/product/etc/build.prop"; av="$work/all/base/vendor/build.prop"
check "all: compatibility alias logs deprecation" grep -q 'EXTRA_PROPS=all is deprecated' "$work/all.out"
check "all: original prop applied" test "$(get_prop "$ap" ro.miui.affinity.sfui)" = 4-6
check "all: vendor original prop applied" test "$(get_prop "$av" vendor.mm.enable.qcom_parser)" = 16776951
check "all: count is 42" grep -q 'extra props: 42 applied' "$work/all.out"
check "all: count is not 255" bash -c "! grep -q 'extra props: 255 applied' '$work/all.out'"
check "all: SurfaceFlinger addition not applied" bash -c "! grep -q '^debug.sf.hw=' '$ap'"
check "all: HDR addition not applied" bash -c "! grep -q '^ro.surface_flinger.has_HDR_display=' '$ap'"
check "all: Dolby Vision addition not applied" bash -c "! grep -q '^ro.media.dolby_vision=' '$ap'"
check "all: blur addition not applied" bash -c "! grep -q '^persist.sys.background_blur_supported=' '$ap'"
check "all: absolute-volume addition not applied" bash -c "! grep -q '^persist.bluetooth.disableabsvol=' '$ap'"
check "all: USB config addition not applied" bash -c "! grep -q '^persist.sys.usb.config=' '$ap'"
check "all: checkjni addition not applied" bash -c "! grep -q '^dalvik.vm.checkjni=' '$ap'"
check "all: vendor video box addition not applied" bash -c "! grep -q '^ro.vendor.video_box.version=' '$av'"
check "all: SkiaGL renderer not applied" bash -c "! grep -q '^debug.hwui.renderer=' '$ap'"
check "all: logging prop absent" bash -c "! grep -q '^ro.miui.log_level=' '$ap'"
check "all: offline log prop absent" bash -c "! grep -q '^persist.sys.offlinelog.logcat=' '$ap'"
check "all: profiler prop absent" bash -c "! grep -q '^profiler.force_disable_ulog=' '$ap'"
check "all: nocheckin prop absent" bash -c "! grep -q '^ro.config.nocheckin=' '$ap'"
for k in debug.hwui.render_dirty_regions debug.hwui.disable_vsync debug.sf.disable_client_composition_cache \
         debug.sf.auto_latch_unsignaled debug.sf.early.app.duration debug.sf.early.sf.duration \
         debug.sf.late.app.duration debug.sf.late.sf.duration vendor.debug.sf.dynamic_duration.switch \
         vendor.debug.sf.dynamic_duration.app.decouple vendor.debug.sf.dynamic_duration.sf.decouple \
         vendor.debug.sf.fbthint vendor.debug.sf.validate_separate; do
    check "all: excluded prop absent: $k" bash -c "! grep -qE '^${k//./\\.}=' '$ap' '$av'"
done

exit "$fail"
