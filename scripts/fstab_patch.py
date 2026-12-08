#!/usr/bin/env python3
"""
fstab_patch.py - patch the Android fstab (vendor/etc/fstab.* and the first-stage fstab
in the vendor_boot ramdisk) for the ported ROM.

  fstab_patch.py <fstab> [--no-avb] [--no-encrypt]
                         [--ext4 "vendor odm"] [--rw "vendor odm"]

--no-avb      remove the avb, avb=* and avb_keys=* flags
--no-encrypt  remove fileencryption=, metadata_encryption=, keydirectory=,
              forceencrypt=, forcefdeorfbe=, encryptable=, inlinecrypt
--ext4 LIST   make sure each mount point in LIST has an ext4 line (built from the
              erofs line if missing, put first so it is tried first)
--rw LIST     ext4 lines for the mount points in LIST are mounted rw (not ro)
"""
import argparse
import sys

ENCRYPT_PREFIXES = ("fileencryption", "metadata_encryption", "keydirectory",
                    "forceencrypt", "forcefdeorfbe", "encryptable", "inlinecrypt")


def mount_name(mnt):
    return mnt.strip("/") or "/"


def patch(path, no_avb, no_encrypt, ext4_set, rw_set):
    with open(path, encoding="utf-8", errors="surrogateescape") as f:
        lines = f.read().splitlines()

    entries = []  # (is_entry, raw_or_fields)
    for line in lines:
        s = line.strip()
        if not s or s.startswith("#"):
            entries.append((False, line))
            continue
        fields = s.split()
        if len(fields) < 4:
            entries.append((False, line))
            continue
        if len(fields) == 4:
            fields.append("defaults")
        entries.append((True, fields))

    changes = []

    # 1. fsmgr flags
    for is_entry, fields in entries:
        if not is_entry:
            continue
        flags = fields[4].split(",")
        new = []
        for fl in flags:
            key = fl.split("=", 1)[0]
            if no_avb and (key == "avb" or key.startswith("avb_") or key.startswith("avb=")):
                continue
            if no_encrypt and key.startswith(ENCRYPT_PREFIXES):
                continue
            new.append(fl)
        if not new:
            new = ["defaults"]
        if new != flags:
            changes.append("%s: fsmgr %s -> %s" % (fields[1], fields[4], ",".join(new)))
            fields[4] = ",".join(new)

    # 2. ext4 lines for converted partitions
    out = []
    has_ext4 = {}
    for is_entry, fields in entries:
        if is_entry and fields[2] == "ext4":
            has_ext4[mount_name(fields[1])] = True
    added = set()
    for is_entry, fields in entries:
        if is_entry:
            name = mount_name(fields[1])
            if (name in ext4_set and not has_ext4.get(name) and name not in added
                    and fields[2] in ("erofs", "f2fs")):
                clone = list(fields)
                clone[2] = "ext4"
                clone[3] = "ro,barrier=1,discard"
                out.append((True, clone))
                added.add(name)
                changes.append("%s: add ext4 line (from %s)" % (fields[1], fields[2]))
        out.append((is_entry, fields))

    # 3. rw for ext4 lines
    for is_entry, fields in out:
        if not is_entry or fields[2] != "ext4":
            continue
        if mount_name(fields[1]) not in rw_set:
            continue
        opts = fields[3].split(",")
        if "ro" in opts:
            opts = ["rw" if o == "ro" else o for o in opts]
            changes.append("%s: ro -> rw" % fields[1])
            fields[3] = ",".join(opts)

    with open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
        for is_entry, item in out:
            if is_entry:
                f.write("%-56s %-24s %-8s %-40s %s\n"
                        % (item[0], item[1], item[2], item[3], " ".join(item[4:])))
            else:
                f.write(item + "\n")

    for c in changes:
        print("  [fstab] " + c)
    if not changes:
        print("  [fstab] no changes: " + path)


def _set(value):
    return {x for x in value.replace(",", " ").split() if x}


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("fstab")
    ap.add_argument("--no-avb", action="store_true")
    ap.add_argument("--no-encrypt", action="store_true")
    ap.add_argument("--ext4", default="", help="mount point list (spaces/commas)")
    ap.add_argument("--rw", default="", help="mount point list (spaces/commas)")
    a = ap.parse_args()
    patch(a.fstab, a.no_avb, a.no_encrypt, _set(a.ext4), _set(a.rw))


if __name__ == "__main__":
    sys.exit(main())
