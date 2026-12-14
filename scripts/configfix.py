#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Normalize and verify the fs_config / file_contexts of an extracted partition.

Why this exists
---------------
`extract.erofs` writes the config keys relative to the image root, with the
mount point stripped: a file that lives at `/system/bin/init` on the device and
at `system/bin/init` in the extracted folder is written as `/bin/init`.  The
toolkit's fspatch.py / contextpatch.py, e2fsdroid and mkfs.erofs look the paths
up *with* the mount point (`system/bin/init`), so every lookup misses and both
repackers fall back to their defaults: every file gets `root:root` and
`u:object_r:system_file`, instead of the real owner/mode/label.  The repack
still "succeeds", and with SELinux enforcing the ROM cannot boot (issue #2).

The extractors disagree between builds: imgextractor (ext4) already writes
`system/...`, some extract.erofs builds keep the mount point, the 2.0.0 build
used by the workflow strips it.  This script accepts every form, rebuilds both
configs from the extracted tree and writes one canonical form:

    fs_config:      <part>/<path inside the image>   (no leading slash)
    file_contexts:  /<part>/<path inside the image>  (leading slash, escaped)

so fspatch.py / contextpatch.py, e2fsdroid and mkfs.erofs keep the real
uid/gid/mode/label instead of guessing.

The image root needs special care: the repackers look it up as `/<part>`
(e.g. `/system`), not as `/`, so the label of the `/` entry is also written to
`/<part>` and `/<part>/`. On marble the system image is mounted at `/`
(system-as-root), therefore the system image root is forced to
`u:object_r:rootfs:s0`; without it zygote cannot mount `/` as MS_SLAVE.

Usage:
    configfix.py normalize <root> <name>   # rewrite both configs
    configfix.py verify    <root> <name>   # fail if labels/owners look lost
"""

import os
import re
import sys

SELINUX_ESCAPE = re.compile(r"([^-_/a-zA-Z0-9])")

# system binaries that must never all end up as system_file
EXEC_LABELS = {
    "bin/init": "init_exec",
    "bin/servicemanager": "servicemanager_exec",
    "bin/surfaceflinger": "surfaceflinger_exec",
    "bin/keystore2": "keystore",
    "bin/logd": "logd_exec",
    "bin/vold": "vold_exec",
}


def escape(key):
    return SELINUX_ESCAPE.sub(r"\\\1", key)


def unescape(key):
    return key.replace("\\", "")


def load_config(path, is_contexts):
    entries = {}
    if not os.path.isfile(path):
        return entries
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            key, _, rest = line.partition(" ")
            if not rest:
                continue
            entries[unescape(key) if is_contexts else key] = rest
    return entries


def tree_paths(root, name):
    base = os.path.join(root, name)
    rels = []
    for dirpath, dirnames, filenames in os.walk(base):
        for entry in dirnames + filenames:
            full = os.path.join(dirpath, entry)
            rels.append(os.path.relpath(full, base).replace(os.sep, "/"))
    return sorted(rels)


def candidates(name, rel):
    # every key form the extractors have produced: with the mount point and
    # without it, with and without a leading slash
    return ["/%s/%s" % (name, rel), "%s/%s" % (name, rel), "/%s" % rel, rel]


def pick(entries, name, rel):
    for key in candidates(name, rel):
        if key in entries:
            return entries[key]
    return None


def normalize(root, name):
    fs_path = os.path.join(root, "config", name + "_fs_config")
    fc_path = os.path.join(root, "config", name + "_file_contexts")
    fs_in = load_config(fs_path, False)
    fc_in = load_config(fc_path, True)
    rels = tree_paths(root, name)
    if not rels:
        print("configfix: %s: nothing extracted, skipped" % name)
        return 0

    fs_out, fc_out = {}, {}
    fs_miss, fc_miss = [], []
    for rel in rels:
        value = pick(fs_in, name, rel)
        if value is None:
            fs_miss.append(rel)
        else:
            fs_out["%s/%s" % (name, rel)] = value
        label = pick(fc_in, name, rel)
        if label is None:
            fc_miss.append(rel)
        else:
            fc_out[escape("/%s/%s" % (name, rel))] = label

    # keep the root entry (e2fsdroid looks it up as "")
    root_fs = fs_in.get("/") or fs_in.get("/ ")
    if root_fs is None:
        root_fs = "0 0 0755"
    fs_out["/"] = root_fs

    # Root inode label. file_contexts uses "/" for the root of the image, but
    # e2fsdroid and mkfs.erofs look the root inode up under the mount point
    # ("/system"): with only the "/" entry, contextpatch added "/system
    # u:object_r:system_file" and the image root stayed system_file. marble
    # mounts the system image at "/" (system-as-root), so zygote then fails
    # mount("/", MS_SLAVE) with a mounton denial and never starts (issue #2).
    # Write the root label to "/", "/<part>" and "/<part>/".
    # For a nested image (root/system/bin/init) "/<part>" in the extractor
    # output is the real "system" directory, so it must not be used as the
    # root label: only the "/" entry describes the image root there.
    nested = name in rels
    root_fc = fc_in.get("/")
    if root_fc is None and not nested:
        # imgextractor also writes the mount point entry (from lost+found)
        root_fc = fc_in.get("/" + name) or fc_in.get("/" + name + "/")
    if name == "system":
        want = "u:object_r:rootfs:s0"
        got = (root_fc or "").split()[0] if root_fc else ""
        if got != want:
            if got:
                print("configfix: system: image root label %s -> %s "
                      "(marble mounts the system image at /)" % (got, want))
            else:
                print("configfix: system: image root label missing from the extractor "
                      "config, using %s" % want)
        root_fc = want
    if root_fc is not None:
        fc_out["/"] = root_fc
        fc_out[escape("/%s" % name)] = root_fc
        fc_out[escape("/%s/" % name)] = root_fc

    total = len(rels)
    print("configfix: %s: fs_config %d/%d, file_contexts %d/%d entries matched"
          % (name, total - len(fs_miss), total, total - len(fc_miss), total))
    for kind, miss in (("fs_config", fs_miss), ("file_contexts", fc_miss)):
        if miss:
            print("configfix: %s: %s missing for %d path(s), the toolkit will guess: %s"
                  % (name, kind, len(miss), " ".join(miss[:8]) + (" ..." if len(miss) > 8 else "")))
    # a config that matches almost nothing means the keys are in a format we did
    # not expect -> do not silently repack with default labels/owners
    broken = []
    if total > 50 and total - len(fs_miss) < total // 2:
        broken.append("fs_config")
    if total > 50 and total - len(fc_miss) < total // 2:
        broken.append("file_contexts")
    if broken:
        print("configfix: %s: %s matched less than half of the %d paths -> keys/format "
              "not understood (would lose labels/owners), refusing" % (name, "+".join(broken), total),
              file=sys.stderr)
        return 1

    with open(fs_path, "w", encoding="utf-8", newline="\n") as f:
        for key in sorted(fs_out):
            f.write("%s %s\n" % (key, fs_out[key]))
    with open(fc_path, "w", encoding="utf-8", newline="\n") as f:
        for key in sorted(fc_out):
            f.write("%s %s\n" % (key, fc_out[key]))
    return 0


def verify(root, name):
    fs_path = os.path.join(root, "config", name + "_fs_config")
    fc_path = os.path.join(root, "config", name + "_file_contexts")
    fs_cfg = load_config(fs_path, False)
    fc_cfg = load_config(fc_path, True)
    rels = tree_paths(root, name)
    errors = []

    if not fs_cfg or len(fs_cfg) <= 1:
        errors.append("fs_config is empty (only the root entry)")
    if not fc_cfg:
        errors.append("file_contexts is empty")
    if len(rels) > 50:
        fs_have = sum(1 for rel in rels if "%s/%s" % (name, rel) in fs_cfg or rel in fs_cfg)
        fc_have = sum(1 for rel in rels if "/%s/%s" % (name, rel) in fc_cfg or "/%s" % rel in fc_cfg)
        for kind, have in (("fs_config", fs_have), ("file_contexts", fc_have)):
            if have < len(rels) * 9 // 10:
                errors.append("%s covers %d of %d files" % (kind, have, len(rels)))

    # the repackers label the image root with the mount point entry, not "/"
    root_key = "/" + name
    root_val = fc_cfg.get(root_key) or fc_cfg.get(root_key + "/")
    if not root_val:
        errors.append("no file_contexts entry for the image root (%s) -> the root "
                      "inode would be left unlabeled" % root_key)
    elif name == "system":
        got = root_val.split()[0]
        if got != "u:object_r:rootfs:s0":
            errors.append("image root (%s) is labeled %s, not u:object_r:rootfs:s0 -> "
                          "zygote cannot mount / as MS_SLAVE" % (root_key, got))

    labels = {v.split()[0] for v in fc_cfg.values() if v.split()}
    if len(rels) > 100 and len(labels) == 1:
        msg = "every file has the same SELinux label '%s'" % next(iter(labels))
        if name == "system":
            errors.append(msg)
        else:
            print("configfix: %s: warning: %s" % (name, msg))

    if name == "system":
        same = []
        for suffix, want in EXEC_LABELS.items():
            # the donor system image can nest the whole tree one level down
            # (root/system/bin/init -> rel "system/bin/init"), so match by suffix
            matches = [r for r in rels if r == suffix or r.endswith("/" + suffix)]
            if not matches:
                continue
            rel = min(matches, key=len)
            value = pick(fc_cfg, name, rel) or ""
            label = value.split()[0] if value.split() else ""
            if label == "u:object_r:system_file:s0":
                same.append(rel)
            elif label and want not in label:
                print("configfix: system: %s has label %s (expected something like %s)"
                      % (rel, label, want))
        if len(same) >= 3:
            errors.append("%d core system binaries are labeled system_file (%s)"
                          % (len(same), ", ".join(same[:5])))

    if errors:
        for err in errors:
            print("configfix: %s: %s" % (name, err), file=sys.stderr)
        return 1
    print("configfix: %s: configs look sane (%d files, %d labels, root %s)"
          % (name, len(rels), len(labels), root_val.split()[0] if root_val else "missing"))
    return 0


def main(argv):
    if len(argv) != 4 or argv[1] not in ("normalize", "verify"):
        print("usage: configfix.py normalize|verify <root> <partition>", file=sys.stderr)
        return 2
    mode, root, name = argv[1], argv[2], argv[3]
    if not os.path.isdir(os.path.join(root, name)):
        print("configfix: %s/%s not found" % (root, name), file=sys.stderr)
        return 1
    return normalize(root, name) if mode == "normalize" else verify(root, name)


if __name__ == "__main__":
    sys.exit(main(sys.argv))
