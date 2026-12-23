#!/usr/bin/env python3
"""Label the marble Adreno GPU driver files in the repacked vendor tree.

Follows BaSO4X/marble_rom_build: the driver files (from the Adreno GPU driver
zip) are copied over the vendor tree by apply_device_files(), then their
file_contexts/fs_config entries are appended. The repacker labels unknown
files as vendor_file and gives them a default mode, so new driver libraries
need an explicit label and mode to stay loadable/executable.

The file list comes from the shipped device tree, not from a hardcoded list:
every file under <device_files_dir>/vendor/{lib,lib64,firmware,etc/permissions}
gets an entry when the base does not already have one:

  lib|lib64/**        u:object_r:same_process_hal_file:s0  0755
  firmware/**         u:object_r:system_file:s0            0644
  etc/permissions/**  u:object_r:vendor_configs_file:s0    0644

Existing entries are never changed (the stock marble labels/modes win), so a
file that the base already ships keeps its policy.

Usage: gpu_driver_fix.py <base_fs_root> <device_files_dir>
"""
import os
import re
import sys

ESCAPE = re.compile(r"([^-_/a-zA-Z0-9])")
SUBTREES = ("lib", "lib64", "firmware", "etc/permissions")


def escape(key):
    return ESCAPE.sub(r"\\\1", key)


def read_text(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def write_text(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def find_entry(lines, want, unescape=False):
    for line in lines:
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        key = stripped.split(None, 1)[0]
        if unescape:
            key = key.replace("\\", "")
        if key == want:
            return True
    return False


def driver_files(device_dir):
    """Relative paths under vendor/ shipped for the GPU driver."""
    out = []
    for sub in SUBTREES:
        root = os.path.join(device_dir, "vendor", sub)
        for dirpath, _dirs, files in os.walk(root):
            for name in sorted(files):
                path = os.path.join(dirpath, name)
                out.append(os.path.relpath(path, os.path.join(device_dir, "vendor")).replace(os.sep, "/"))
    return sorted(out)


def label_for(rel):
    if rel.startswith(("lib/", "lib64/")):
        return "u:object_r:same_process_hal_file:s0", "0755"
    if rel.startswith("firmware/"):
        return "u:object_r:system_file:s0", "0644"
    return "u:object_r:vendor_configs_file:s0", "0644"


def update_fs_config(root, files):
    path = os.path.join(root, "config", "vendor_fs_config")
    lines = read_text(path).splitlines()
    changed = []
    for rel in files:
        key = "vendor/" + rel
        _, mode = label_for(rel)
        if find_entry(lines, key) or find_entry(lines, "/" + key):
            continue
        lines.append("%s 0 0 %s" % (key, mode))
        changed.append("fs_config %s = 0 0 %s" % (key, mode))
    if changed:
        write_text(path, "\n".join(lines) + "\n")
    return changed


def update_file_contexts(root, files):
    path = os.path.join(root, "config", "vendor_file_contexts")
    lines = read_text(path).splitlines()
    changed = []
    for rel in files:
        key = "/vendor/" + rel
        label, _ = label_for(rel)
        if find_entry(lines, key, unescape=True):
            continue
        lines.append(escape(key) + " " + label)
        changed.append("file_contexts %s = %s" % (key, label))
    if changed:
        write_text(path, "\n".join(lines) + "\n")
    return changed


def update_runtime_file_contexts(root, files):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_file_contexts")
    if not os.path.isfile(path):
        raise SystemExit("gpu-driver: vendor/etc/selinux/vendor_file_contexts missing")
    lines = read_text(path).splitlines()
    changed = []
    for rel in files:
        pattern = "/(vendor|system/vendor)/" + escape(rel)
        label, _ = label_for(rel)
        if find_entry(lines, pattern):
            continue
        lines.append(pattern + " " + label)
        changed.append("vendor_file_contexts %s = %s" % (pattern, label))
    if changed:
        write_text(path, "\n".join(lines) + "\n")
    return changed


def main(argv):
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    root, device_dir = argv[1], argv[2]
    files = driver_files(device_dir)
    if not files:
        print("gpu-driver: no driver files under %s/vendor" % device_dir)
        return 0
    for req in ("config/vendor_fs_config", "config/vendor_file_contexts"):
        if not os.path.isfile(os.path.join(root, req)):
            raise SystemExit("gpu-driver: %s missing" % req)
    changed = []
    changed += update_fs_config(root, files)
    changed += update_file_contexts(root, files)
    changed += update_runtime_file_contexts(root, files)
    for line in changed:
        print("gpu-driver: " + line)
    if not changed:
        print("gpu-driver: vendor tree already prepared (%d driver files)" % len(files))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
