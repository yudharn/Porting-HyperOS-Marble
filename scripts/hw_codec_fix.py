#!/usr/bin/env python3
"""Apply the HWCodecFix v1.7 codec XML fix to the port's base vendor tree.

The Android framework picks its media codec XML names from the runtime
properties `ro.media.xml_variant.codecs` and
`ro.media.xml_variant.codecs_performance`:

    media_codecs<variant>.xml
    media_codecs_performance<performance_variant>.xml

and searches for them in /product/etc, /odm/etc, /vendor/etc and
/system/etc. The donor ROM may use any variant suffix (stock marble vendor
ships `_ukee`, an Android 17 HyperOS donor may ask for `_canoe_sku3`,
`_anorak`, ...), and a cross-version port replaces the donor vendor with
marble's vendor. If the requested XMLs are missing the framework finds no
hardware codec entries and video playback falls back to software codecs.

This is the build-time equivalent of the HWCodecFix-v1.7.zip Magisk module:
it patches the stock vendor XMLs and creates the exact variant XMLs the
ported ROM's effective properties request, so no module/KernelSU is needed
on the phone:

  * `c2.qti.{avc,hevc,vp9}.decoder*` gets `rank="1"` (highest priority)
  * `c2.android.*.decoder` video entries get `rank="512"` (software last)
  * `media_codecs<requested>.xml` is created from the stock variant XML
    (patched in place when the stock file already has that name) and
    `media_codecs_performance<requested_perf>.xml` from the stock
    performance XML
  * new files get the fs_config owner/mode and SELinux label of the stock
    file they were copied from

The effective properties are resolved using Android init load order
(system -> system_ext -> vendor -> odm -> product -> mi_ext), including
`import` lines and the base vendor/odm + donor system/product/mi_ext split
of the port. Existing rank attributes on the patched lines are removed
first, so running the patch twice gives the same result. A malformed file
(duplicate rank in one tag, or a changed MediaCodec count) aborts the build
instead of packing a broken XML. The requested variant XML must exist at
the end, otherwise the build fails loudly.

Usage: hw_codec_fix.py [--sku DEVICE] <base_fs_root> [port_fs_root]
"""

import argparse
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from prop_effective import load as load_prop_file

CODECS_PROP = "ro.media.xml_variant.codecs"
PERF_PROP = "ro.media.xml_variant.codecs_performance"

# A variant is concatenated directly after "media_codecs" by the framework.
# Restrict it to safe filename characters and reject path tricks.
SAFE_VARIANT = re.compile(r"^[A-Za-z0-9_.-]*$")

SELINUX_ESCAPE = re.compile(r"([^-_/a-zA-Z0-9])")

HW_LINE = re.compile(r'<MediaCodec name="c2\.qti\.(?:avc|hevc|vp9)\.decoder')
HW_TARGET = re.compile(r'(<MediaCodec name="c2\.qti\.(?:avc|hevc|vp9)\.decoder[a-z_.]*")')
SW_LINE = re.compile(r'<MediaCodec name="c2\.android\.[a-z0-9]+\.decoder" type="video/')
SW_TARGET = re.compile(r'(<MediaCodec name="c2\.android\.[a-z0-9]+\.decoder" type="video/[^"]*")')
RANK = re.compile(r'\s+rank="[0-9]+"')
DUP_RANK = re.compile(r'rank="[0-9]+"[^>]*rank="')


def read_text(path):
    with open(path, encoding="utf-8", errors="replace", newline="") as f:
        return f.read()


def write_text(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(text)


def validate_variant(value, prop):
    if not SAFE_VARIANT.fullmatch(value) or ".." in value or value in (".", ".."):
        raise SystemExit("hw-codec: invalid %s value %r -> refusing unsafe codec XML name"
                         % (prop, value))


def main_name(variant):
    return "media_codecs%s.xml" % variant


def perf_name(variant):
    return "media_codecs_performance%s.xml" % variant


def content_dir(fs_root, part):
    if part == "system":
        nested = os.path.join(fs_root, "system", "system")
        if os.path.isdir(nested):
            return nested
        return os.path.join(fs_root, "system")
    return os.path.join(fs_root, part)


def layout_roots(base_root, port_root):
    """Return the runtime content roots per partition.

    vendor/odm always come from the base (marble) image; the ported
    partitions prefer the donor tree when present, otherwise the base copy.
    """
    roots = {}
    for part in ("system", "system_ext", "vendor", "odm", "product", "mi_ext"):
        if part in ("vendor", "odm"):
            fs = base_root if os.path.isdir(os.path.join(base_root, part)) else (port_root or base_root)
        else:
            fs = port_root if (port_root and os.path.isdir(os.path.join(port_root, part))) else base_root
        roots[part] = content_dir(fs, part)
    return roots


def prop_maps(roots):
    return {
        "/system": roots["system"],
        "/system_ext": roots["system_ext"],
        "/vendor": roots["vendor"],
        "/odm": roots["odm"],
        "/product": roots["product"],
        "/mi_ext": roots["mi_ext"],
    }


def load_props(files, maps, sku):
    props, src, seen = {}, {}, set()
    for label, path in files:
        load_prop_file(path, label, props, src, maps, sku, seen)
    return props


def partition_files(label, content, part):
    """Files init loads for a partition, in order (canonical /etc/build.prop
    with the legacy default.prop/build.prop fallback)."""
    canon = os.path.join(content, "etc", "build.prop")
    if part == "system":
        return [(label, os.path.join(content, "build.prop"))]
    if part == "vendor":
        return [(label, os.path.join(content, "default.prop")),
                (label, os.path.join(content, "build.prop"))]
    if os.path.isfile(canon):
        return [(label, canon)]
    return [(label, os.path.join(content, "default.prop")),
            (label, os.path.join(content, "build.prop"))]


def effective_props(base_root, port_root, sku):
    """Properties as Android init loads them at runtime after the port merge."""
    roots = layout_roots(base_root, port_root)
    files = []
    for part, label in (("system", "system"), ("system_ext", "system_ext"),
                        ("vendor", "vendor"), ("odm", "odm"),
                        ("product", "product"), ("mi_ext", "mi_ext")):
        files.extend(partition_files(label, roots[part], part))
    return load_props(files, prop_maps(roots), sku)


def base_props(base_root, sku):
    """Vendor/odm properties of the stock base image (for its stock variant)."""
    roots = layout_roots(base_root, None)
    files = []
    files.extend(partition_files("vendor", roots["vendor"], "vendor"))
    files.extend(partition_files("odm", roots["odm"], "odm"))
    return load_props(files, prop_maps(roots), sku)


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
    os.makedirs(os.path.dirname(dst), exist_ok=True)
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


def runtime_etc_pattern(filename):
    return "/(vendor|system/vendor)/etc/" + re.escape(filename)


def scan_main_variants(etc, exclude=()):
    """Suffixed main media_codecs XML variants in vendor/etc (no includes/helpers)."""
    out = []
    for name in sorted(os.listdir(etc)):
        if name in exclude or not (name.startswith("media_codecs") and name.endswith(".xml")):
            continue
        if name == "media_codecs.xml":
            continue
        suffix = name[len("media_codecs"):-len(".xml")]
        if not suffix.startswith("_"):
            continue
        if suffix.endswith("_vendor"):
            continue
        if suffix.startswith(("_performance", "_shaping", "_google", "_c2")):
            continue
        out.append((suffix, os.path.join(etc, name)))
    return out


def scan_perf_variants(etc, exclude=()):
    out = []
    for name in sorted(os.listdir(etc)):
        if name in exclude:
            continue
        m = re.fullmatch(r"media_codecs_performance(_[A-Za-z0-9_.-]+)\.xml", name)
        if not m or m.group(1).endswith("_vendor"):
            continue
        out.append((m.group(1), os.path.join(etc, name)))
    return out


def find_stock_main(etc, bprops, requested_variant):
    if CODECS_PROP in bprops:
        v = bprops[CODECS_PROP]
        validate_variant(v, CODECS_PROP)
        p = os.path.join(etc, main_name(v))
        if os.path.isfile(p):
            return v, p
    target_name = main_name(requested_variant)
    cands = scan_main_variants(etc, exclude={target_name})
    if len(cands) == 1:
        print("hw-codec: %s missing or unset, using the stock variant %s"
              % (target_name, cands[0][0]))
        return cands[0]
    if len(cands) == 0:
        generic = os.path.join(etc, "media_codecs.xml")
        if os.path.isfile(generic):
            return "", generic
        raise SystemExit("hw-codec: cannot find the stock vendor codec XML "
                         "(expected %s or media_codecs.xml; set %s or check the base ROM vendor files)"
                         % (target_name, CODECS_PROP))
    raise SystemExit("hw-codec: ambiguous stock vendor codec XML variants (%s); cannot choose source"
                     % ", ".join(suffix for suffix, _ in cands))


def find_stock_perf(etc, bprops, stock_codecs_variant, requested_variant):
    if PERF_PROP in bprops:
        v = bprops[PERF_PROP]
        validate_variant(v, PERF_PROP)
        p = os.path.join(etc, perf_name(v))
        if os.path.isfile(p):
            return v, p
    for variant in (stock_codecs_variant, ""):
        p = os.path.join(etc, perf_name(variant))
        if os.path.isfile(p):
            return variant, p
    target_name = perf_name(requested_variant)
    cands = scan_perf_variants(etc, exclude={target_name})
    if len(cands) == 1:
        return cands[0]
    if len(cands) > 1:
        raise SystemExit("hw-codec: ambiguous stock vendor performance XML variants (%s); "
                         "cannot choose source" % ", ".join(v for v, _ in cands))
    return None, None


def main(argv):
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument("--sku", default="", help="device codename for ${ro.boot.product.hardware.sku} imports")
    ap.add_argument("base_fs_root")
    ap.add_argument("port_fs_root", nargs="?")
    try:
        args = ap.parse_args(argv[1:])
    except SystemExit as exc:
        if exc.code == 2:
            print(__doc__, file=sys.stderr)
        raise

    root = args.base_fs_root
    port_root = args.port_fs_root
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

    props = effective_props(root, port_root, args.sku)
    bprops = base_props(root, args.sku)
    eff_codecs = props.get(CODECS_PROP, "")
    eff_perf = props.get(PERF_PROP, "")
    validate_variant(eff_codecs, CODECS_PROP)
    validate_variant(eff_perf, PERF_PROP)

    created = []   # (dst rel, src rel)
    patterns = []
    patched = set()

    # 1. The codecs XML requested at runtime.
    requested_main = main_name(eff_codecs)
    target_main = os.path.join(etc, requested_main)
    stock_variant = bprops.get(CODECS_PROP)
    if stock_variant is not None:
        validate_variant(stock_variant, CODECS_PROP)

    if os.path.isfile(target_main):
        if stock_variant is None:
            suffix = requested_main[len("media_codecs"):-len(".xml")]
            stock_variant = suffix if suffix.startswith("_") else ""
        n = patch_file(target_main, HW_LINE, HW_TARGET, 1, requested_main)
        if n == 0:
            print("hw-codec: %s has no hardware decoder entries to rank" % requested_main,
                  file=sys.stderr)
            return 1
        patched.add(os.path.realpath(target_main))
        print("hw-codec: %s: %d hardware decoder(s) ranked 1" % (requested_main, n))
    else:
        stock_variant, stock_main = find_stock_main(etc, bprops, eff_codecs)
        stock_name = main_name(stock_variant)
        n = patch_file(stock_main, HW_LINE, HW_TARGET, 1, stock_name)
        if n == 0:
            print("hw-codec: %s has no hardware decoder entries to rank" % stock_name,
                  file=sys.stderr)
            return 1
        patched.add(os.path.realpath(stock_main))
        print("hw-codec: %s: %d hardware decoder(s) ranked 1" % (stock_name, n))
        copy_file(stock_main, target_main, requested_main)
        created.append(("etc/" + requested_main, "etc/" + stock_name))
        patterns.append(runtime_etc_pattern(requested_main))

    # 1b. If an earlier search path (product/odm) already ships the requested
    # XML, the framework picks that file before /vendor/etc. Rank it too.
    roots = layout_roots(root, port_root)
    for part in ("product", "odm"):
        earlier_etc = os.path.join(roots[part], "etc")
        earlier = os.path.join(earlier_etc, requested_main)
        if os.path.isfile(earlier) and os.path.realpath(earlier) not in patched:
            n = patch_file(earlier, HW_LINE, HW_TARGET, 1,
                           os.path.join(part, "etc", requested_main))
            patched.add(os.path.realpath(earlier))
            if n:
                print("hw-codec: %s: %d hardware decoder(s) ranked 1 (earlier search path)"
                      % (os.path.join(part, "etc", requested_main), n))
            else:
                print("hw-codec: warning: %s shadows /vendor/etc/%s but has no c2.qti hardware "
                      "decoder entries" % (os.path.join(part, "etc", requested_main), requested_main),
                      file=sys.stderr)
            if os.path.isdir(earlier_etc):
                for name in sorted(os.listdir(earlier_etc)):
                    path = os.path.join(earlier_etc, name)
                    if (name.startswith("media_codecs_performance")
                            or not (name.startswith("media_codecs") and name.endswith("_vendor.xml"))
                            or os.path.realpath(path) in patched):
                        continue
                    m = patch_file(path, HW_LINE, HW_TARGET, 1,
                                   os.path.join(part, "etc", name))
                    patched.add(os.path.realpath(path))
                    if m:
                        print("hw-codec: %s: %d hardware decoder(s) ranked 1 (earlier search path)"
                              % (os.path.join(part, "etc", name), m))

    # 2. Patch variant vendor include XMLs and the generic fallback XML.
    for name in sorted(os.listdir(etc)):
        if name.startswith("media_codecs_performance"):
            continue
        path = os.path.join(etc, name)
        if not (name.startswith("media_codecs") and name.endswith("_vendor.xml")):
            continue
        if os.path.realpath(path) in patched:
            continue
        n = patch_file(path, HW_LINE, HW_TARGET, 1, name)
        patched.add(os.path.realpath(path))
        if n:
            print("hw-codec: %s: %d hardware decoder(s) ranked 1" % (name, n))

    generic_path = os.path.join(etc, "media_codecs.xml")
    if os.path.isfile(generic_path) and os.path.realpath(generic_path) not in patched:
        n = patch_file(generic_path, HW_LINE, HW_TARGET, 1, "media_codecs.xml")
        patched.add(os.path.realpath(generic_path))
        if n:
            print("hw-codec: media_codecs.xml: %d hardware decoder(s) ranked 1" % n)

    # 3. Performance XML: create the requested variant from the stock one.
    requested_perf = perf_name(eff_perf)
    target_perf = os.path.join(etc, requested_perf)
    perf_source_variant = None
    if not os.path.isfile(target_perf):
        perf_source_variant, perf_src = find_stock_perf(
            etc, bprops, stock_variant or "", eff_perf)
        if perf_src is None:
            print("hw-codec: no stock performance XML found, %s copy skipped" % requested_perf)
        else:
            perf_src_name = os.path.basename(perf_src)
            copy_file(perf_src, target_perf, requested_perf)
            created.append(("etc/" + requested_perf, "etc/" + perf_src_name))
            patterns.append(runtime_etc_pattern(requested_perf))
            perf_source_variant = perf_source_variant or ""
    else:
        suffix = requested_perf[len("media_codecs_performance"):-len(".xml")]
        perf_source_variant = suffix if suffix.startswith("_") else ""

    # 4. Software decoders last in the google c2 video XML.
    sw_name = "media_codecs_google_c2_video.xml"
    sw_path = os.path.join(etc, sw_name)
    if os.path.isfile(sw_path) and os.path.realpath(sw_path) not in patched:
        n = patch_file(sw_path, SW_LINE, SW_TARGET, 512, sw_name)
        patched.add(os.path.realpath(sw_path))
        if n:
            print("hw-codec: %s: %d software decoder(s) ranked 512" % (sw_name, n))

    if not os.path.isfile(target_main):
        print("hw-codec: %s was not created -> aborting" % requested_main, file=sys.stderr)
        return 1

    for dst_rel, src_rel in created:
        copy_config_entry(root, dst_rel, src_rel)
    add_runtime_contexts(root, patterns)

    print("hw-codec: variant %s -> %s ready (%d new file(s))"
          % (stock_variant or "", eff_codecs, len(created)))
    if perf_source_variant is not None:
        print("hw-codec: performance variant %s -> %s ready"
              % (perf_source_variant, eff_perf))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
