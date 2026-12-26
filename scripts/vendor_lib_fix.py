#!/usr/bin/env python3
"""Label the bundled vendor libraries copied by apply_device_files().

The libvideoservice*.so libraries from BaSO4X/marble_rom_build live under
devices/marble/vendor/lib64/ and are copied over the base vendor tree by
apply_device_files(). The repacker labels unknown files as vendor_file with a
default mode, but platform/media processes load these libraries, so they need
the same_process_hal_file label and mode 0755.

Every *.so under <device_files_dir>/vendor/{lib,lib64} is added to
config/vendor_fs_config, config/vendor_file_contexts and the runtime
vendor/etc/selinux/vendor_file_contexts when the base does not already have an
entry (the stock marble entry wins). Idempotent.

Usage: vendor_lib_fix.py <base_fs_root> <device_files_dir>
"""
import os
import re
import sys

ESCAPE = re.compile(r"([^-_/a-zA-Z0-9])")
LABEL = "u:object_r:same_process_hal_file:s0"
MODE = "0755"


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


def library_files(device_dir):
    out = []
    for sub in ("lib", "lib64"):
        root = os.path.join(device_dir, "vendor", sub)
        for dirpath, _dirs, files in os.walk(root):
            for name in sorted(files):
                if not name.endswith(".so"):
                    continue
                path = os.path.join(dirpath, name)
                out.append(os.path.relpath(path, os.path.join(device_dir, "vendor"))
                           .replace(os.sep, "/"))
    return sorted(out)


def update_fs_config(root, files):
    path = os.path.join(root, "config", "vendor_fs_config")
    if not os.path.isfile(path):
        raise SystemExit("vendor-lib: config/vendor_fs_config missing")
    lines = read_text(path).splitlines()
    changed = []
    for rel in files:
        key = "vendor/" + rel
        if find_entry(lines, key) or find_entry(lines, "/" + key):
            continue
        lines.append("%s 0 0 %s" % (key, MODE))
        changed.append("fs_config %s = 0 0 %s" % (key, MODE))
    if changed:
        write_text(path, "\n".join(lines) + "\n")
    return changed


def update_file_contexts(root, files):
    path = os.path.join(root, "config", "vendor_file_contexts")
    if not os.path.isfile(path):
        raise SystemExit("vendor-lib: config/vendor_file_contexts missing")
    lines = read_text(path).splitlines()
    changed = []
    for rel in files:
        key = "/vendor/" + rel
        if find_entry(lines, key, unescape=True):
            continue
        lines.append(escape(key) + " " + LABEL)
        changed.append("file_contexts %s = %s" % (key, LABEL))
    if changed:
        write_text(path, "\n".join(lines) + "\n")
    return changed


def update_runtime_file_contexts(root, files):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_file_contexts")
    if not os.path.isfile(path):
        raise SystemExit("vendor-lib: vendor/etc/selinux/vendor_file_contexts missing")
    lines = read_text(path).splitlines()
    changed = []
    for rel in files:
        pattern = "/(vendor|system/vendor)/" + escape(rel)
        if find_entry(lines, pattern):
            continue
        lines.append(pattern + " " + LABEL)
        changed.append("vendor_file_contexts %s = %s" % (pattern, LABEL))
    if changed:
        write_text(path, "\n".join(lines) + "\n")
    return changed


def main(argv):
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    root, device_dir = argv[1], argv[2]
    files = library_files(device_dir)
    if not files:
        print("vendor-lib: no bundled vendor libraries under %s/vendor" % device_dir)
        return 0
    changed = []
    changed += update_fs_config(root, files)
    changed += update_file_contexts(root, files)
    changed += update_runtime_file_contexts(root, files)
    for line in changed:
        print("vendor-lib: " + line)
    if not changed:
        print("vendor-lib: vendor tree already prepared (%d libraries)" % len(files))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
