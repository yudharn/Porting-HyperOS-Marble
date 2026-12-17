#!/usr/bin/env python3
"""Label the marble vibrator-bridge files in a repacked vendor tree, declare
IVibrator/default next to the stock vibratorfeature instance and add the minimal
SELinux rule the bridge needs.

The bridge binary and init rc live under devices/marble/vendor/ and are copied
into the base vendor tree by apply_device_files(). The repacker labels unknown
files as vendor_file, so the generated config/vendor_fs_config and
config/vendor_file_contexts need entries for the new paths (copied from the
stock vibratorfeature HAL files next to them).

The stock VINTF fragment (vendor.xiaomi.hardware.vibratorfeature.service.xml)
uses <hal ... override="true"> and declares IVibrator/vibratorfeature. A second
fragment without override does not survive VINTF merging: servicemanager then
rejects addService(IVibrator/default) with -3 (VINTF declaration error). The
helper therefore adds <fqname>IVibrator/default</fqname> to the stock fragment
instead of shipping a separate bridge fragment.

The bridge runs in the existing hal_vibrator_default domain. That domain has
init transition, service_manager add/find and hardware access, but the vendor
policy only declares it as a server; calling the real vibratorfeature instance
needs a binder call (and fd use) from hal_vibrator_default to itself. The rule
is appended to vendor_sepolicy.cil (plain CIL) and the stock precompiled_sepolicy
is removed so init always recompiles the CIL with the rule instead of loading a
precompiled policy that predates it.

Usage: vibrator_bridge_fix.py <base_fs_root>
"""
import glob
import os
import re
import sys

ESCAPE = re.compile(r"([^-_/a-zA-Z0-9])")

# (new path relative to the partition, stock reference file in the same partition)
LABEL_SOURCES = [
    ("bin/hw/vibrator-bridge",
     "bin/hw/vendor.xiaomi.hardware.vibratorfeature.service"),
    ("etc/init/vibrator-bridge.rc",
     "etc/init/vendor.xiaomi.hardware.vibratorfeature.service.rc"),
]

RUNTIME_FC = [
    ("/(vendor|system/vendor)/bin/hw/vibrator-bridge",
     "u:object_r:hal_vibrator_default_exec:s0"),
    ("/(vendor|system/vendor)/etc/init/vibrator-bridge\\.rc",
     "u:object_r:vendor_configs_file:s0"),
]

STOCK_VINTF = "vendor/etc/vintf/manifest/vendor.xiaomi.hardware.vibratorfeature.service.xml"
FQNAME_RE = re.compile(
    r"(?m)^([ \t]*)<fqname>\s*IVibrator/vibratorfeature\s*</fqname>[ \t]*$")

CIL_RULES = [
    "(allow hal_vibrator_default hal_vibrator_default (binder (call transfer)))",
    "(allow hal_vibrator_default hal_vibrator_default (fd (use)))",
]


def escape(key):
    return ESCAPE.sub(r"\\\1", key)


def read_text(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def write_text(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def find_entry(lines, want, unescape=False):
    for idx, line in enumerate(lines):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        key = stripped.split(None, 1)[0]
        if unescape:
            key = key.replace("\\", "")
        if key == want:
            return idx, line
    return None, None


def copy_config_entry(root, rel, ref):
    """Add fs_config/file_contexts config entries for vendor/<rel>."""
    fs_path = os.path.join(root, "config", "vendor_fs_config")
    fc_path = os.path.join(root, "config", "vendor_file_contexts")
    changed = []

    fs_lines = read_text(fs_path).splitlines()
    new_fs_key = "vendor/" + rel
    ref_fs_key = "vendor/" + ref
    idx, _ = find_entry(fs_lines, new_fs_key)
    if idx is None:
        idx, _ = find_entry(fs_lines, "/" + new_fs_key)
    if idx is None:
        ridx, rline = find_entry(fs_lines, ref_fs_key)
        if ridx is None:
            ridx, rline = find_entry(fs_lines, "/" + ref_fs_key)
        if rline is None:
            raise SystemExit("vibrator-bridge: no fs_config entry for reference vendor/" + ref)
        value = rline.strip().split(None, 1)[1]
        fs_lines.append(new_fs_key + " " + value)
        write_text(fs_path, "\n".join(fs_lines) + "\n")
        changed.append("fs_config " + new_fs_key + " = " + value)

    fc_lines = read_text(fc_path).splitlines()
    want_new = "/vendor/" + rel
    want_ref = "/vendor/" + ref
    idx, _ = find_entry(fc_lines, want_new, unescape=True)
    if idx is None:
        ridx, rline = find_entry(fc_lines, want_ref, unescape=True)
        if rline is None:
            raise SystemExit("vibrator-bridge: no file_contexts entry for reference /vendor/" + ref)
        value = rline.strip().split(None, 1)[1]
        fc_lines.append(escape(want_new) + " " + value)
        write_text(fc_path, "\n".join(fc_lines) + "\n")
        changed.append("file_contexts " + want_new + " = " + value)
    return changed


def update_runtime_file_contexts(root):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_file_contexts")
    if not os.path.isfile(path):
        raise SystemExit("vibrator-bridge: vendor/etc/selinux/vendor_file_contexts missing")
    lines = read_text(path).splitlines()
    changed = []
    for pattern, label in RUNTIME_FC:
        found = False
        for line in lines:
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            parts = s.split()
            if len(parts) >= 2 and parts[0] == pattern:
                found = True
                break
        if not found:
            lines.append(pattern + " " + label)
            changed.append("vendor_file_contexts " + pattern + " = " + label)
    if changed:
        write_text(path, "\n".join(lines) + "\n")
    return changed


def update_vintf_manifest(root):
    """Add IVibrator/default to the stock override fragment (keeps it in one hal)."""
    path = os.path.join(root, STOCK_VINTF)
    if not os.path.isfile(path):
        raise SystemExit("vibrator-bridge: " + STOCK_VINTF + " missing")
    text = read_text(path)
    if re.search(r"<fqname>\s*IVibrator/default\s*</fqname>", text):
        return []
    match = FQNAME_RE.search(text)
    if not match or len(FQNAME_RE.findall(text)) != 1:
        raise SystemExit(
            "vibrator-bridge: cannot find the stock IVibrator/vibratorfeature fqname")
    indent = match.group(1)
    line = match.group(0)
    replacement = line + "\n" + indent + "<fqname>IVibrator/default</fqname>"
    text = text[:match.start()] + replacement + text[match.end():]
    write_text(path, text)
    return ["vintf " + STOCK_VINTF + " declares IVibrator/default"]


def update_policy(root):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_sepolicy.cil")
    if not os.path.isfile(path):
        raise SystemExit("vibrator-bridge: vendor/etc/selinux/vendor_sepolicy.cil missing")
    text = read_text(path)
    missing = [rule for rule in CIL_RULES if rule not in text]
    changed = []
    if missing:
        if text and not text.endswith("\n"):
            text += "\n"
        text += "\n".join(missing) + "\n"
        write_text(path, text)
        changed.extend("vendor_sepolicy.cil " + rule for rule in missing)

    # A stale precompiled policy (built before the rule was appended) would be
    # loaded when its SHA check matches; drop it so init compiles the CIL.
    for pattern in ("odm/etc/selinux/precompiled_sepolicy",
                    "odm/etc/selinux/precompiled_sepolicy.*",
                    "vendor/etc/selinux/precompiled_sepolicy",
                    "vendor/etc/selinux/precompiled_sepolicy.*"):
        for path2 in sorted(glob.glob(os.path.join(root, pattern))):
            if os.path.isfile(path2):
                os.remove(path2)
                changed.append("removed " + os.path.relpath(path2, root).replace(os.sep, "/"))
    return changed


def main(argv):
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    root = argv[1]
    vendor = os.path.join(root, "vendor")
    for rel, _ in LABEL_SOURCES:
        if not os.path.isfile(os.path.join(vendor, rel)):
            print("vibrator-bridge: missing vendor/" + rel, file=sys.stderr)
            return 1

    changed = []
    for rel, ref in LABEL_SOURCES:
        if not os.path.isfile(os.path.join(vendor, ref)):
            print("vibrator-bridge: missing stock reference vendor/" + ref, file=sys.stderr)
            return 1
        changed += copy_config_entry(root, rel, ref)
    changed += update_runtime_file_contexts(root)
    changed += update_vintf_manifest(root)
    changed += update_policy(root)
    for line in changed:
        print("vibrator-bridge: " + line)
    if not changed:
        print("vibrator-bridge: vendor tree already prepared")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
