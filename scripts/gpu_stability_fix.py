#!/usr/bin/env python3
"""Marble GPU stability fixes for a ported ROM.

Device-level tweaks applied by the port:

  * disable KGSL preemption in the vendor post-boot script. Desktop Vulkan
    contexts hang in the low-priority ring buffer used for preemption, so
    writing 0 to /sys/class/kgsl/kgsl-3d0/preemption avoids those hangs;
  * allow the graphics engine domain to read the hwservicemanager property,
    which Vulkan needs to generate its pipeline cache correctly;
  * allow the graphics composer HAL to set the vendor displayfeature
    property (Android 17 displayfeature service).

The Vulkan and displayfeature SELinux rules are always applied during the ROM
build when both types are actually declared in the policy of this port
(system_ext + vendor/odm CIL); otherwise the policy would not compile and the
phone would bootloop. The stale precompiled policy is removed so init compiles
the updated CIL.

The KGSL preemption patch is skipped with --no-kgsl (port.sh passes it unless
GPU_STABILITY=true); the Vulkan SELinux rule is still applied.

The --display-unlock frame-limit props are written to the product build.prop:
they keep SurfaceFlinger at the 120 Hz maximum instead of going idle. That is
smoother but uses more battery; port.sh only passes --display-unlock when
DISPLAY_FRAME_UNLOCK=true.

Usage: gpu_stability_fix.py <base_fs_root> <port_fs_root> [--display-unlock] [--no-kgsl]
"""
import glob
import os
import re
import sys

PROP_RE = re.compile(r"^\s*([A-Za-z0-9_.\-]+)\s*=(.*)$")

PREEMPT = """\
# GPU stability (marble port): the low-priority ring buffer used for KGSL
# preemption is where desktop Vulkan contexts hang.
if [ -f /sys/class/kgsl/kgsl-3d0/preemption ]; then
  echo 0 > /sys/class/kgsl/kgsl-3d0/preemption
fi
"""

VK_RULE = "(allow graphicsengine hwservicemanager_prop (file (read getattr map open)))"
HWC_RULE = ("(allow hal_graphics_composer_default vendor_displayfeature_prop "
            "(property_service (set)))")

DISPLAY_PROPS = [
    ("debug.sf.set_idle_timer_ms", "2147483647"),
    ("ro.surface_flinger.set_idle_timer_ms", "2147483647"),
    ("ro.surface_flinger.set_touch_timer_ms", "2147483647"),
    ("ro.surface_flinger.set_display_power_timer_ms", "2147483647"),
    ("ro.surface_flinger.use_content_detection", "false"),
    ("ro.vendor.display.default_fps", "120"),
    ("ro.vendor.display.idle_default_fps", "120"),
    ("ro.vendor.display.ai_disp.enable", "false"),
    ("ro.vendor.display.touch.idle.enable", "false"),
]


def read_text(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def write_text(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def patch_post_boot(root):
    changed = []
    scripts = sorted(set(
        glob.glob(os.path.join(root, "vendor", "bin", "*post_boot*.sh")) +
        glob.glob(os.path.join(root, "vendor", "etc", "*post_boot*.sh"))))
    if not scripts:
        print("gpu-fix: warning: no vendor post_boot script found, KGSL preemption not disabled")
        return changed
    for path in scripts:
        text = read_text(path)
        if "kgsl-3d0/preemption" in text:
            continue
        if not text.endswith("\n"):
            text += "\n"
        write_text(path, text + "\n" + PREEMPT)
        changed.append("vendor post-boot: KGSL preemption disabled in "
                       + os.path.relpath(path, root).replace(os.sep, "/"))
    return changed


def cil_files(base_root, port_root):
    out = []
    for root, subdirs in ((base_root, ("vendor/etc/selinux", "odm/etc/selinux")),
                          (port_root, ("system_ext/etc/selinux",
                                       "system/system/etc/selinux"))):
        for sub in subdirs:
            out.extend(sorted(glob.glob(os.path.join(root, sub, "*.cil"))))
    return out


def patch_sepolicy(base_root, port_root):
    changed = []
    files = cil_files(base_root, port_root)
    text_all = "\n".join(read_text(p) for p in files)

    has_engine = re.search(r"\(type\s+graphicsengine\)", text_all) is not None
    has_prop = "hwservicemanager_prop" in text_all
    if has_engine and has_prop:
        target = os.path.join(port_root, "system_ext", "etc", "selinux",
                              "system_ext_sepolicy.cil")
        if os.path.isfile(target):
            text = read_text(target)
            if VK_RULE not in text:
                if not text.endswith("\n"):
                    text += "\n"
                write_text(target, text + VK_RULE + "\n")
                changed.append("system_ext_sepolicy.cil " + VK_RULE)
        else:
            print("gpu-fix: warning: system_ext_sepolicy.cil missing, "
                  "Vulkan property rule not added")
    else:
        print("gpu-fix: warning: graphicsengine=%s hwservicemanager_prop=%s in the policy, "
              "Vulkan property rule not added" % (has_engine, has_prop))

    has_composer = re.search(r"\(type\s+hal_graphics_composer_default\)", text_all) is not None
    has_display_prop = "vendor_displayfeature_prop" in text_all
    if has_composer and has_display_prop:
        target = os.path.join(base_root, "vendor", "etc", "selinux",
                              "vendor_sepolicy.cil")
        if os.path.isfile(target):
            text = read_text(target)
            if HWC_RULE not in text:
                if not text.endswith("\n"):
                    text += "\n"
                write_text(target, text + HWC_RULE + "\n")
                changed.append("vendor_sepolicy.cil " + HWC_RULE)
        else:
            print("gpu-fix: warning: vendor_sepolicy.cil missing, "
                  "displayfeature property rule not added")
    else:
        print("gpu-fix: warning: hal_graphics_composer_default=%s vendor_displayfeature_prop=%s "
              "in the policy, displayfeature property rule not added"
              % (has_composer, has_display_prop))

    if changed:
        for pattern in ("odm/etc/selinux/precompiled_sepolicy",
                        "odm/etc/selinux/precompiled_sepolicy.*",
                        "vendor/etc/selinux/precompiled_sepolicy",
                        "vendor/etc/selinux/precompiled_sepolicy.*"):
            for path in sorted(glob.glob(os.path.join(base_root, pattern))):
                if os.path.isfile(path):
                    os.remove(path)
                    changed.append("removed " + os.path.relpath(path, base_root).replace(os.sep, "/"))
    return changed


def set_prop(path, key, value):
    if not os.path.isfile(path):
        return False
    lines = read_text(path).splitlines()
    found = False
    for i, line in enumerate(lines):
        m = PROP_RE.match(line)
        if m and m.group(1) == key:
            lines[i] = "%s=%s" % (key, value)
            found = True
    if not found:
        lines.append("%s=%s" % (key, value))
    write_text(path, "\n".join(lines) + "\n")
    return True


def patch_display(port_root):
    path = os.path.join(port_root, "product", "etc", "build.prop")
    if not os.path.isfile(path):
        print("gpu-fix: warning: product/etc/build.prop missing, display props not written")
        return []
    changed = []
    for key, value in DISPLAY_PROPS:
        set_prop(path, key, value)
        changed.append("product build.prop %s=%s" % (key, value))
    return changed


def main(argv):
    opts = argv[1:]
    args = [a for a in opts if not a.startswith("--")]
    display = "--display-unlock" in opts
    kgsl = "--no-kgsl" not in opts
    if len(args) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    base_root, port_root = args
    changed = []
    if kgsl:
        changed += patch_post_boot(base_root)
    # The Vulkan and displayfeature SELinux rules are always applied at build time.
    changed += patch_sepolicy(base_root, port_root)
    if display:
        changed += patch_display(port_root)
    for line in changed:
        print("gpu-fix: " + line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
