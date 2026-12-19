#!/usr/bin/env python3
"""Apply the HWCodecFix v1.7 codec XML fix to the base vendor tree.

The Android 17 donor framework looks for the media codec XMLs under the
`_canoe_sku3` variant name in /vendor/etc, while marble's stock vendor ships
the `_ukee` variant (or whatever `ro.media.xml_variant.codecs` names). The
framework then finds no hardware codec entries and video playback falls back
to the software codecs.

This is the build-time equivalent of the HWCodecFix-v1.7.zip Magisk module:
it patches the stock vendor XMLs and creates the variant the framework looks
for, so no module/KernelSU is needed on the phone:

  * `c2.qti.{avc,hevc,vp9}.decoder*` gets `rank="1"` (highest priority)
  * `c2.android.*.decoder` video entries get `rank="512"` (software last)
  * `media_codecs_canoe_sku3.xml` is created from the stock variant XML and
    `media_codecs_performance_canoe_sku3.xml` from the performance XML
  * new files get the fs_config owner/mode and SELinux label of the stock
    file they were copied from

Existing rank attributes on the patched lines are removed first, so running
the patch twice gives the same result. A malformed file (duplicate rank in
one tag, or a changed MediaCodec count) aborts the build instead of packing
a broken XML. The enforced variant must exist at the end, otherwise the
build fails loudly.

Usage: hw_codec_fix.py <base_fs_root>
"""

import os
import re
import sys

ENFORCED = "_canoe_sku3"
DEFAULT_VARIANT = "_ukee"
PROP = "ro.media.xml_variant.codecs"

SELINUX_ESCAPE = re.compile(r"([^-_/a-zA-Z0-9])")

HW_LINE = re.compile(r'<MediaCodec name="c2\.qti\.(?:avc|hevc|vp9)\.decoder')
HW_TARGET = re.compile(r'(<MediaCodec name="c2\.qti\.(?:avc|hevc|vp9)\.decoder[a-z_.]*")')
SW_LINE = re.compile(r'<MediaCodec name="c2\.android\.[a-z0-9]+\.decoder" type="video/')
SW_TARGET = re.compile(r'(<MediaCodec name="c2\.android\.[a-z0-9]+\.decoder" type="video/[^"]*")')
RANK = re.compile(r'\s+rank="[0-9]+"')
DUP_RANK = re.compile(r'rank="[0-9]+"[^>]*rank="')

RUNTIME_FC = [
    ("/(vendor|system/vendor)/etc/media_codecs%s\\.xml" % ENFORCED),
    ("/(vendor|system/vendor)/etc/media_codecs_performance%s\\.xml" % ENFORCED),
]


def read_text(path):
    with open(path, encoding="utf-8", errors="replace", newline="") as f:
        return f.read()


def write_text(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(text)


def read_prop(path, key):
    if not os.path.isfile(path):
        return ""
    value = ""
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            if k.strip() == key:
                value = v.strip()
    return value


def detect_variant(root):
    # same property the framework reads; vendor is loaded before odm
    value = ""
    for rel in ("vendor/build.prop", "odm/etc/build.prop"):
        value = read_prop(os.path.join(root, rel), PROP) or value
    return value or DEFAULT_VARIANT


def patch_lines(text, line_re, target_re, rank):
    out = []
    count = 0
    for line in text.splitlines(keepends=True):
        if line_re.search(line):
            line = RANK.sub("", line)
            line, n = target_re.subn(
                lambda m: '%s rank="%d"' % (m.group(1), rank), line, count=1)
            count += n
        out.append(line)
    return "".join(out), count


def valid(orig, new):
    return not DUP_RANK.search(new) and orig.count("<MediaCodec ") == new.count("<MediaCodec ")


def patch_file(path, line_re, target_re, rank, label):
    """Patch a file in place (or write it), return number of ranked codecs."""
    orig = read_text(path)
    patched, count = patch_lines(orig, line_re, target_re, rank)
    if count == 0:
        print("hw-codec: %s: no matching codec entries, left unchanged" % label)
        return 0
    if not valid(orig, patched):
        raise SystemExit("hw-codec: %s: patch produced duplicate rank attributes or changed "
                         "the MediaCodec count -> refusing to pack a broken XML" % label)
    write_text(path, patched)
    return count


def copy_file(src, dst, label):
    with open(src, "rb") as f:
        data = f.read()
    with open(dst, "wb") as f:
        f.write(data)
    print("hw-codec: %s created from %s" % (label, os.path.basename(src)))


def escape(key):
    return SELINUX_ESCAPE.sub(r"\\\1", key)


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


def copy_config_entry(root, dst_rel, src_rel):
    """Add fs_config/file_contexts entries for a new vendor file."""
    fs_path = os.path.join(root, "config", "vendor_fs_config")
    fc_path = os.path.join(root, "config", "vendor_file_contexts")
    fs_lines = read_text(fs_path).splitlines()
    new_fs = "vendor/" + dst_rel
    ref_fs = "vendor/" + src_rel
    idx, _ = find_entry(fs_lines, new_fs)
    if idx is None:
        idx, _ = find_entry(fs_lines, "/" + new_fs)
    if idx is None:
        ridx, rline = find_entry(fs_lines, ref_fs)
        if ridx is None:
            ridx, rline = find_entry(fs_lines, "/" + ref_fs)
        if rline is None:
            raise SystemExit("hw-codec: no fs_config entry for vendor/%s" % src_rel)
        value = rline.strip().split(None, 1)[1]
        fs_lines.append(new_fs + " " + value)
        write_text(fs_path, "\n".join(fs_lines) + "\n")
        print("hw-codec: fs_config %s = %s" % (new_fs, value))

    fc_lines = read_text(fc_path).splitlines()
    want_new = "/vendor/" + dst_rel
    want_ref = "/vendor/" + src_rel
    idx, _ = find_entry(fc_lines, want_new, unescape=True)
    if idx is None:
        ridx, rline = find_entry(fc_lines, want_ref, unescape=True)
        if rline is None:
            raise SystemExit("hw-codec: no file_contexts entry for /vendor/%s" % src_rel)
        value = rline.strip().split(None, 1)[1]
        fc_lines.append(escape(want_new) + " " + value)
        write_text(fc_path, "\n".join(fc_lines) + "\n")
        print("hw-codec: file_contexts %s = %s" % (want_new, value))


def add_runtime_contexts(root, patterns):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_file_contexts")
    if not patterns:
        return
    if not os.path.isfile(path):
        raise SystemExit("hw-codec: vendor/etc/selinux/vendor_file_contexts missing")
    lines = read_text(path).splitlines()
    patterns = sorted(patterns)
    existing = set()
    for line in lines:
        s = line.strip()
        if s and not s.startswith("#"):
            existing.add(s.split()[0])
    changed = False
    for pattern in patterns:
        if pattern in existing:
            continue
        lines.append(pattern + " u:object_r:vendor_configs_file:s0")
        print("hw-codec: vendor_file_contexts %s = u:object_r:vendor_configs_file:s0" % pattern)
        changed = True
    if changed:
        write_text(path, "\n".join(lines) + "\n")


def main(argv):
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    root = argv[1]
    vendor = os.path.join(root, "vendor")
    etc = os.path.join(vendor, "etc")
    if not os.path.isdir(etc):
        print("hw-codec: %s does not exist (the base vendor was not extracted?)" % etc,
              file=sys.stderr)
        return 1
    if not os.path.isfile(os.path.join(root, "config", "vendor_fs_config")):
        print("hw-codec: config/vendor_fs_config missing (extract/config normalize did not run?)",
              file=sys.stderr)
        return 1

    variant = detect_variant(root)
    if variant == ENFORCED:
        print("hw-codec: stock vendor already uses variant %s" % variant)

    main_name = "media_codecs%s.xml" % variant
    if not os.path.isfile(os.path.join(etc, main_name)):
        # property unset/stale: fall back to the only stock variant XML present
        cands = []
        for name in sorted(os.listdir(etc)):
            m = re.match(r"media_codecs(_[A-Za-z0-9]+)\.xml$", name)
            if m and m.group(1) != ENFORCED:
                cands.append(m.group(1))
        if len(cands) == 1:
            print("hw-codec: %s missing, using the stock variant %s" % (main_name, cands[0]))
            variant = cands[0]
            main_name = "media_codecs%s.xml" % variant
        else:
            print("hw-codec: %s missing in vendor/etc; cannot build the %s variant "
                  "(set %s or check the base ROM vendor files)"
                  % (main_name, ENFORCED, PROP), file=sys.stderr)
            return 1

    main_src = os.path.join(etc, main_name)
    enforced_name = "media_codecs%s.xml" % ENFORCED
    enforced_path = os.path.join(etc, enforced_name)
    created = []   # (dst rel, src rel)
    patterns = []

    # 1. Patch the stock variant XML in place, then use it for the enforced name.
    n = patch_file(main_src, HW_LINE, HW_TARGET, 1, main_name)
    if n == 0:
        print("hw-codec: %s has no hardware decoder entries to rank" % main_name, file=sys.stderr)
        return 1
    print("hw-codec: %s: %d hardware decoder(s) ranked 1" % (main_name, n))
    if enforced_name != main_name:
        copy_file(main_src, enforced_path, enforced_name)
        created.append(("etc/" + enforced_name, "etc/" + main_name))
        patterns.append(RUNTIME_FC[0])

    # 2. The variant vendor XML.
    vendor_name = "media_codecs%s_vendor.xml" % variant
    vendor_path = os.path.join(etc, vendor_name)
    if os.path.isfile(vendor_path):
        n = patch_file(vendor_path, HW_LINE, HW_TARGET, 1, vendor_name)
        if n:
            print("hw-codec: %s: %d hardware decoder(s) ranked 1" % (vendor_name, n))

    # 3. The generic include/fallback XML.
    generic_path = os.path.join(etc, "media_codecs.xml")
    if os.path.isfile(generic_path):
        n = patch_file(generic_path, HW_LINE, HW_TARGET, 1, "media_codecs.xml")
        if n:
            print("hw-codec: media_codecs.xml: %d hardware decoder(s) ranked 1" % n)

    # 4. Performance XML: just a copy under the enforced name.
    perf_name = "media_codecs_performance%s.xml" % variant
    perf_src = os.path.join(etc, perf_name)
    perf_dst_name = "media_codecs_performance%s.xml" % ENFORCED
    perf_dst = os.path.join(etc, perf_dst_name)
    if os.path.isfile(perf_src) and perf_dst_name != perf_name:
        copy_file(perf_src, perf_dst, perf_dst_name)
        created.append(("etc/" + perf_dst_name, "etc/" + perf_name))
        patterns.append(RUNTIME_FC[1])
    elif not os.path.isfile(perf_src):
        print("hw-codec: %s missing, performance XML copy skipped" % perf_name)

    # 5. Software decoders last in the google c2 video XML.
    sw_name = "media_codecs_google_c2_video.xml"
    sw_path = os.path.join(etc, sw_name)
    if os.path.isfile(sw_path):
        n = patch_file(sw_path, SW_LINE, SW_TARGET, 512, sw_name)
        if n:
            print("hw-codec: %s: %d software decoder(s) ranked 512" % (sw_name, n))

    if not os.path.isfile(enforced_path):
        print("hw-codec: %s was not created -> aborting" % enforced_name, file=sys.stderr)
        return 1

    for dst_rel, src_rel in created:
        copy_config_entry(root, dst_rel, src_rel)
    add_runtime_contexts(root, patterns)

    print("hw-codec: variant %s -> %s ready (%d new file(s))"
          % (variant, ENFORCED, len(created)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
