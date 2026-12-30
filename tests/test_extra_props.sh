#!/usr/bin/env bash
# Regression test for extra_props (port_extras.sh).
#
# Issue #9: optional extra build.prop tweaks. EXTRA_PROPS defaults to off;
# true applies 215 Extra Prop props: the 33 base props plus the 106 props from
# the requested attached build.prop list plus the 76 audio and Bluetooth props
# from the attached system.prop list. Battery-draining CPU/SurfaceFlinger/
# input/fling/composer boost props and vendor.audio.hal.output.suspend.supported
# are omitted. The Vulkan UI render prop is replaced by the SkiaGL render props;
# runtime device tweaks are not applied; EXTRA_PROPS=all is kept as a
# compatibility alias for true.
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
    printf 'ro.product.test=1\npersist.miui.density_v2=480\npersist.sys.enable_templimit=false\nro.miui.affinity.sfui=0-5\n' \
        > "$root/product/etc/build.prop"
    printf 'ro.system_ext.test=1\n' > "$root/system_ext/etc/build.prop"
    printf 'ro.vendor.vendor_test=1\naaudio.mmap_policy=1\nro.surface_flinger.set_touch_timer_ms=200\n' \
        > "$root/base/vendor/build.prop"
    printf 'ro.odm.odm_test=1\n' > "$root/base/odm/etc/build.prop"
}

pp_props=(persist.sys.miui_animator_sched.sched_threads
    persist.sys.minfree_def persist.sys.minfree_6g persist.sys.minfree_8g
    dalvik.vm.image-dex2oat-threads dalvik.vm.image-dex2oat-filter
    ro.audio.hifi persist.audio.hifi persist.audio.hifi.volume
    audio.offload.enable audio.offload.pcm.enable audio.offload.pcm.16bit.enable
    audio.offload.pcm.24bit.enable audio.offload.gapless.enabled aaudio.mmap_policy
    sys.haptic.media sys.haptic.lowPowerMode sys.haptic.onetrack)
pp_vals=(2 "73728,92160,110592,154832,482560,579072"
    "73728,92160,110592,258048,663552,903168" "73728,92160,110592,387072,1105920,1451520"
    8 speed true true 87 true true true true true 2 true true true)

vb_props=(vendor.mm.enable.qcom_parser
    ro.vendor.qti.soc_name ro.vendor.qti.soc_model ro.vendor.audio.sfx.harmankardon
    ro.vendor.audio.speaker.surround.boost ro.vendor.audio.surround.support
    ro.vendor.audio.vocal.support ro.vendor.audio.bass.enhancer.enable
    ro.vendor.audio.virtualizer.enable ro.vendor.audio.volume.modeler.enable
    ro.vendor.audio.scenario.support ro.vendor.audio.voice.volume.boost
    ro.vendor.audio.ring.filter vendor.audio.offload.buffer.size.kb)
vb_vals=(16776951 sm7475 SM7475
    true 110 true true true true true true none false 64)

added_pp_props=(
    persist.miui.density_v2 ro.sf.lcd_density persist.sys.powmillet.enable
    persist.sys.brightmillet.enable persist.sys.millet.handshake persist.sys.millet.newversion
    ro.millet.netlink persist.sys.offlinelog.kernel persist.sys.offlinelog.logcat
    persist.sys.offlinelog.logcatkernel ro.logdumpd.enabled ro.lmk.debug ro.kernel.android.checkjni
    ro.kernel.checkjni sys.miui.ndcd persist.logd.limit persist.logd.size persist.logd.size.crash
    persist.logd.size.radio persist.logd.size.system persist.mm.enable.prefetch log.tag.stats_log ro.logd.size
    ro.logd.size.stats
    persist.sys.debug.enable_scout_memory_monitor persist.sys.debug.enable_scout_memory_resume
    persist.sys.debug.scout_memory_disable_kgsl persist.sys.scout_dumpbysocket persist.sys.scout_binder_gki
    persist.sys.device_config_gki persist.sys.mmms.lowmem.wmark.boost.factor persist.sys.mms.compact_enable
    persist.sys.spc.enabled persist.sys.spc.gamepay.protect.enabled persist.sys.use_mi_new_strategy
    persist.sys.mmms.switch persist.sys.mms.bg_apps_limit persist.sys.mmms.throttled.thread
    persist.sys.spc.protect.critical.count persist.miui.miperf.enable ro.miui.notch persist.miui.extm.enable
    persist.miui.extm.version persist.lm.em.per_flush_quota_low persist.lm.em.per_flush_quota_medium
    persist.lm.em.per_flush_quota_high persist.lm.em.flush_zram_usedrate persist.em.low_flush_level
    persist.em.medium_flush_level persist.em.high_flush_level persist.sys.use_boot_compact
    persist.sys.stability.abreuse_status persist.sys.enable_templimit ro.miui.vicegwsd ro.display.screen_type
    persist.sys.smartpower.display.enable persist.sys.testTrimMemActivityBg.wk.enable
    persist.sys.extra_buffer_num persist.sys.memory_standard.enable persist.sys.expend_heap_size
    persist.sys.expend_min_ram_limit persist.sys.memory_standard.appheap.enable
    persist.sys.memory_standard.handle.time persist.sys.smartpower.display_camera_fps_enable
    bluetooth.profile.asha.central.enabled persist.sys.adoptable persist.sys.xring_extm.enable
    persist.miui.extm.dm_opt.enable persist.sys.umms persist.sys.mms.ufs_swap persist.sys.umms.v2
    persist.sys.mimd.reclaim.enable persist.lm.em.flush_interval_limit persist.sys.stability.swapEnable
    persist.sys.mmms.pre.previous.memavailable.thread persist.sys.mmms.lower.pre.previous.memavailable.thread
    persist.sys.mmms.file.thrashing.percentage persist.miui.dexopt.first_use dalvik.vm.enable_pr_dexopt
    dalvik.vm.boot-dex2oat-cpu-set dalvik.vm.background-dex2oat-cpu-set
    media.stagefright.thumbnail.prefer_hw_codecs
    ro.display.enable_pwm_switch debug.hwui.renderer debug.renderengine.backend persist.iorapd.log.verbose
    persist.sys.stability.PrereadEnable persist.sys.stability.PtePrereadEnable ro.sf.support_privacy_shield
    audio.offload.disable audio.deep_buffer.media audio.safx.pbe.enabled
    audio.safx.pbe.hd ro.audio.samplerate af.fast_track_multiplier
    audio.offload.video audio.offload.track.enable audio.offload.pcm.32bit.enable
    aaudio.mmap_exclusive_policy aaudio.hw_burst_min_usec ro.audio.flinger_standby_time_ms
    ro.audio.monitorRotation audio.offload.min.duration.secs ro.audio.spatializer_enabled
    persist.bluetooth.a2dp_ldac.default_quality_mode persist.bluetooth.opus.enabled bluetooth.profile.a2dp.source.enabled
    bluetooth.profile.bap.broadcast.assist.enabled bluetooth.profile.bap.broadcast.source.enabled bluetooth.profile.bap.unicast.client.enabled
    bluetooth.profile.ccp.server.enabled bluetooth.profile.csip.set_coordinator.enabled bluetooth.profile.hap.client.enabled
    bluetooth.profile.mcp.server.enabled bluetooth.profile.vcp.controller.enabled persist.bluetooth.a2dp_aac_abr.enable
    persist.bluetooth.bluetooth_audio_hal.disabled persist.bluetooth.dualconnection.supported persist.bt.a2dp.aac_disable
    persist.bt.a2dp.aptx_hd_disable persist.bt.power.down persist.bt.sbc_hd_enabled
    persist.service.btui.use_aptx persist.sys.fflag.override.settings_bluetooth_hearing_aid persist.bluetooth.a2dp_aac.vbr_supported
)
added_pp_vals=(
    "440" "440" "true" "true" "true" "true" "30" "false" "false" "false" "0" "false" "0" "0" "off"
    "OFF" "65536" "1M" "1M" "1M" "false" "OFF" "64K" "64K" "true" "true" "true" "true" "true"
    "true" "1" "true" "true" "true" "true" "true" "96" "8960" "2" "true" "1" "1" "3.0" "20000" "12000" "8000"
    "30" "5" "4" "3" "true" "on" "true" "true" "1" "true" "true" "1" "true" "268435456" "4" "true" "300000"
    "true" "true" "force_off" "false" "true" "false" "false" "false" "false" "1000" "true" "171520" "171520"
    "20" "true" "true" "0,1,2,3,4,5,6,7" "0,1,2,3,4,5,6,7" "false" "false" "skiagl" "skiaglthreaded" "false"
    "false" "false" "false"
    "false" "true" "true" "true" "192000" "1" "true" "true" "true" "2"
    "2000" "3000" "true" "15" "true" "0" "true" "true" "true" "true"
    "true" "true" "true" "true" "true" "true" "false" "false" "true" "false"
    "false" "false" "1" "1" "true" "true"
)
added_vb_props=(
    persist.vendor.qcom.bluetooth.aptxadaptiver2_2_support ro.vendor.audio.voip.assistant
    ro.vendor.audio.voiceopti vendor.bluetooth.startbtlogger ro.vendor.radio.5g
    ro.vendor.radio.features_common persist.vendor.radio.enable_temp_dds ro.vendor.radio.fastdormancy
    ro.vendor.audio.game.effect ro.vendor.audio.clean_speaker persist.vendor.gnss.hpLocSetUI
    persist.vendor.accelerate.charge ro.vendor.nfc.dispatch_optim ro.vendor.audio.fweffect
    ro.vendor.audio.bose.effect.enable ro.vendor.nfc.mitouch ro.vendor.audio.soundtrigger.wakeupword
    persist.vendor.audio.hifi persist.vendor.audio.hifi.mode persist.vendor.audio.hifi.volume
    persist.vendor.audio.hires persist.vendor.audio.spk.stereo persist.vendor.audio.spk.stereo.wide
    persist.vendor.audio.spk.stereo.virtualizer persist.vendor.audio.spk.surround.enable persist.vendor.audio.spk.stage.width
    persist.vendor.audio.spk.stage.depth persist.vendor.audio.drc.enable persist.vendor.audio.drc.mode
    persist.vendor.audio.drc.boost persist.vendor.audio.adaptive.drc persist.vendor.audio.limiter.enable
    persist.vendor.audio.noise.reduction persist.vendor.audio.anti.distortion persist.vendor.audio.hw.resample.quality
    ro.vendor.audio.sdk.fluencetype persist.vendor.audio.sys.a2h_delay_for_a2dp
    persist.vendor.bluetooth.prefferedrole persist.vendor.bt.a2dp.aac_whitelist persist.vendor.bt.splita2dp.44_1_war
    persist.vendor.btstack.enable.lpa persist.vendor.qcom.bluetooth.a2dp_mcast_test.enabled persist.vendor.qcom.bluetooth.aac_frm_ctl.enabled
    persist.vendor.qcom.bluetooth.aac_vbr_ctl.enabled persist.vendor.qcom.bluetooth.aptxadaptiver2_1_support persist.vendor.qcom.bluetooth.dualmode_transport_support
    persist.vendor.qcom.bluetooth.enable.swb persist.vendor.qcom.bluetooth.enable.swbpm persist.vendor.qcom.bluetooth.lossless_aptx_adaptive_le.enabled
    persist.vendor.qcom.bluetooth.twsp_state.enabled ro.vendor.audio.btsamplerate.adaptive ro.vendor.bluetooth.csip_qti
    vendor.bluetooth.ldac.abr vendor.media.audiohal.btwbs vendor.btstack.absolute_volume
    persist.vendor.btstack.absolute_volume persist.vendor.btstack.absvolfeature
)
added_vb_vals=(
    "true" "false" "false" "false" "3" "3" "true" "true" "true" "true" "1" "true" "2" "true" "true" "1" "2"
    "true" "1" "1" "true" "1" "1" "1" "1" "5" "3"
    "true" "2" "5" "true" "false" "true" "true" "5" "fluencepro"
    "50" "master" "false" "true" "false" "false" "true" "true" "true" "true"
    "true" "true" "true" "false" "true" "true" "false" "true" "false" "false"
    "false"
)
added_odm_props=(
)
added_odm_vals=(
)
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

# C: true -> the 215 props land in their partitions, conflicts on kept keys corrected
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
i=0
for k in "${added_pp_props[@]}"; do
    check "added product: $k=${added_pp_vals[$i]}" test "$(get_prop "$work/on/product/etc/build.prop" "$k")" = "${added_pp_vals[$i]}"
    i=$((i + 1))
done
i=0
for k in "${added_vb_props[@]}"; do
    check "added vendor: $k=${added_vb_vals[$i]}" test "$(get_prop "$work/on/base/vendor/build.prop" "$k")" = "${added_vb_vals[$i]}"
    i=$((i + 1))
done
i=0
for k in "${added_odm_props[@]}"; do
    check "added odm: $k=${added_odm_vals[$i]}" test "$(get_prop "$work/on/base/odm/etc/build.prop" "$k")" = "${added_odm_vals[$i]}"
    i=$((i + 1))
done
check "odm: haptic support" test "$(get_prop "$work/on/base/odm/etc/build.prop" ro.odm.mm.vibrator.audio_haptic_support)" = true
check "excluded affinity boost prop untouched" test "$(get_prop "$work/on/product/etc/build.prop" ro.miui.affinity.sfui)" = 0-5
check "kept existing aaudio value corrected" test "$(get_prop "$work/on/base/vendor/build.prop" aaudio.mmap_policy)" = 2
check "unrelated product prop kept" grep -q '^ro.product.test=1$' "$work/on/product/etc/build.prop"
check "unrelated vendor prop kept" grep -q '^ro.vendor.vendor_test=1$' "$work/on/base/vendor/build.prop"
check "unrelated odm prop kept" grep -q '^ro.odm.odm_test=1$' "$work/on/base/odm/etc/build.prop"
check "system.prop audio addition applied (product)" test "$(get_prop "$work/on/product/etc/build.prop" ro.audio.spatializer_enabled)" = true
check "system.prop audio addition applied (vendor)" test "$(get_prop "$work/on/base/vendor/build.prop" persist.vendor.audio.hifi)" = true
check "system.prop offload addition applied (product)" test "$(get_prop "$work/on/product/etc/build.prop" audio.offload.disable)" = false
check "Prop.txt media addition not applied" bash -c "! grep -q '^ro.vendor.media.video.frc.support=' '$work/on/base/vendor/build.prop'"
check "system.prop Bluetooth addition applied" test "$(get_prop "$work/on/product/etc/build.prop" bluetooth.profile.a2dp.source.enabled)" = true
check "Prop.txt USB audio addition not applied" bash -c "! grep -q '^vendor.audio.usb.perio=' '$work/on/base/vendor/build.prop'"
check "Prop.txt UX addition not applied" bash -c "! grep -q '^view.scroll_friction=' '$work/on/product/etc/build.prop'"
check "Prop.txt dalvik addition not applied" bash -c "! grep -q '^persist.sys.dalvik.multithread=' '$work/on/product/etc/build.prop'"
check "SkiaGL renderer applied" test "$(get_prop "$work/on/product/etc/build.prop" debug.hwui.renderer)" = skiagl
check "SkiaGL backend applied" test "$(get_prop "$work/on/product/etc/build.prop" debug.renderengine.backend)" = skiaglthreaded
check "Vulkan UI renderer removed" bash -c "! grep -q '^ro.hwui.use_vulkan=' '$work/on/product/etc/build.prop'"
check "existing audio surround boost value preserved" test "$(get_prop "$work/on/base/vendor/build.prop" ro.vendor.audio.speaker.surround.boost)" = 110
check "existing offload gapless overridden by system.prop" test "$(get_prop "$work/on/product/etc/build.prop" audio.offload.gapless.enabled)" = true
check "duplicate flush levels use last value (low)" test "$(get_prop "$work/on/product/etc/build.prop" persist.em.low_flush_level)" = 5
check "duplicate flush levels use last value (medium)" test "$(get_prop "$work/on/product/etc/build.prop" persist.em.medium_flush_level)" = 4
check "duplicate flush levels use last value (high)" test "$(get_prop "$work/on/product/etc/build.prop" persist.em.high_flush_level)" = 3
check "added vendor prop not written to product" bash -c "! grep -q '^ro.vendor.audio.game.effect=' '$work/on/product/etc/build.prop'"
check "added product prop not written to vendor" bash -c "! grep -q '^persist.miui.density_v2=' '$work/on/base/vendor/build.prop'"
check "applied count logged" grep -q 'extra props: 215 applied' "$work/on.out"
check "old count not logged" bash -c "! grep -qE 'extra props: (229|236) applied' '$work/on.out'"
check "Extra Prop behavior logged" grep -q 'Extra Prop applied (base + attached build.prop/system.prop lists)' "$work/on.out"
check "system.prop audio vendor prop applied" test "$(get_prop "$work/on/base/vendor/build.prop" persist.vendor.audio.hifi)" = true
check "system.prop product prop applied" test "$(get_prop "$work/on/product/etc/build.prop" audio.offload.disable)" = false
check "system.prop Bluetooth vendor prop applied" test "$(get_prop "$work/on/base/vendor/build.prop" persist.vendor.qcom.bluetooth.enable.swb)" = true
check "system.prop Bluetooth product prop applied" test "$(get_prop "$work/on/product/etc/build.prop" bluetooth.profile.mcp.server.enabled)" = true

# D: the not-recommended / risky props are never written and keep their current values
check "privapp enforcement stays enforce" test "$(get_prop "$work/on/system/system/build.prop" ro.control_privapp_permissions)" = enforce
check "thermal limit applied" test "$(get_prop "$work/on/product/etc/build.prop" persist.sys.enable_templimit)" = true
check "density applied" test "$(get_prop "$work/on/product/etc/build.prop" persist.miui.density_v2)" = 440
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
         ro.com.google.ime.theme_id debug.sqlite.wal.syncmode debug.sqlite.journalmode \
         ro.hwui.use_vulkan persist.sys.miui.sf_cores ro.miui.affinity.sfre ro.miui.affinity.sfuireset \
         ro.miui.surfaceflinger_affinity persist.vendor.display.miui.composer_boost \
         persist.vendor.qti.input_boost_freq persist.vendor.qti.input_boost_ms \
         vendor.perf.gesture_fling_boost.enable persist.vendor.cpucore.device_level \
         persist.sys.first.frame.accelerates persist.sys.miui_animator_sched.bigcores \
         persist.sys.miui_animator_sched.big_prime_cores vendor.audio.hal.output.suspend.supported; do
    check "excluded prop absent: $k" bash -c "! grep -qE '^${k//./\\.}=' '$work/on/product/etc/build.prop' '$work/on/system/system/build.prop' '$work/on/base/vendor/build.prop' '$work/on/base/odm/etc/build.prop'"
done

# E: a base without vendor build.prop skips vendor props and still applies product ones
make_tree "$work/nov"
rm -f "$work/nov/base/vendor/build.prop"
P_FS="$work/nov" B_FS="$work/nov/base" EXTRA_PROPS=true extra_props >"$work/nov.out" 2>&1
check "no vendor build.prop: warns" grep -q 'does not exist' "$work/nov.out"
check "no vendor build.prop: product prop still applied" test "$(get_prop "$work/nov/product/etc/build.prop" sys.haptic.media)" = true
check "no vendor build.prop: vendor prop skipped" bash -c "! grep -q 'vendor.audio.offload.buffer.size.kb' '$work/nov/product/etc/build.prop'"

# F: all is a compatibility alias for true and applies the same 215 props
make_tree "$work/all"
P_FS="$work/all" B_FS="$work/all/base" EXTRA_PROPS=all extra_props >"$work/all.out" 2>&1
ap="$work/all/product/etc/build.prop"; av="$work/all/base/vendor/build.prop"
check "all: compatibility alias logs deprecation" grep -q 'EXTRA_PROPS=all is deprecated' "$work/all.out"
check "all: original prop applied" test "$(get_prop "$ap" persist.sys.miui_animator_sched.sched_threads)" = 2
check "all: vendor original prop applied" test "$(get_prop "$av" vendor.mm.enable.qcom_parser)" = 16776951
check "all: added prop applied" test "$(get_prop "$ap" persist.miui.density_v2)" = 440
check "all: count is 215" grep -q 'extra props: 215 applied' "$work/all.out"
check "all: old count is not 229" bash -c "! grep -q 'extra props: 229 applied' '$work/all.out'"
check "all: SurfaceFlinger addition not applied" bash -c "! grep -q '^debug.sf.hw=' '$ap'"
check "all: HDR addition not applied" bash -c "! grep -q '^ro.surface_flinger.has_HDR_display=' '$ap'"
check "all: Dolby Vision addition not applied" bash -c "! grep -q '^ro.media.dolby_vision=' '$ap'"
check "all: blur addition not applied" bash -c "! grep -q '^persist.sys.background_blur_supported=' '$ap'"
check "all: absolute-volume addition not applied" bash -c "! grep -q '^persist.bluetooth.disableabsvol=' '$ap'"
check "all: USB config addition not applied" bash -c "! grep -q '^persist.sys.usb.config=' '$ap'"
check "all: checkjni addition not applied" bash -c "! grep -q '^dalvik.vm.checkjni=' '$ap'"
check "all: vendor video box addition not applied" bash -c "! grep -q '^ro.vendor.video_box.version=' '$av'"
check "all: SkiaGL renderer applied" test "$(get_prop "$ap" debug.hwui.renderer)" = skiagl
check "all: SkiaGL backend applied" test "$(get_prop "$ap" debug.renderengine.backend)" = skiaglthreaded
check "all: Vulkan UI renderer removed" bash -c "! grep -q '^ro.hwui.use_vulkan=' '$ap'"
check "all: logging prop absent" bash -c "! grep -q '^ro.miui.log_level=' '$ap'"
check "all: offline log prop applied" test "$(get_prop "$ap" persist.sys.offlinelog.logcat)" = false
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
