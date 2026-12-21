#!/usr/bin/env python3
"""Label the marble IR AIDL bridge files in a repacked vendor tree.

The IR bridge binary, init rc and VINTF fragment live under
devices/marble/vendor/ and are copied into the base vendor tree by
apply_device_files(). The repacker labels unknown files as vendor_file, so the
generated config/vendor_fs_config and config/vendor_file_contexts need entries
for the new paths (copied from the stock files next to them).

The IR bridge binary runs in the existing hal_ir_default domain. Unlike the
vibrator bridge, no vendor_sepolicy.cil changes are needed: the stock policy
already has the init transition to hal_ir_default via hal_ir_default_exec,
ir_spi_device access, and the platform hal_ir policy grants hal_ir_server
(which includes hal_ir_default via vendor CIL) service_manager add/find for
hal_ir_service and binder calls with hal_ir_client (system_server).

Usage: ir_bridge_fix.py <base_fs_root>
"""
import os
import re
import sys

ESCAPE = re.compile(r"([^-_/a-zA-Z0-9])")

# (new path relative to the partition, stock reference file in the same partition)
LABEL_SOURCES = [
    ("bin/hw/ir-bridge",
     "bin/hw/android.hardware.ir@1.0-service"),
    ("etc/init/ir-bridge.rc",
     "etc/init/android.hardware.ir@1.0-service.rc"),
    ("etc/vintf/manifest/ir-bridge.xml",
     "etc/vintf/manifest/vendor.xiaomi.hardware.vibratorfeature.service.xml"),
]

RUNTIME_FC = [
    ("/(vendor|system/vendor)/bin/hw/ir-bridge",
     "u:object_r:hal_ir_default_exec:s0"),
    ("/(vendor|system/vendor)/etc/init/ir-bridge\\.rc",
     "u:object_r:vendor_configs_file:s0"),
    ("/(vendor|system/vendor)/etc/vintf/manifest/ir-bridge\\.xml",
     "u:object_r:vendor_configs_file:s0"),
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
            raise SystemExit("ir-bridge: no fs_config entry for reference vendor/" + ref)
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
            raise SystemExit("ir-bridge: no file_contexts entry for reference /vendor/" + ref)
        value = rline.strip().split(None, 1)[1]
        fc_lines.append(escape(want_new) + " " + value)
        write_text(fc_path, "\n".join(fc_lines) + "\n")
        changed.append("file_contexts " + want_new + " = " + value)
    return changed


def update_runtime_file_contexts(root):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_file_contexts")
    if not os.path.isfile(path):
        raise SystemExit("ir-bridge: vendor/etc/selinux/vendor_file_contexts missing")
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


def main(argv):
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    root = argv[1]
    vendor = os.path.join(root, "vendor")
    for rel, _ in LABEL_SOURCES:
        if not os.path.isfile(os.path.join(vendor, rel)):
            print("ir-bridge: missing vendor/" + rel, file=sys.stderr)
            return 1

    changed = []
    for rel, ref in LABEL_SOURCES:
        if not os.path.isfile(os.path.join(vendor, ref)):
            print("ir-bridge: missing stock reference vendor/" + ref, file=sys.stderr)
            return 1
        changed += copy_config_entry(root, rel, ref)
    changed += update_runtime_file_contexts(root)
    for line in changed:
        print("ir-bridge: " + line)
    if not changed:
        print("ir-bridge: vendor tree already prepared")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
