#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Overlay a prepared vendor tree onto an extracted base vendor partition.

Used by the optional Adreno GPU driver build step (ADRENO_DRIVER=true). The
Melt-Rebase driver zip is a Magisk/KernelSU module whose `system/vendor`
directory replaces the stock Adreno userspace libraries. Copy those files over
B_FS/vendor and keep the fs_config / file_contexts of the base vendor image
complete: a new file without an entry would be packed with guessed ownership
and a generic SELinux label (or make mkfs.erofs fail), so new paths inherit the
owner/mode and SELinux label of an existing sibling file.

Usage: vendor_overlay.py <B_FS> <source_vendor_dir>
"""

import os
import re
import sys

SELINUX_ESCAPE = re.compile(r"([^-_/a-zA-Z0-9])")
DEFAULT_FILE_MODE = "0 0 0644"
DEFAULT_DIR_MODE = "0 0 0755"
DEFAULT_LABEL = "u:object_r:vendor_file:s0"


def escape(key):
    return SELINUX_ESCAPE.sub(r"\\\1", key)


def unescape(key):
    return key.replace("\\", "")


def load_fs(path):
    entries = {}
    lines = []
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            lines.append(line)
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            key, sep, rest = line.partition(" ")
            if sep:
                entries[key] = rest
    return entries, lines


def load_contexts(path):
    entries = {}
    lines = []
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            lines.append(line)
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            key, sep, rest = line.partition(" ")
            if sep:
                entries[unescape(key)] = rest
    return entries, lines


def same_dir(prefix, key):
    if not key.startswith(prefix):
        return False
    rest = key[len(prefix):]
    return bool(rest) and "/" not in rest


def pick_fs_sibling(rel, fs):
    """Find the fs_config value of a similar file already in the base vendor."""
    d = os.path.dirname(rel)
    base = os.path.basename(rel)
    ext = os.path.splitext(base)[1]
    prefix = "vendor/%s/" % d if d else "vendor/"
    same = [v for k, v in fs.items() if same_dir(prefix, k)]
    if ext:
        matching = [
            v for k, v in fs.items()
            if same_dir(prefix, k) and k.endswith(ext)
        ]
        if matching:
            return matching[0]
    if same:
        return same[0]
    # fall back to any file with the same extension in vendor
    if ext:
        for k, v in fs.items():
            if k.startswith("vendor/") and k.endswith(ext):
                return v
    return None


def pick_context_sibling(rel, contexts):
    """Find the SELinux label of a similar path already in the base vendor."""
    d = os.path.dirname(rel)
    base = os.path.basename(rel)
    ext = os.path.splitext(base)[1]
    prefix = "/vendor/%s/" % d if d else "/vendor/"
    same = [v for k, v in contexts.items() if same_dir(prefix, k)]
    if ext:
        matching = [
            v for k, v in contexts.items()
            if same_dir(prefix, k) and k.endswith(ext)
        ]
        if matching:
            return matching[0]
    if same:
        return same[0]
    if ext:
        for k, v in contexts.items():
            if k.startswith("/vendor/") and k.endswith(ext):
                return v
    return None


def main(argv):
    if len(argv) != 3:
        print("usage: vendor_overlay.py <B_FS> <source_vendor_dir>", file=sys.stderr)
        return 2
    root, source = argv[1], argv[2]
    vendor = os.path.join(root, "vendor")
    if not os.path.isdir(vendor):
        print("vendor_overlay: %s/vendor does not exist" % root, file=sys.stderr)
        return 1
    if not os.path.isdir(source):
        print("vendor_overlay: source vendor directory missing: %s" % source,
              file=sys.stderr)
        return 1
    fsc_path = os.path.join(root, "config", "vendor_fs_config")
    fcc_path = os.path.join(root, "config", "vendor_file_contexts")
    for p in (fsc_path, fcc_path):
        if not os.path.isfile(p):
            print("vendor_overlay: missing vendor config %s" % p, file=sys.stderr)
            return 1
    fs, fs_lines = load_fs(fsc_path)
    contexts, context_lines = load_contexts(fcc_path)

    copied = 0
    replaced = 0
    new_fs = 0
    new_ctx = 0
    new_files = []

    for dirpath, dirnames, filenames in os.walk(source):
        dirnames.sort()
        rel_dir = os.path.relpath(dirpath, source)
        rel_dir = "" if rel_dir == "." else rel_dir.replace(os.sep, "/")
        for fn in sorted(filenames):
            src = os.path.join(dirpath, fn)
            rel = "%s/%s" % (rel_dir, fn) if rel_dir else fn
            dst = os.path.join(vendor, rel)
            existed = os.path.exists(dst)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            # create any missing parent directories and label them from the parent
            parent_rel = rel_dir
            while parent_rel:
                key_dir = "vendor/%s" % parent_rel
                if key_dir not in fs:
                    fs[key_dir] = DEFAULT_DIR_MODE
                    fs_lines.append("%s %s" % (key_dir, DEFAULT_DIR_MODE))
                    new_fs += 1
                ctx_key = "/vendor/%s" % parent_rel
                if ctx_key not in contexts:
                    parent_ctx_key = "/" + key_dir.rsplit("/", 1)[0] if "/" in key_dir else "/"
                    label = contexts.get(parent_ctx_key, DEFAULT_LABEL)
                    contexts[ctx_key] = label
                    context_lines.append("%s %s" % (escape(ctx_key), label))
                    new_ctx += 1
                parent_rel = os.path.dirname(parent_rel)
            with open(src, "rb") as sf, open(dst, "wb") as df:
                df.write(sf.read())
            copied += 1
            if existed:
                replaced += 1
            else:
                new_files.append(rel)

            key = "vendor/%s" % rel
            if key not in fs:
                value = pick_fs_sibling(rel, fs) or DEFAULT_FILE_MODE
                fs[key] = value
                fs_lines.append("%s %s" % (key, value))
                new_fs += 1
            ctx_key = "/vendor/%s" % rel
            if ctx_key not in contexts:
                label = pick_context_sibling(rel, contexts) or DEFAULT_LABEL
                contexts[ctx_key] = label
                context_lines.append("%s %s" % (escape(ctx_key), label))
                new_ctx += 1

    with open(fsc_path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(fs_lines) + "\n")
    with open(fcc_path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(context_lines) + "\n")

    if new_files:
        shown = ", ".join(new_files[:5])
        if len(new_files) > 5:
            shown += " ..."
        print("vendor_overlay: new files: %s" % shown)
    print("vendor_overlay: copied %d files (%d replaced, %d new), "
          "added fs_config=%d file_contexts=%d entries"
          % (copied, replaced, len(new_files), new_fs, new_ctx))
    if copied == 0:
        print("vendor_overlay: source had no files", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
