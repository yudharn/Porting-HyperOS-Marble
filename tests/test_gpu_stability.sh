#!/usr/bin/env bash
# Regression test for scripts/gpu_stability_fix.py:
#   - KGSL preemption is disabled once in the vendor post-boot script
#   - the Vulkan property CIL rule is always applied when the policy declares the types
#   - the stale precompiled policy is removed so init compiles the updated CIL
#   - the frame-limit display props are opt-in (DISPLAY_FRAME_UNLOCK=true enables them)
#   - --no-kgsl skips only the KGSL preemption patch
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

make_tree() { # root
    local r=$1
    rm -rf "$r"
    mkdir -p "$r/b/vendor/bin" "$r/b/vendor/etc/selinux" "$r/b/odm/etc/selinux" \
             "$r/p/system_ext/etc/selinux" "$r/p/product/etc" "$r/p/system/system/etc/selinux"
    printf '#!/bin/sh\necho boot\n' > "$r/b/vendor/bin/init.qcom.post_boot.sh"
    printf '(type hal_graphics_composer_default)\n(type vendor_displayfeature_prop)\n' \
        > "$r/b/vendor/etc/selinux/vendor_sepolicy.cil"
    printf 'stale\n' > "$r/b/vendor/etc/selinux/precompiled_sepolicy"
    printf 'stale\n' > "$r/b/odm/etc/selinux/precompiled_sepolicy"
    printf '(type graphicsengine)\n(type hwservicemanager_prop)\n' \
        > "$r/p/system_ext/etc/selinux/system_ext_sepolicy.cil"
    printf 'ro.product.test=1\nro.vendor.display.default_fps=60\n' > "$r/p/product/etc/build.prop"
}

run() { python3 "$repo/scripts/gpu_stability_fix.py" "$@"; }

# --- normal case
root="$work/a"; make_tree "$root"
run "$root/b" "$root/p" > "$work/a.out" 2>&1
check "preemption block appended" grep -q 'kgsl-3d0/preemption' "$root/b/vendor/bin/init.qcom.post_boot.sh"
check "preemption block keeps the original script" grep -q 'echo boot' "$root/b/vendor/bin/init.qcom.post_boot.sh"
check "Vulkan CIL rule appended" grep -qxF '(allow graphicsengine hwservicemanager_prop (file (read getattr map open)))' "$root/p/system_ext/etc/selinux/system_ext_sepolicy.cil"
check "displayfeature CIL rule appended" grep -qxF '(allow hal_graphics_composer_default vendor_displayfeature_prop (property_service (set)))' "$root/b/vendor/etc/selinux/vendor_sepolicy.cil"
check "vendor precompiled policy removed" test ! -e "$root/b/vendor/etc/selinux/precompiled_sepolicy"
check "odm precompiled policy removed" test ! -e "$root/b/odm/etc/selinux/precompiled_sepolicy"
check "display props not written without --display-unlock" bash -c "! grep -q 'set_idle_timer_ms' '$root/p/product/etc/build.prop'"

before=$(sha256sum "$root/b/vendor/bin/init.qcom.post_boot.sh" "$root/p/system_ext/etc/selinux/system_ext_sepolicy.cil" "$root/b/vendor/etc/selinux/vendor_sepolicy.cil" | sha256sum)
run "$root/b" "$root/p" > "$work/a2.out" 2>&1
after=$(sha256sum "$root/b/vendor/bin/init.qcom.post_boot.sh" "$root/p/system_ext/etc/selinux/system_ext_sepolicy.cil" "$root/b/vendor/etc/selinux/vendor_sepolicy.cil" | sha256sum)
check "second run is idempotent" test "$before" = "$after"
check "preemption block not duplicated" \
    test "$(grep -c 'echo 0 > /sys/class/kgsl/kgsl-3d0/preemption' "$root/b/vendor/bin/init.qcom.post_boot.sh")" -eq 1
check "Vulkan rule not duplicated" \
    test "$(grep -c 'graphicsengine hwservicemanager_prop' "$root/p/system_ext/etc/selinux/system_ext_sepolicy.cil")" -eq 1
check "displayfeature rule not duplicated" \
    test "$(grep -c 'hal_graphics_composer_default vendor_displayfeature_prop' "$root/b/vendor/etc/selinux/vendor_sepolicy.cil")" -eq 1

# --- display unlock writes the frame-limit props when requested
run "$root/b" "$root/p" --display-unlock > "$work/d.out" 2>&1
check "display props written when requested" \
    grep -qx 'ro.vendor.display.default_fps=120' "$root/p/product/etc/build.prop"
check "existing display prop replaced" \
    test "$(grep -c '^ro.vendor.display.default_fps=' "$root/p/product/etc/build.prop")" -eq 1
check "other props kept" grep -qx 'ro.product.test=1' "$root/p/product/etc/build.prop"
check "SF idle timer written" grep -qx 'debug.sf.set_idle_timer_ms=2147483647' "$root/p/product/etc/build.prop"

# --- --no-kgsl skips only KGSL preemption; Vulkan rule is still applied
root="$work/kgslskip"; make_tree "$root"
run "$root/b" "$root/p" --no-kgsl > "$work/kgslskip.out" 2>&1
check "no-kgsl: preemption block not appended" \
    bash -c "! grep -q 'kgsl-3d0/preemption' '$root/b/vendor/bin/init.qcom.post_boot.sh'"
check "no-kgsl: Vulkan CIL rule still appended" \
    grep -qxF '(allow graphicsengine hwservicemanager_prop (file (read getattr map open)))' "$root/p/system_ext/etc/selinux/system_ext_sepolicy.cil"
check "no-kgsl: stale precompiled policy removed" \
    test ! -e "$root/b/vendor/etc/selinux/precompiled_sepolicy"
check "no-kgsl: display props not written" \
    bash -c "! grep -q 'set_idle_timer_ms' '$root/p/product/etc/build.prop'"

# --- display unlock with --no-kgsl writes display props and still applies the Vulkan rule
root="$work/donly"; make_tree "$root"
run "$root/b" "$root/p" --display-unlock --no-kgsl > "$work/donly.out" 2>&1
check "display-only: preemption block not appended" \
    bash -c "! grep -q 'kgsl-3d0/preemption' '$root/b/vendor/bin/init.qcom.post_boot.sh'"
check "display-only: Vulkan CIL rule appended" \
    grep -qxF '(allow graphicsengine hwservicemanager_prop (file (read getattr map open)))' "$root/p/system_ext/etc/selinux/system_ext_sepolicy.cil"
check "display-only: precompiled policy removed" \
    test ! -e "$root/b/vendor/etc/selinux/precompiled_sepolicy"
check "display-only: display props written" \
    grep -qx 'ro.vendor.display.default_fps=120' "$root/p/product/etc/build.prop"

# --- policy without the graphics types: skip both rules, keep the precompiled policy
root2="$work/b"; make_tree "$root2"
printf '(type otherdomain)\n' > "$root2/p/system_ext/etc/selinux/system_ext_sepolicy.cil"
printf '(type vendoronly)\n' > "$root2/b/vendor/etc/selinux/vendor_sepolicy.cil"
run "$root2/b" "$root2/p" > "$work/skip.out" 2>&1
check "missing types: no CIL rule" \
    bash -c "! grep -q 'graphicsengine hwservicemanager_prop' '$root2/p/system_ext/etc/selinux/system_ext_sepolicy.cil'"
check "missing types: no displayfeature CIL rule" \
    bash -c "! grep -q 'hal_graphics_composer_default vendor_displayfeature_prop' '$root2/b/vendor/etc/selinux/vendor_sepolicy.cil'"
check "missing types: precompiled policy kept" \
    test -f "$root2/b/vendor/etc/selinux/precompiled_sepolicy"
check "missing types: warning logged" grep -q 'warning' "$work/skip.out"

# --- no post_boot script: warning, no failure
root3="$work/c"; make_tree "$root3"
rm -f "$root3/b/vendor/bin/init.qcom.post_boot.sh"
check "missing post_boot still succeeds" run "$root3/b" "$root3/p"

# --- port.sh wiring
check "port.sh defaults GPU_STABILITY to false" \
    grep -q '^GPU_STABILITY=${GPU_STABILITY:-false}' "$repo/scripts/port.sh"
check "port.sh defaults DISPLAY_FRAME_UNLOCK to false" \
    grep -q '^DISPLAY_FRAME_UNLOCK=${DISPLAY_FRAME_UNLOCK:-false}' "$repo/scripts/port.sh"
check "port.sh calls gpu_stability_fix" \
    grep -q '^    gpu_stability_fix' "$repo/scripts/port.sh"
check "port.sh passes --display-unlock when enabled" \
    grep -q -- '--display-unlock' "$repo/scripts/port.sh"

# --- port.sh toggle behavior
eval "$(sed -n '/^is_true()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^gpu_stability_fix()/,/^}/p' "$repo/scripts/port.sh")"
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die()  { printf 'DIE %s\n' "$*"; exit 1; }
# shellcheck disable=SC2034
SCRIPT_DIR="$repo/scripts"
WORK="$work/gatework"; mkdir -p "$WORK"

groot="$work/gate-off"; make_tree "$groot"
# shellcheck disable=SC2034
B_FS="$groot/b" P_FS="$groot/p" GPU_STABILITY=false DISPLAY_FRAME_UNLOCK=false \
    gpu_stability_fix > "$work/gate-off.out" 2>&1
check "port.sh off: KGSL preemption skipped" \
    bash -c "! grep -q 'kgsl-3d0/preemption' '$groot/b/vendor/bin/init.qcom.post_boot.sh'"
check "port.sh off: Vulkan CIL rule still applied" \
    grep -qxF '(allow graphicsengine hwservicemanager_prop (file (read getattr map open)))' "$groot/p/system_ext/etc/selinux/system_ext_sepolicy.cil"
check "port.sh off: display props skipped" \
    bash -c "! grep -q 'set_idle_timer_ms' '$groot/p/product/etc/build.prop'"
check "port.sh off: Vulkan rule logged" grep -q 'gpu-fix: Vulkan property rule applied' "$work/gate-off.out"

groot="$work/gate-stability"; make_tree "$groot"
# shellcheck disable=SC2034
B_FS="$groot/b" P_FS="$groot/p" GPU_STABILITY=true DISPLAY_FRAME_UNLOCK=false \
    gpu_stability_fix > "$work/gate-stability.out" 2>&1
check "port.sh stability only: preemption appended" \
    grep -q 'kgsl-3d0/preemption' "$groot/b/vendor/bin/init.qcom.post_boot.sh"
check "port.sh stability only: Vulkan CIL rule applied" \
    grep -qxF '(allow graphicsengine hwservicemanager_prop (file (read getattr map open)))' "$groot/p/system_ext/etc/selinux/system_ext_sepolicy.cil"
check "port.sh stability only: display props skipped" \
    bash -c "! grep -q 'set_idle_timer_ms' '$groot/p/product/etc/build.prop'"

groot="$work/gate-display"; make_tree "$groot"
# shellcheck disable=SC2034
B_FS="$groot/b" P_FS="$groot/p" GPU_STABILITY=false DISPLAY_FRAME_UNLOCK=true \
    gpu_stability_fix > "$work/gate-display.out" 2>&1
check "port.sh display only: display props written" \
    grep -qx 'ro.vendor.display.default_fps=120' "$groot/p/product/etc/build.prop"
check "port.sh display only: preemption skipped" \
    bash -c "! grep -q 'kgsl-3d0/preemption' '$groot/b/vendor/bin/init.qcom.post_boot.sh'"
check "port.sh display only: Vulkan CIL rule applied" \
    grep -qxF '(allow graphicsengine hwservicemanager_prop (file (read getattr map open)))' "$groot/p/system_ext/etc/selinux/system_ext_sepolicy.cil"

# --- workflow wiring
check "workflow exposes gpu_stability default false" \
    python3 - "$repo/.github/workflows/port-hyperos.yml" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
for name in ("gpu_stability", "display_frame_unlock"):
    m = re.search(rf"^      {name}:\n((?:        .*\n)+)", text, re.M)
    assert m, name
    block = m.group(1)
    assert re.search(r"^        default: false$", block, re.M), (name, block)
    assert re.search(r"^        type: boolean$", block, re.M), (name, block)
PY
check "workflow passes GPU_STABILITY to port.sh" \
    grep -qF 'GPU_STABILITY: ${{ inputs.gpu_stability }}' "$repo/.github/workflows/port-hyperos.yml"
check "workflow passes DISPLAY_FRAME_UNLOCK to port.sh" \
    grep -qF 'DISPLAY_FRAME_UNLOCK: ${{ inputs.display_frame_unlock }}' "$repo/.github/workflows/port-hyperos.yml"
check "validate workflow runs this test" \
    grep -q 'tests/test_gpu_stability.sh' "$repo/.github/workflows/validate.yml"

exit "$fail"
