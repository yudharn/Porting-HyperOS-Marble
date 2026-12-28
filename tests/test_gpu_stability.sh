#!/usr/bin/env bash
# Regression test for scripts/gpu_stability_fix.py:
#   - KGSL preemption is disabled once in the vendor post-boot script
#   - the Vulkan property CIL rule is added only when the policy declares the types
#   - the stale precompiled policy is removed so init compiles the updated CIL
#   - the frame-limit display props are on by default (DISPLAY_FRAME_UNLOCK=false disables)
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
    : > "$r/b/vendor/etc/selinux/vendor_sepolicy.cil"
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
check "vendor precompiled policy removed" test ! -e "$root/b/vendor/etc/selinux/precompiled_sepolicy"
check "odm precompiled policy removed" test ! -e "$root/b/odm/etc/selinux/precompiled_sepolicy"
check "display props not written without --display-unlock" bash -c "! grep -q 'set_idle_timer_ms' '$root/p/product/etc/build.prop'"

before=$(sha256sum "$root/b/vendor/bin/init.qcom.post_boot.sh" "$root/p/system_ext/etc/selinux/system_ext_sepolicy.cil" | sha256sum)
run "$root/b" "$root/p" > "$work/a2.out" 2>&1
after=$(sha256sum "$root/b/vendor/bin/init.qcom.post_boot.sh" "$root/p/system_ext/etc/selinux/system_ext_sepolicy.cil" | sha256sum)
check "second run is idempotent" test "$before" = "$after"
check "preemption block not duplicated" \
    test "$(grep -c 'echo 0 > /sys/class/kgsl/kgsl-3d0/preemption' "$root/b/vendor/bin/init.qcom.post_boot.sh")" -eq 1
check "Vulkan rule not duplicated" \
    test "$(grep -c 'graphicsengine hwservicemanager_prop' "$root/p/system_ext/etc/selinux/system_ext_sepolicy.cil")" -eq 1

# --- display unlock writes the frame-limit props when requested
run "$root/b" "$root/p" --display-unlock > "$work/d.out" 2>&1
check "display props written when requested" \
    grep -qx 'ro.vendor.display.default_fps=120' "$root/p/product/etc/build.prop"
check "existing display prop replaced" \
    test "$(grep -c '^ro.vendor.display.default_fps=' "$root/p/product/etc/build.prop")" -eq 1
check "other props kept" grep -qx 'ro.product.test=1' "$root/p/product/etc/build.prop"
check "SF idle timer written" grep -qx 'debug.sf.set_idle_timer_ms=2147483647' "$root/p/product/etc/build.prop"

# --- policy without the graphics types: skip the rule, keep the precompiled policy
root2="$work/b"; make_tree "$root2"
printf '(type otherdomain)\n' > "$root2/p/system_ext/etc/selinux/system_ext_sepolicy.cil"
run "$root2/b" "$root2/p" > "$work/skip.out" 2>&1
check "missing types: no CIL rule" \
    bash -c "! grep -q 'graphicsengine hwservicemanager_prop' '$root2/p/system_ext/etc/selinux/system_ext_sepolicy.cil'"
check "missing types: precompiled policy kept" \
    test -f "$root2/b/vendor/etc/selinux/precompiled_sepolicy"
check "missing types: warning logged" grep -q 'warning' "$work/skip.out"

# --- no post_boot script: warning, no failure
root3="$work/c"; make_tree "$root3"
rm -f "$root3/b/vendor/bin/init.qcom.post_boot.sh"
check "missing post_boot still succeeds" run "$root3/b" "$root3/p"

# --- port.sh wiring
check "port.sh defaults DISPLAY_FRAME_UNLOCK to true" \
    grep -q '^DISPLAY_FRAME_UNLOCK=${DISPLAY_FRAME_UNLOCK:-true}' "$repo/scripts/port.sh"
check "port.sh calls gpu_stability_fix" \
    grep -q '^    gpu_stability_fix' "$repo/scripts/port.sh"
check "port.sh passes --display-unlock when enabled" \
    grep -q -- '--display-unlock' "$repo/scripts/port.sh"
check "validate workflow runs this test" \
    grep -q 'tests/test_gpu_stability.sh' "$repo/.github/workflows/validate.yml"

exit "$fail"
