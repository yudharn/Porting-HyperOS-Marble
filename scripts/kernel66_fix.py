#!/usr/bin/env python3
"""Apply the prebuilt Linux 6.6 kernel files to the extracted marble tree.

Follows BaSO4X/marble_rom_build (branch kernel-6.6, commit 904a70b):

  1. delete the stock 5.10 modules listed in delete-manifest.txt
     ("<partition>\\t<path>", only vendor/vendor_dlkm module paths);
  2. copy prebuilts/kernel66/vendor/* over vendor/ and
     prebuilts/kernel66/vendor_dlkm/* over vendor_dlkm/;
  3. merge prebuilts/kernel66/vendor_fs_config, vendor_file_contexts and
     vendor_dlkm_file_contexts into the extracted partition configs, replacing
     conflicting entries in place (no duplicate keys) so every 6.6 module gets
     vendor_file instead of the stock system_file fallback;
  4. verify that every overlaid file, and every vendor_dlkm file, has both an
     fs_config entry and a file_contexts label. Missing labels would be guessed
     by the repacker and stop the 6.6 modules from loading.

Usage: kernel66_fix.py <base_fs_root> <kernel66_dir>
"""

import os
import shutil
import sys

PARTITIONS = ("vendor", "vendor_dlkm")


def fail(message):
    raise SystemExit("kernel66: " + message)


def read_text(path, what):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except OSError as exc:
        fail("cannot read %s (%s): %s" % (what, path, exc))


def write_text(path, lines):
    try:
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            for line in lines:
                f.write(line + "\n")
    except OSError as exc:
        fail("cannot write %s: %s" % (path, exc))


def normalize_key(line, contexts):
    key = line.strip().split(None, 1)[0]
    if contexts:
        # file_contexts escapes every non-alphanumeric character; fs_config keys
        # are plain paths. Compare both forms without the leading slash.
        key = key.replace("\\", "")
    return key.lstrip("/")


def load_entries(path, what, contexts, required=True):
    entries = {}
    if not os.path.isfile(path):
        if required:
            fail("%s missing (%s)" % (what, path))
        return entries
    text = read_text(path, what)
    for raw in text.splitlines():
        stripped = raw.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if " " not in stripped:
            fail("%s has a malformed line: %s" % (what, raw))
        key = normalize_key(stripped, contexts)
        if not key and stripped.split(None, 1)[0] not in ("/", "\\/"):
            fail("%s has an empty path key: %s" % (what, raw))
        entries[key] = stripped
    return entries


def merge_entries(target_path, target_name, delta, delta_name, contexts):
    base = load_entries(target_path, target_name, contexts, required=True)
    if not delta:
        fail("%s is empty" % delta_name)
    added = updated = 0
    for key, line in delta.items():
        if key in base:
            if base[key] != line:
                updated += 1
            base[key] = line
        else:
            added += 1
            base[key] = line
    write_text(target_path, base.values())
    print("kernel66: %s: +%d new, %d updated (%d entries)"
          % (target_name, added, updated, len(base)))
    return base


def merge_config(target_path, target_name, delta_path, delta_name, contexts):
    delta = load_entries(delta_path, delta_name, contexts, required=True)
    return merge_entries(target_path, target_name, delta, delta_path, contexts)


def split_fs_config(delta_path):
    entries = load_entries(delta_path, "kernel66 vendor_fs_config", False, required=True)
    by_part = {part: {} for part in PARTITIONS}
    for key, line in entries.items():
        prefix = key.split("/", 1)[0]
        if prefix not in by_part:
            fail("kernel66 vendor_fs_config has a path outside vendor/vendor_dlkm: %s" % key)
        by_part[prefix][key] = line
    return by_part


def apply_manifest(root, manifest_path):
    if not os.path.isfile(manifest_path):
        fail("delete-manifest.txt missing (%s)" % manifest_path)
    deleted = absent = 0
    for lineno, raw in enumerate(read_text(manifest_path, "delete-manifest.txt").splitlines(), 1):
        stripped = raw.strip()
        if not stripped or stripped.startswith("#"):
            continue
        parts = raw.split("\t")
        if len(parts) != 2:
            fail("delete-manifest.txt:%d: expected '<partition>\\t<path>'" % lineno)
        part, rel = parts[0].strip(), parts[1].strip()
        if part not in PARTITIONS:
            fail("delete-manifest.txt:%d: unsupported partition '%s'" % (lineno, part))
        rel_parts = rel.split("/")
        if (not rel or rel.startswith("/") or ".." in rel_parts or "." in rel_parts
                or not rel.startswith("lib/modules/")):
            fail("delete-manifest.txt:%d: unsafe or non-module path '%s'" % (lineno, rel))
        target = os.path.join(root, part, *rel_parts)
        if os.path.islink(target) or os.path.isfile(target):
            os.remove(target)
            deleted += 1
        else:
            absent += 1
    print("kernel66: delete-manifest: removed %d stock module(s) (%d already absent)"
          % (deleted, absent))


def copy_tree(src, dst, label):
    if not os.path.isdir(src):
        fail("%s tree missing (%s)" % (label, src))
    copied = []
    for dirpath, dirnames, filenames in os.walk(src):
        dirnames.sort()
        filenames.sort()
        rel_dir = os.path.relpath(dirpath, src)
        dest_dir = dst if rel_dir == "." else os.path.join(dst, rel_dir)
        os.makedirs(dest_dir, exist_ok=True)
        for name in filenames:
            source = os.path.join(dirpath, name)
            rel = os.path.relpath(source, src).replace(os.sep, "/")
            destination = os.path.join(dest_dir, name)
            try:
                shutil.copy2(source, destination)
            except OSError as exc:
                fail("cannot copy %s: %s" % (source, exc))
            copied.append(rel)
    if not copied:
        fail("%s tree is empty (%s)" % (label, src))
    print("kernel66: %s: copied %d file(s)" % (label, len(copied)))
    return copied


def verify_module_tree(root, fs_entries, fc_entries):
    tree = os.path.join(root, "vendor_dlkm")
    total = 0
    for dirpath, dirnames, filenames in os.walk(tree):
        dirnames.sort()
        filenames.sort()
        for name in filenames:
            path = os.path.join(dirpath, name)
            rel = os.path.relpath(path, root).replace(os.sep, "/")
            key = normalize_key(rel, False)
            total += 1
            if key not in fs_entries:
                fail("vendor_dlkm fs_config is missing %s" % rel)
            if key not in fc_entries:
                fail("vendor_dlkm file_contexts is missing %s" % rel)
            label = fc_entries[key].split(None, 1)[1].strip()
            if rel.startswith("vendor_dlkm/lib/modules/") and label != "u:object_r:vendor_file:s0":
                fail("%s is labeled %s, not u:object_r:vendor_file:s0 (6.6 modules require vendor_file)"
                     % (rel, label))
    if not total:
        fail("vendor_dlkm tree has no files (%s)" % tree)
    print("kernel66: vendor_dlkm: %d file(s) labeled and configured" % total)


def verify_copied(root, copied, fs_entries, fc_entries, part):
    for rel in copied:
        full = part + "/" + rel
        if full not in fs_entries:
            fail("%s is missing from fs_config after the merge (mode would be guessed)" % full)
        if full not in fc_entries:
            fail("%s is missing from file_contexts after the merge (label would be guessed)" % full)


def main(argv):
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    root, source = argv[1], argv[2]
    if not os.path.isdir(root):
        fail("base fs root missing (%s)" % root)
    if not os.path.isdir(source):
        fail("kernel66 dir missing (%s)" % source)
    for part in PARTITIONS:
        if not os.path.isdir(os.path.join(root, part)):
            fail("%s is not extracted in %s (the base must ship it)" % (part, root))

    apply_manifest(root, os.path.join(source, "delete-manifest.txt"))
    vendor_files = copy_tree(os.path.join(source, "vendor"),
                             os.path.join(root, "vendor"), "vendor")
    dlkm_files = copy_tree(os.path.join(source, "vendor_dlkm"),
                           os.path.join(root, "vendor_dlkm"), "vendor_dlkm")
    runtime_fc = os.path.join(root, "vendor", "etc", "selinux", "vendor_file_contexts")
    if not os.path.isfile(runtime_fc):
        fail("vendor/etc/selinux/vendor_file_contexts is missing after the overlay")

    config = os.path.join(root, "config")
    vendor_fs_delta = split_fs_config(os.path.join(source, "vendor_fs_config"))
    vendor_fs = merge_entries(
        os.path.join(config, "vendor_fs_config"), "vendor_fs_config",
        vendor_fs_delta["vendor"], "kernel66 vendor vendor_fs_config entries", False)
    dlkm_fs = merge_entries(
        os.path.join(config, "vendor_dlkm_fs_config"), "vendor_dlkm_fs_config",
        vendor_fs_delta["vendor_dlkm"],
        "kernel66 vendor_dlkm vendor_fs_config entries", False)
    vendor_fc = merge_config(
        os.path.join(config, "vendor_file_contexts"), "vendor_file_contexts",
        os.path.join(source, "vendor_file_contexts"), "kernel66 vendor_file_contexts", True)
    dlkm_fc = merge_config(
        os.path.join(config, "vendor_dlkm_file_contexts"), "vendor_dlkm_file_contexts",
        os.path.join(source, "vendor_dlkm_file_contexts"),
        "kernel66 vendor_dlkm_file_contexts", True)

    verify_copied(root, vendor_files, vendor_fs, vendor_fc, "vendor")
    verify_copied(root, dlkm_files, dlkm_fs, dlkm_fc, "vendor_dlkm")
    verify_module_tree(root, dlkm_fs, dlkm_fc)
    print("kernel66: overlay verified (%d vendor, %d vendor_dlkm files)"
          % (len(vendor_files), len(dlkm_files)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
