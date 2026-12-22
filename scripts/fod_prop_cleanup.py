#!/usr/bin/env python3
"""Strip donor fingerprint-on-display props from the ported build.props.

The HyperOS 4 donor sets its own FOD flags, coordinates, target area and
slide settings in its build.props.  Marble has a different fingerprint
sensor and its stock vendor/odm settings must win, so drop the donor FOD
properties from the ported system/system, system_ext, product and mi_ext
build.props (the base vendor/odm props are left untouched).

Usage: fod_prop_cleanup.py <port_root>
"""
import os
import sys

FOD_KEYS = (
    "ro.hardware.fp.fod",
    "ro.hardware.fp.fod.c",
    "ro.hardware.fp.fod.touch.ctl.version",
    "ro.hardware.fp.tddi",
    "persist.vendor.sys.fp.fod.location.X_Y",
    "persist.vendor.sys.fp.fod.size.width_height",
    "persist.vendor.sys.fp.fod.us.target",
    "persist.vendor.sys.fp.fod.slide",
)
FOD_KEY_SET = set(FOD_KEYS)
PROP_FILES = (
    "system/system/build.prop",
    "system_ext/etc/build.prop",
    "product/etc/build.prop",
    "mi_ext/etc/build.prop",
)


def clean_file(root, rel):
    path = os.path.join(root, rel)
    if not os.path.isfile(path):
        return 0
    with open(path, encoding="utf-8", errors="surrogateescape", newline="") as f:
        lines = f.readlines()
    kept = []
    removed = 0
    for line in lines:
        body = line.strip()
        if body and not body.startswith("#") and "=" in body:
            key = body.split("=", 1)[0].strip()
            if key in FOD_KEY_SET:
                removed += 1
                print("fod-prop: removed %s from %s" % (key, rel))
                continue
        kept.append(line)
    if removed:
        with open(path, "w", encoding="utf-8", errors="surrogateescape", newline="") as f:
            f.writelines(kept)
    return removed


def main(argv):
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    root = argv[1]
    total = 0
    for rel in PROP_FILES:
        total += clean_file(root, rel)
    if total:
        print("fod-prop: removed %d donor FOD prop(s)" % total)
    else:
        print("fod-prop: no donor FOD properties to remove")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
