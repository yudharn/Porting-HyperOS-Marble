#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Remove dropped overlays from the OverlayConfig files.

`OverlayConfigParser` reads `<partition>/overlay/config/*.xml` and refuses to
boot when an `<overlay package="...">` entry names an APK that is not in that
partition's `overlay/` directory:

    java.lang.IllegalStateException: overlay X not present in partition
    /product/overlay in /product/overlay/config/config.xml

so removing a broken overlay APK without removing its OverlayConfig entry turns
one bootloop into another. This script rewrites every `*/overlay/config/*.xml`
under the extracted root and drops the entries for the given package names
(the APK's own package, not the package it overrides).

Usage:
    overlay_config_clean.py <root> <package> [<package> ...]
"""

import os
import re
import sys


def overlay_files(root):
    for dirpath, _dirs, files in os.walk(root):
        if os.path.basename(dirpath) != "config":
            continue
        if os.path.basename(os.path.dirname(dirpath)) != "overlay":
            continue
        for name in files:
            if name.endswith(".xml"):
                yield os.path.join(dirpath, name)


def pattern(pkg):
    # <overlay package="pkg" .../> or <overlay package="pkg" ...></overlay>;
    # the attribute may be on its own line and use single or double quotes.
    return re.compile(
        r"[ \t]*<overlay\b[^>]*?\bpackage\s*=\s*([\"'])%s\1[^>]*?"
        r"(?:/>|>.*?</overlay>)[ \t]*\r?\n?" % re.escape(pkg),
        re.S,
    )


def main(argv):
    if len(argv) < 3:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    root = argv[1]
    pkgs = argv[2:]
    pats = [(pkg, pattern(pkg)) for pkg in pkgs]
    changed = 0
    failed = 0
    for path in overlay_files(root):
        try:
            with open(path, encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError as exc:
            print("overlay config: cannot read %s: %s" % (path, exc), file=sys.stderr)
            failed += 1
            continue
        new = text
        got = []
        for pkg, pat in pats:
            new, n = pat.subn("", new)
            if n:
                got.append("%s (%d)" % (pkg, n))
        if new == text:
            continue
        try:
            with open(path, "w", encoding="utf-8", newline="\n") as f:
                f.write(new)
        except OSError as exc:
            print("overlay config: cannot write %s: %s" % (path, exc), file=sys.stderr)
            failed += 1
            continue
        changed += 1
        print("overlay config: %s: removed %s"
              % (path, ", ".join(got)))
    if not changed and not failed:
        print("overlay config: no <overlay> entry for the dropped package(s)")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
