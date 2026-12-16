#!/usr/bin/env python3
"""device_features_unlock.py DIR spec [spec ...]
   device_features_unlock.py --file XML spec [spec ...]

Enables/adds features in every *.xml under DIR (product/etc/device_features).
--file edits exactly one XML (used for mi_ext cust_features, where the sibling
files must stay untouched).
spec = name:type:value   (type: bool | integer | string)
the 'auto' value only applies to smart_fps_value: taken from the highest fps in <integer-array name="fpsList">.

Edits are done as text (regex), not through an XML parser, so the original comments
and formatting stay intact. Existing elements have their value changed, missing ones
are added before </features>. If the same name already exists with another type, it is skipped.
"""
import glob
import os
import re
import sys

TYPES = ("bool", "integer", "string")


def fps_max(text):
    m = re.search(r'<integer-array\s+name="fpsList"\s*>(.*?)</integer-array>', text, re.S)
    if not m:
        return None
    vals = [int(x) for x in re.findall(r'<item>\s*(\d+)\s*</item>', m.group(1))]
    return max(vals) if vals else None


def set_feature(text, name, typ, val):
    """-> (new_text, status)"""
    same = re.compile(r'(<%s\s+name="%s"\s*>)(.*?)(</%s>)' % (typ, re.escape(name), typ), re.S)
    m = same.search(text)
    if m:
        if m.group(2).strip() == val:
            return text, "already %s" % val
        return same.sub(lambda mm: mm.group(1) + val + mm.group(3), text, count=1), "changed (%s -> %s)" % (m.group(2).strip(), val)
    empty = re.compile(r'<%s\s+name="%s"\s*/>' % (typ, re.escape(name)))
    if empty.search(text):
        # <bool name="x"/> carries no value text to rewrite, so give it a body
        return empty.sub(lambda mm: '<%s name="%s">%s</%s>' % (typ, name, val, typ), text, count=1), "changed (empty element -> %s)" % val
    if re.search(r'name="%s"' % re.escape(name), text):
        return text, "SKIPPED: the name already exists with another type/format"
    idx = text.rfind("</features>")
    if idx < 0:
        return text, "SKIPPED: no </features>"
    line = '    <%s name="%s">%s</%s>\n' % (typ, name, val, typ)
    # insert at the start of the </features> line
    start = text.rfind("\n", 0, idx) + 1
    if text[start:idx].strip() == "":
        idx = start
    return text[:idx] + line + text[idx:], "added (%s)" % val


def main():
    args = sys.argv[1:]
    only = None
    if args and args[0] == "--file":
        if len(args) < 3:
            print("usage: device_features_unlock.py --file XML name:type:value ...", file=sys.stderr)
            return 2
        only = args[1]
        spec_args = args[2:]
        d = os.path.dirname(only)
    else:
        if len(args) < 2:
            print("usage: device_features_unlock.py DIR name:type:value ...\n"
                  "       device_features_unlock.py --file XML name:type:value ...", file=sys.stderr)
            return 2
        d = args[0]
        spec_args = args[1:]
    specs = []
    for s in spec_args:
        parts = s.split(":", 2)
        if len(parts) != 3 or parts[1] not in TYPES:
            print("invalid spec: %s" % s, file=sys.stderr)
            return 2
        specs.append(parts)
    files = [only] if only else sorted(glob.glob(os.path.join(d, "*.xml")))
    if not files or (only and not os.path.isfile(only)):
        print("no *.xml in %s" % (only or d), file=sys.stderr)
        return 1
    for f in files:
        with open(f, encoding="utf-8", newline="") as fh:
            text = fh.read()
        orig = text
        for name, typ, val in specs:
            if val == "auto":
                v = fps_max(text)
                if v is None:
                    print("%s: %s skipped (no fpsList, the auto value cannot be determined)" % (os.path.basename(f), name))
                    continue
                val = str(v)
            text, st = set_feature(text, name, typ, val)
            print("%s: %s -> %s" % (os.path.basename(f), name, st))
        if text != orig:
            with open(f, "w", encoding="utf-8", newline="") as fh:
                fh.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
