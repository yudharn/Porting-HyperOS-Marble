#!/usr/bin/env python3
"""Apply the HWCodecFix v1.7 codec XML fix to the port's base vendor tree.

The Android framework picks its media codec XML names from runtime
properties or from an enforced donor variant (for example HyperOS 4 / Android
17 logs `Using enforced media codec XML variant: _canoe_sku3` even when the
visible `ro.media.xml_variant.codecs` still says `_ukee`):

    media_codecs<variant>.xml
    media_codecs_performance<performance_variant>.xml

It searches for them in /product/etc, /odm/etc, /vendor/etc and
/system/etc. The donor ROM may use any variant suffix (stock marble vendor
ships `_ukee`, an Android 17 HyperOS donor may ask for `_canoe_sku3`,
`_anorak`, ...), and a cross-version port replaces the donor vendor with
marble's vendor. If the requested XMLs are missing the framework finds no
hardware codec entries and video playback falls back to software codecs.

This is the build-time equivalent of the HWCodecFix-v1.7.zip Magisk module:
it patches the stock vendor XMLs and creates the exact variant XMLs, so no
module/KernelSU is needed on the phone:

  * `c2.qti.{avc,hevc,vp9}.decoder*` gets `rank="1"` (highest priority)
  * `c2.android.*.decoder` video entries get `rank="512"` (software last)
  * `media_codecs<variant>.xml` and
    `media_codecs_performance<variant>.xml` are created from the stock
    variant XMLs (patched in place when the stock file already has that name)
  * new files get the fs_config owner/mode and SELinux label of the stock
    file they were copied from

Variant names are resolved from four sources:
  1. the effective runtime properties using Android init load order
     (system -> system_ext -> vendor -> odm -> product -> mi_ext),
     including `import` lines and the base vendor/odm + donor
     system/product/mi_ext split of the port;
  2. the donor's original vendor/odm XML filenames (and donor partition
     media_codecs*.xml names), because the donor framework may enforce the
     suffix its own vendor shipped; the vendor/odm images are read directly
     (EROFS/ext4) without unpacking the whole partition;
  3. the `ro.video.enforce.xml_variant` property, which Android 17 honors in
     preference to `ro.media.xml_variant.codecs`;
  4. a fallback scan of donor binaries for `_xxx_skuN` strings, for a
     framework that enforces a suffix not present in any property or XML
     filename.

Existing rank attributes on the patched lines are removed first, so running
the patch twice gives the same result. A malformed file (duplicate rank in
one tag, or a changed MediaCodec count) aborts the build instead of packing a
broken XML. On an Android 17+ donor (HyperOS 4), if no donor-specific or new
main variant XML is created at all (for example the donor only repeats the
base `_ukee` variant and supplies no other evidence), the build fails loudly
instead of silently packing a ROM that may fall back to software codecs;
older donors keep the stock variant and still build.

Usage: hw_codec_fix.py [--sku DEVICE] <base_fs_root> [port_fs_root]
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from prop_effective import load as load_prop_file

CODECS_PROP = "ro.media.xml_variant.codecs"
PERF_PROP = "ro.media.xml_variant.codecs_performance"
# Android 17 reads this property first ("Using enforced media codec XML
# variant: ...") and ignores ro.media.xml_variant.codecs when it is set, so its
# value must always get its own codec/performance XML.
ENFORCE_PROP = "ro.video.enforce.xml_variant"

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

# Donor binary string fallback: `_canoe_sku3` style suffixes embedded in
# framework/native binaries.
BIN_SKU_RE = re.compile(rb"_[A-Za-z0-9]+_sku[0-9]+")

# Candidate subdirectories inside a donor partition worth scanning for the
# enforced variant string. Apps/media/data are deliberately not walked.
BINARY_SUBDIRS = ("framework", "lib64", "lib", "bin", "apex")
# Subdirectories extracted from a donor vendor/odm image for the binary scan.
IMAGE_BINARY_SUBDIRS = ("framework", "bin")
SKIP_BINARY_EXT = {
    ".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp", ".ico", ".svg",
    ".ttf", ".otf", ".ttc", ".mp3", ".ogg", ".flac", ".wav", ".mp4",
    ".webm", ".zip", ".gz", ".xz", ".bz2", ".zst", ".lz4", ".br",
    ".prop", ".xml", ".json", ".txt", ".conf", ".rc", ".policy",
    ".cil", ".contexts", ".yml", ".yaml", ".md", ".html", ".css", ".js",
    # compiled app artifacts: not part of the media framework string table
    ".odex", ".vdex", ".art", ".oat", ".prof", ".profm", ".fsv_meta",
}
ZIP_EXT = {".jar", ".apk", ".apex"}
MAX_SCAN_FILE = 256 * 1024 * 1024
MAX_SCAN_TOTAL = 1536 * 1024 * 1024
SCAN_CHUNK = 4 * 1024 * 1024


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


def valid_suffix(suffix):
    return (bool(suffix) and suffix.startswith("_") and SAFE_VARIANT.fullmatch(suffix)
            and ".." not in suffix and not suffix.endswith("_vendor")
            and not suffix.endswith("_audio")
            and not suffix.startswith(("_performance", "_shaping", "_google", "_c2")))


def main_name(variant):
    return "media_codecs%s.xml" % variant


def perf_name(variant):
    return "media_codecs_performance%s.xml" % variant


def ordered_unique(items):
    out = []
    for item in items:
        if item not in out:
            out.append(item)
    return out


# ------------------------------------------------------------------ donor access
class DonorPartition:
    """List/read directory names inside a donor partition image or directory.

    Supports a plain directory (used by tests and already-extracted trees),
    ext4 via debugfs/imgextractor, and EROFS via dump.erofs (or a targeted
    extract.erofs fallback).
    """

    def __init__(self, path, dump_erofs="", extract_erofs="", imgextractor="", workdir=""):
        self.path = path
        self.dump_erofs = dump_erofs
        self.extract_erofs = extract_erofs
        self.imgextractor = imgextractor
        self.workdir = workdir
        self.kind = "missing"
        self._temp_roots = {}
        if not path:
            return
        if os.path.isdir(path):
            self.kind = "dir"
            return
        if not os.path.isfile(path):
            return
        try:
            with open(path, "rb") as f:
                f.seek(1024)
                if f.read(4) == b"\xe2\xe1\xf5\xe0":
                    self.kind = "erofs"
                    return
                f.seek(1080)
                if f.read(2) == b"\x53\xef":
                    self.kind = "ext4"
                    return
        except OSError:
            return
        self.kind = "unknown"

    def _resolve_dump_erofs(self):
        if self.dump_erofs and os.path.exists(self.dump_erofs):
            return self.dump_erofs
        if self.extract_erofs:
            cand = os.path.join(os.path.dirname(self.extract_erofs), "dump.erofs")
            if os.path.exists(cand):
                return cand
        for cand in (shutil.which("dump.erofs"), "/usr/bin/dump.erofs"):
            if cand and os.path.exists(cand):
                return cand
        return ""

    def _make_temp_root(self, prefix):
        if self.workdir and os.path.isdir(self.workdir):
            return tempfile.mkdtemp(prefix=prefix, dir=self.workdir)
        return tempfile.mkdtemp(prefix=prefix)

    def _extract_ext4_root(self):
        if "" in self._temp_roots:
            return self._temp_roots[""]
        if not self.imgextractor or not os.path.isfile(self.imgextractor):
            return None
        root = self._make_temp_root("donor_ext4_")
        r = subprocess.run(["python3", self.imgextractor, self.path, root],
                           capture_output=True, text=True)
        if r.returncode != 0:
            shutil.rmtree(root, ignore_errors=True)
            return None
        self._temp_roots[""] = root
        return root

    def _extract_erofs_root(self, rel):
        if rel in self._temp_roots:
            return self._temp_roots[rel]
        if not self.extract_erofs or not os.path.isfile(self.extract_erofs):
            return None
        root = self._make_temp_root("donor_erofs_")
        ok = False
        for target in (rel, "/" + rel):
            for extra in ([], ["-r"]):
                r = subprocess.run([self.extract_erofs, "-i", self.path, "-X", target]
                                   + extra + ["-o", root],
                                   capture_output=True)
                if r.returncode != 0:
                    continue
                with os.scandir(root) as entries:
                    found = any(entries)
                if found:
                    ok = True
                    break
            if ok:
                break
        if not ok:
            shutil.rmtree(root, ignore_errors=True)
            return None
        self._temp_roots[rel] = root
        return root

    @staticmethod
    def _parse_debugfs_ls(output):
        names = []
        for line in output.splitlines():
            s = line.strip()
            if not s.startswith("/"):
                continue
            # debugfs `ls -p`: /<inode>/<mode>/<uid>/<gid>/<name>/<size>/
            parts = s.split("/")
            if len(parts) >= 7:
                name = parts[5]
                if name and name not in (".", ".."):
                    names.append(name)
        return names

    def _find_extracted_dir(self, root, rel):
        rel = rel.strip("/")
        bases = [root, os.path.join(root, os.path.basename(rel))]
        for base in list(bases):
            try:
                bases.extend(os.path.join(base, d) for d in os.listdir(base)
                             if os.path.isdir(os.path.join(base, d)))
            except OSError:
                pass
        for base in bases:
            p = os.path.join(base, rel)
            if os.path.isdir(p):
                return p
        for cur, dirs, _files in os.walk(root):
            if os.path.basename(cur) == os.path.basename(rel):
                return cur
        return None

    def list_dir(self, rel):
        rel = rel.strip("/")
        if self.kind == "dir":
            p = os.path.join(self.path, rel) if rel else self.path
            try:
                return sorted(os.listdir(p)) if os.path.isdir(p) else []
            except OSError:
                return []
        if self.kind == "erofs":
            tool = self._resolve_dump_erofs()
            if tool:
                for args in ([tool, "--ls", "--path=/" + rel, self.path],
                             [tool, "--path=/" + rel, "--ls", self.path]):
                    r = subprocess.run(args, capture_output=True)
                    if r.returncode != 0:
                        continue
                    out = r.stdout.decode("utf-8", "replace")
                    names = []
                    for line in out.splitlines():
                        s = line.strip()
                        if not s or s.startswith("#"):
                            continue
                        parts = s.split(None, 2)
                        if len(parts) < 3 or parts[0].upper() == "NID":
                            continue
                        name = parts[2].strip()
                        if name and name not in (".", ".."):
                            names.append(name)
                    return sorted(set(names))
            root = self._extract_erofs_root(rel)
            if root:
                d = self._find_extracted_dir(root, rel)
                if d:
                    try:
                        return sorted(os.listdir(d))
                    except OSError:
                        pass
            return []
        if self.kind == "ext4":
            debugfs = shutil.which("debugfs")
            if debugfs:
                r = subprocess.run([debugfs, "-R", "ls -p /" + rel, self.path],
                                   capture_output=True, text=True)
                if r.returncode == 0:
                    return sorted(set(self._parse_debugfs_ls(r.stdout)))
            root = self._extract_ext4_root()
            if root:
                d = self._find_extracted_dir(root, rel)
                if d:
                    try:
                        return sorted(os.listdir(d))
                    except OSError:
                        pass
            return []
        return []

    def materialize(self, rel):
        """Return a local directory holding the contents of rel, or None.

        Used to inspect donor binaries inside an image without unpacking the
        whole partition: only the requested subdirectory is extracted.
        """
        rel = rel.strip("/")
        if self.kind == "dir":
            p = os.path.join(self.path, rel) if rel else self.path
            return p if os.path.isdir(p) else None
        if self.kind == "erofs":
            root = self._extract_erofs_root(rel)
            return self._find_extracted_dir(root, rel) if root else None
        if self.kind == "ext4":
            if rel in self._temp_roots:
                return self._find_extracted_dir(self._temp_roots[rel], rel)
            debugfs = shutil.which("debugfs")
            if debugfs:
                tmp = self._make_temp_root("donor_ext4_dir_")
                r = subprocess.run([debugfs, "-R", "rdump /%s %s" % (rel, tmp), self.path],
                                   capture_output=True, text=True)
                d = self._find_extracted_dir(tmp, rel) if r.returncode == 0 else None
                if d:
                    self._temp_roots[rel] = tmp
                    return d
                shutil.rmtree(tmp, ignore_errors=True)
            root = self._extract_ext4_root()
            return self._find_extracted_dir(root, rel) if root else None
        return None

    def cleanup(self):
        for root in list(self._temp_roots.values()):
            if root and os.path.isdir(root):
                shutil.rmtree(root, ignore_errors=True)
        self._temp_roots = {}


def variant_from_main_filename(name):
    if not (name.startswith("media_codecs") and name.endswith(".xml")):
        return None
    if name == "media_codecs.xml":
        return None
    suffix = name[len("media_codecs"):-len(".xml")]
    if not suffix.startswith("_") or suffix.endswith(("_vendor", "_audio")):
        return None
    if suffix.startswith(("_performance", "_shaping", "_google", "_c2")):
        return None
    if not valid_suffix(suffix):
        return None
    return suffix


def variant_from_perf_filename(name):
    m = re.fullmatch(r"media_codecs_performance(_[A-Za-z0-9_.-]+)\.xml", name)
    if not m:
        return None
    suffix = m.group(1)
    if not valid_suffix(suffix):
        return None
    return suffix


def scan_xml_names(names):
    main, perf = set(), set()
    for name in names:
        v = variant_from_main_filename(name)
        if v:
            main.add(v)
        p = variant_from_perf_filename(name)
        if p:
            perf.add(p)
    return main, perf


def scan_main_variants(etc, exclude=()):
    """Suffixed main media_codecs XML variants in vendor/etc (no includes/helpers)."""
    out = []
    for name in sorted(os.listdir(etc)):
        if name in exclude:
            continue
        suffix = variant_from_main_filename(name)
        if suffix is None:
            continue
        out.append((suffix, os.path.join(etc, name)))
    return out


def scan_perf_variants(etc, exclude=()):
    out = []
    for name in sorted(os.listdir(etc)):
        if name in exclude:
            continue
        suffix = variant_from_perf_filename(name)
        if suffix is None:
            continue
        out.append((suffix, os.path.join(etc, name)))
    return out


def variants_from_blob(blob, found):
    for m in BIN_SKU_RE.finditer(blob):
        suffix = m.group(0).decode("ascii", "ignore")
        if valid_suffix(suffix):
            found.add(suffix)


def scan_binary_file(path, scanner_state):
    """Scan one donor binary for variant strings; returns set of suffixes."""
    found = set()
    try:
        st = os.stat(path)
    except OSError:
        return found
    if not os.path.isfile(path) or st.st_size == 0 or st.st_size > MAX_SCAN_FILE:
        return found
    ext = os.path.splitext(path)[1].lower()
    if ext in SKIP_BINARY_EXT:
        return found
    if scanner_state["left"] <= 0:
        return found

    def scan_stream(fobj, limit):
        prev = b""
        while scanner_state["left"] > 0:
            want = min(SCAN_CHUNK, scanner_state["left"], limit)
            if want <= 0:
                break
            chunk = fobj.read(want)
            if not chunk:
                break
            limit -= len(chunk)
            scanner_state["left"] -= len(chunk)
            data = prev + chunk
            variants_from_blob(data, found)
            prev = data[-128:]

    try:
        if ext in ZIP_EXT:
            # A zip container: scan the members, the raw bytes are compressed.
            with zipfile.ZipFile(path) as zf:
                for info in zf.infolist():
                    if info.is_dir() or scanner_state["left"] <= 0:
                        continue
                    if info.file_size <= 0 or info.file_size > MAX_SCAN_FILE:
                        continue
                    try:
                        with zf.open(info) as member:
                            scan_stream(member, min(info.file_size, 64 * 1024 * 1024))
                    except (OSError, RuntimeError, zipfile.BadZipFile):
                        continue
        else:
            with open(path, "rb") as f:
                scan_stream(f, st.st_size)
    except (OSError, RuntimeError, zipfile.BadZipFile):
        return found
    return found


def scan_binary_roots(roots, label, scanner_state=None):
    if scanner_state is None:
        scanner_state = {"left": MAX_SCAN_TOTAL}
    found = set()
    for root in roots:
        if os.path.isfile(root):
            if not root.endswith(".xml") and not root.endswith(".prop"):
                found |= scan_binary_file(root, scanner_state)
            continue
        if not os.path.isdir(root):
            continue
        for cur, dirs, files in os.walk(root):
            dirs[:] = sorted(d for d in dirs if not os.path.islink(os.path.join(cur, d)))
            for name in sorted(files):
                path = os.path.join(cur, name)
                if os.path.islink(path):
                    continue
                found |= scan_binary_file(path, scanner_state)
                if scanner_state["left"] <= 0:
                    break
            if scanner_state["left"] <= 0:
                break
    if found:
        print("hw-codec: %s binaries mention codec variant(s): %s"
              % (label, ", ".join(sorted(found))))
    return found


def donor_tree_roots(base_root, port_root):
    """Content roots of the donor partitions present in the port tree."""
    scan_root = port_root if port_root else base_root
    parts = ["system", "system_ext", "product", "mi_ext"]
    if port_root:
        parts += ["vendor", "odm"]
    out = []
    for part in parts:
        if not os.path.isdir(os.path.join(scan_root, part)):
            continue
        out.append((part, content_dir(scan_root, part)))
    return out


def scan_donor_tree_variants(base_root, port_root):
    main, perf = set(), set()
    for part, content in donor_tree_roots(base_root, port_root):
        etc = os.path.join(content, "etc")
        if not os.path.isdir(etc):
            continue
        m, p = scan_xml_names(os.listdir(etc))
        if m or p:
            print("hw-codec: donor %s XML variants: %s"
                  % (part, ", ".join(sorted(m | p))))
        main |= m
        perf |= p
    return main, perf


def donor_binary_roots(base_root, port_root, donor_dir_parts=()):
    scan_root = port_root if port_root else base_root
    roots = []
    for _part, content in donor_tree_roots(base_root, port_root):
        for sub in BINARY_SUBDIRS:
            d = os.path.join(content, sub)
            if os.path.isdir(d):
                roots.append(d)
    for dp in donor_dir_parts:
        for sub in BINARY_SUBDIRS:
            d = os.path.join(dp, sub)
            if os.path.isdir(d):
                roots.append(d)
    # Also accept binaries in a combined root's top-level content dirs.
    if os.path.isdir(scan_root):
        for sub in BINARY_SUBDIRS:
            d = os.path.join(scan_root, sub)
            if os.path.isdir(d) and d not in roots:
                roots.append(d)
    return ordered_unique(roots)


def scan_donor_sources(args, base_root, port_root):
    """Return (main_suffixes, perf_suffixes) from donor XMLs and binaries."""
    main, perf = set(), set()
    donor_dir_parts = []
    scanner_state = {"left": MAX_SCAN_TOTAL}
    for label, path in (("vendor", args.donor_vendor), ("odm", args.donor_odm)):
        if not path:
            continue
        if not os.path.exists(path):
            print("hw-codec: warning: donor %s image %s not found, skipped"
                  % (label, path))
            continue
        part = DonorPartition(path, args.dump_erofs, args.extract_erofs,
                              args.imgextractor, args.workdir)
        try:
            if part.kind not in ("dir", "erofs", "ext4"):
                if os.path.exists(path):
                    print("hw-codec: warning: donor %s image %s is not a readable "
                          "directory/EROFS/ext4 image, skipped" % (label, path))
                continue
            if part.kind == "dir":
                donor_dir_parts.append(path)
            names = part.list_dir("etc")
            m, p = scan_xml_names(names)
            if m or p:
                print("hw-codec: donor original %s XML variants: %s"
                      % (label, ", ".join(sorted(m | p))))
            main |= m
            perf |= p
            # Search the donor framework/binaries inside the image for the
            # enforced variant string, without unpacking the whole partition.
            if part.kind != "dir":
                bin_roots = []
                for sub in IMAGE_BINARY_SUBDIRS:
                    d = part.materialize(sub)
                    if d:
                        bin_roots.append(d)
                if bin_roots:
                    bs = scan_binary_roots(bin_roots, "donor %s image" % label,
                                           scanner_state)
                    main |= bs
                    perf |= bs
        finally:
            part.cleanup()

    tm, tp = scan_donor_tree_variants(base_root, port_root)
    main |= tm
    perf |= tp
    binary_suffixes = scan_binary_roots(
        donor_binary_roots(base_root, port_root, donor_dir_parts),
        "donor partition", scanner_state)
    main |= binary_suffixes
    perf |= binary_suffixes | tm
    return main, perf


# ------------------------------------------------------------------ properties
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


# ------------------------------------------------------------------ XML patch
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


def included_main_variants(etc):
    """Variant names included by media_codecs.xml, in include order."""
    path = os.path.join(etc, "media_codecs.xml")
    if not os.path.isfile(path):
        return []
    out = []
    for m in re.finditer(r'<Include[^>]*\bhref="([^"]+)"', read_text(path)):
        variant = variant_from_main_filename(os.path.basename(m.group(1)))
        if variant:
            out.append(variant)
    return out


def find_stock_main(etc, bprops, requested_variant, preferred=""):
    if preferred:
        validate_variant(preferred, "--stock-variant")
        p = os.path.join(etc, main_name(preferred))
        if os.path.isfile(p):
            print("hw-codec: using the requested stock variant %s" % preferred)
            return preferred, p
        print("hw-codec: warning: requested stock variant %s has no %s, auto-detecting"
              % (preferred, main_name(preferred)), file=sys.stderr)
    if CODECS_PROP in bprops:
        v = bprops[CODECS_PROP]
        validate_variant(v, CODECS_PROP)
        p = os.path.join(etc, main_name(v))
        if os.path.isfile(p):
            return v, p
    target_name = main_name(requested_variant)
    cands = scan_main_variants(etc, exclude={target_name})
    generic = os.path.join(etc, "media_codecs.xml")
    if os.path.isfile(generic):
        cands.append(("", generic))
    # Only XMLs with real hardware decoder entries can be the source: the
    # stock vendor ships many platform/audio variants and some are includes.
    usable = []
    for suffix, path in cands:
        try:
            hw = len(HW_LINE.findall(read_text(path)))
        except OSError:
            continue
        if hw:
            usable.append((suffix, path, hw))
    if not usable:
        raise SystemExit("hw-codec: no hardware decoder entries found in any stock vendor "
                         "codec XML (candidates: %s; set %s or check the base ROM vendor files)"
                         % (", ".join(s or "(generic)" for s, _ in cands) or "-", CODECS_PROP))
    includes = included_main_variants(etc)
    platform = bprops.get("ro.board.platform", "")

    def score(item):
        suffix, _path, hw = item
        return (
            1 if suffix in includes else 0,
            1 if platform and suffix == "_" + platform else 0,
            1 if "dolby" not in suffix and "audio" not in suffix else 0,
            hw,
            suffix,
        )

    best = max(usable, key=score)
    if len(usable) > 1:
        print("hw-codec: multiple stock vendor codec XML variants with hardware decoders "
              "(%s), using %s" % (", ".join(s or "(generic)" for s, _, _ in usable),
                                  best[0] or "(generic)"))
    else:
        print("hw-codec: %s missing or unset, using the stock variant %s"
              % (target_name, best[0] or "(generic)"))
    return best[0], best[1]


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
        platform = bprops.get("ro.board.platform", "")
        pref = [c for c in cands if c[0] == "_" + platform] or cands
        print("hw-codec: multiple stock performance XML variants (%s), using %s"
              % (", ".join(v for v, _ in cands), pref[0][0]))
        return pref[0]
    return None, None


def main(argv):
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument("--sku", default="", help="device codename for ${ro.boot.product.hardware.sku} imports")
    ap.add_argument("--donor-vendor", default="", help="donor vendor image (EROFS/ext4) or directory")
    ap.add_argument("--donor-odm", default="", help="donor odm image (EROFS/ext4) or directory")
    ap.add_argument("--dump-erofs", default="", help="dump.erofs binary for EROFS images")
    ap.add_argument("--extract-erofs", default="", help="extract.erofs binary fallback")
    ap.add_argument("--imgextractor", default="", help="imgextractor.py fallback for ext4")
    ap.add_argument("--stock-variant", default="",
                    help="stock vendor codec XML suffix to copy new variants from "
                         "(the device's real runtime variant, e.g. _ukee for marble)")
    ap.add_argument("--workdir", default="", help="work dir for temporary donor image extraction")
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

    donor_main, donor_perf = scan_donor_sources(args, root, port_root)

    enforced = props.get(ENFORCE_PROP, "")
    if enforced:
        validate_variant(enforced, ENFORCE_PROP)
        if valid_suffix(enforced):
            print("hw-codec: %s=%s -> codec XML variant required" % (ENFORCE_PROP, enforced))
            donor_main.add(enforced)
            donor_perf.add(enforced)
        else:
            print("hw-codec: warning: ignoring unusable %s=%r" % (ENFORCE_PROP, enforced),
                  file=sys.stderr)

    # Resolve the stock source before creating any new variant files (the
    # directory contents change while targets are copied).
    stock_variant, stock_main = find_stock_main(etc, bprops, eff_codecs, args.stock_variant)
    stock_perf_variant, perf_src = find_stock_perf(
        etc, bprops, stock_variant or "", eff_perf)

    main_targets = ordered_unique([eff_codecs] + sorted(donor_main))
    perf_targets = ordered_unique(
        [eff_perf] + sorted(donor_perf | donor_main))
    # Variant XMLs the base vendor already ships: a target among these is not
    # donor evidence (the fail-loud check below must not count it).
    base_variant_names = {v for v, _ in scan_main_variants(etc)} | {""}

    created = []   # (dst rel, src rel)
    created_main = []
    patterns = []
    patched = set()

    def patch_once(path, line_re, target_re, rank, label, fail_zero=True):
        real = os.path.realpath(path)
        if real in patched:
            return None
        n = patch_file(path, line_re, target_re, rank, label)
        patched.add(real)
        if n == 0:
            if fail_zero:
                print("hw-codec: %s has no hardware decoder entries to rank" % label,
                      file=sys.stderr)
                raise SystemExit(1)
            return 0
        return n

    # 1. Patch the stock variant XML first, then guarantee every target
    #    variant XML exists (requested + donor original/binary suffixes).
    stock_name = main_name(stock_variant)
    n = patch_once(stock_main, HW_LINE, HW_TARGET, 1, stock_name)
    if n:
        print("hw-codec: %s: %d hardware decoder(s) ranked 1" % (stock_name, n))

    for variant in main_targets:
        name = main_name(variant)
        target = os.path.join(etc, name)
        if os.path.isfile(target):
            requested = variant == eff_codecs
            try:
                text = read_text(target)
            except OSError:
                text = ""
            has_include = "<Include" in text
            n = patch_once(target, HW_LINE, HW_TARGET, 1, name,
                           fail_zero=requested and not has_include)
            if n:
                print("hw-codec: %s: %d hardware decoder(s) ranked 1" % (name, n))
            elif has_include:
                print("hw-codec: %s is an include file; its included XMLs are ranked separately"
                      % name)
        else:
            copy_file(stock_main, target, name)
            created.append(("etc/" + name, "etc/" + os.path.basename(stock_main)))
            created_main.append(name)
            patterns.append(runtime_etc_pattern(name))
            patched.add(os.path.realpath(target))

    # 1b. If an earlier search path (product/odm) ships one of the target
    #     XMLs it shadows /vendor/etc; rank it too.
    roots = layout_roots(root, port_root)
    for part in ("product", "odm"):
        earlier_etc = os.path.join(roots[part], "etc")
        if not os.path.isdir(earlier_etc):
            continue
        for variant in main_targets:
            name = main_name(variant)
            earlier = os.path.join(earlier_etc, name)
            if not os.path.isfile(earlier):
                continue
            label = os.path.join(part, "etc", name)
            if os.path.realpath(earlier) in patched:
                continue
            n = patch_once(earlier, HW_LINE, HW_TARGET, 1, label, fail_zero=False)
            if n:
                print("hw-codec: %s: %d hardware decoder(s) ranked 1 (earlier search path)"
                      % (label, n))
            else:
                print("hw-codec: warning: %s shadows /vendor/etc/%s but has no c2.qti "
                      "hardware decoder entries" % (label, name), file=sys.stderr)
        for name in sorted(os.listdir(earlier_etc)):
            if not (name.startswith("media_codecs") and name.endswith("_vendor.xml")):
                continue
            path = os.path.join(earlier_etc, name)
            if os.path.realpath(path) in patched:
                continue
            label = os.path.join(part, "etc", name)
            n = patch_once(path, HW_LINE, HW_TARGET, 1, label, fail_zero=False)
            if n:
                print("hw-codec: %s: %d hardware decoder(s) ranked 1 (earlier search path)"
                      % (label, n))

    # 2. Patch every main codec XML (platform variants, vendor includes, ...)
    #    so whichever one the stock framework picks is ranked too.
    for name in sorted(os.listdir(etc)):
        if name.startswith("media_codecs_performance"):
            continue
        is_vendor_helper = name.startswith("media_codecs") and name.endswith("_vendor.xml")
        if variant_from_main_filename(name) is None and not is_vendor_helper:
            continue
        path = os.path.join(etc, name)
        if os.path.realpath(path) in patched:
            continue
        try:
            if not HW_LINE.search(read_text(path)):
                continue
        except OSError:
            continue
        n = patch_once(path, HW_LINE, HW_TARGET, 1, name, fail_zero=False)
        if n:
            print("hw-codec: %s: %d hardware decoder(s) ranked 1" % (name, n))

    generic_path = os.path.join(etc, "media_codecs.xml")
    if os.path.isfile(generic_path) and os.path.realpath(generic_path) not in patched:
        n = patch_once(generic_path, HW_LINE, HW_TARGET, 1, "media_codecs.xml", fail_zero=False)
        if n:
            print("hw-codec: media_codecs.xml: %d hardware decoder(s) ranked 1" % n)

    # 3. Performance XMLs: create every target variant from the stock one.
    if perf_src is not None:
        perf_src_name = os.path.basename(perf_src)
        for variant in perf_targets:
            name = perf_name(variant)
            target = os.path.join(etc, name)
            if os.path.isfile(target):
                continue
            copy_file(perf_src, target, name)
            created.append(("etc/" + name, "etc/" + perf_src_name))
            patterns.append(runtime_etc_pattern(name))
    elif perf_targets:
        print("hw-codec: no stock performance XML found, %s copy skipped"
              % ", ".join(perf_name(v) for v in perf_targets))

    # 4. Software decoders last in the google c2 video XML.
    sw_name = "media_codecs_google_c2_video.xml"
    sw_path = os.path.join(etc, sw_name)
    if os.path.isfile(sw_path) and os.path.realpath(sw_path) not in patched:
        n = patch_once(sw_path, SW_LINE, SW_TARGET, 512, sw_name, fail_zero=False)
        if n:
            print("hw-codec: %s: %d software decoder(s) ranked 512" % (sw_name, n))

    missing = [main_name(v) for v in main_targets
               if not os.path.isfile(os.path.join(etc, main_name(v)))]
    if missing:
        print("hw-codec: %s was not created -> aborting" % ", ".join(missing), file=sys.stderr)
        return 1

    # Fail loudly on an Android 17+ donor when neither a new main codec XML nor
    # any non-stock main variant was ensured: repeating the stock _ukee prop
    # alone does not prove the donor framework's enforced variant is covered.
    # Older donors keep working with the stock variant (the enforced donor
    # variants are an Android 17 / HyperOS 4 behavior).
    sdk = props.get("ro.build.version.sdk", "")
    try:
        a17 = int(sdk) >= 37
    except ValueError:
        a17 = False
    stock_variants = {stock_variant or "", ""}
    main_donor_specific = set(main_targets) - base_variant_names
    if a17 and not created_main and not main_donor_specific:
        print("hw-codec: no donor-specific or new codec XML variant was created "
              "(only stock variant(s): %s) -> refusing to pack an Android 17 build "
              "that may fall back to software codecs"
              % ", ".join(sorted(v or "(generic)" for v in stock_variants)),
              file=sys.stderr)
        return 1

    for dst_rel, src_rel in created:
        copy_config_entry(root, dst_rel, src_rel)
    add_runtime_contexts(root, patterns)

    for variant in main_targets:
        if variant != eff_codecs:
            print("hw-codec: donor codec variant %s ready" % main_name(variant))
    print("hw-codec: variant %s -> %s ready (%d new file(s))"
          % (stock_variant or "", eff_codecs, len(created)))
    if stock_perf_variant is not None:
        print("hw-codec: performance variant %s -> %s ready"
              % (stock_perf_variant, eff_perf))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
