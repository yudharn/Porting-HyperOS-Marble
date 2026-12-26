#!/usr/bin/env python3
"""
installer_sanitize.py - make sure META-INF only FLASHES and clears the standard
app/dalvik cache directories: every other command that wipes/formats data or
internal storage or locks/unlocks the bootloader is neutralized.

  installer_sanitize.py <META-INF dir>

- updater-script (edify): format(), wipe_cache(), wipe_data(),
  wipe_block_device(), delete()/delete_recursive(), package_extract_file() and
  run_program() calls that touch data/internal storage/cache, plus bootloader
  lock/unlock commands -> replaced with a silent no-op ifelse(true, "", "")
  (valid inside ifelse / ||, prints nothing in recovery).
- shell scripts (text update-binary, *.sh): lines that wipe / format data or
  internal storage, clear cache, or lock/unlock the bootloader -> replaced with
  ':' (no-op, prints nothing and keeps the if/then syntax valid). The exact
  deliberate cleanup line `rm -rf /data/cache /data/dalvik-cache
  /data/system/package_cache` is kept intact; any other cache/data cleanup is
  still neutralized.
- update-binary ELF (edify interpreter) is not changed: it only runs updater-script.
The cache partition/filesystems are left intact; only the exact three cache
directories may be removed by the allowlisted shell line.
Output: one line per change + "RESULT <neutralized> <left>".
Exit 0; <left> > 0 means unsafe commands remain (the caller must fail).
"""
import os
import re
import sys

DATA_RE = re.compile(
    r'userdata|by-name/metadata|by-name/cache|"/data\b|/data/|"/metadata|"/cache\b'
    r'|/sdcard\b|/data/media\b|/storage/emulated|/mnt/media_rw|internal storage',
    re.I)
LOCK_RE = re.compile(
    r'\bfastboot\b[^;#\n]*\b(?:lock|unlock)(?:_critical)?\b', re.I)
SH_WIPE_RE = re.compile(
    r'\btwrp\s+(wipe|format)\b|\bmke2fs\b|\bmake_f2fs\b|\bmkfs\.|\bblkdiscard\b|\bsgdisk\b'
    r'|\brm\s+-[a-z]*r[a-z]*\s+[^;#]*(/data|/metadata|/cache|/sdcard|/storage/emulated|/mnt/media_rw)\b'
    r'|\bdd\b[^;#]*of=[^;#]*(userdata|metadata|cache|sdcard)'
    r'|\bfastboot\b[^;#]*\b(?:erase|format|wipe)\b[^;#]*(userdata|metadata|cache|sdcard|internal)'
    r'|--wipe[_-]data|\brecovery\b[^;#]*--wipe', re.I)
SAFE_CACHE_CMD = "rm -rf /data/cache /data/dalvik-cache /data/system/package_cache"
ALWAYS = ("format", "wipe_cache", "wipe_data")
IF_DATA = ("wipe_block_device", "delete", "delete_recursive", "run_program", "set_metadata_recursive",
           "package_extract_file", "mount", "unmount")
RISKY_CMD = re.compile(r'\b(rm|mke2fs|make_f2fs|mkfs|blkdiscard|dd|wipe|format|erase|twrp)\b', re.I)
MSG = 'ifelse(true, "", "")'  # silent no-op: nothing is printed in recovery


def string_spans(s):
    """(start, end) of every edify string literal; end is exclusive."""
    spans, i = [], 0
    while i < len(s):
        if s[i] != '"':
            i += 1
            continue
        start = i
        i += 1
        while i < len(s):
            if s[i] == "\\":
                i += 2
                continue
            if s[i] == '"':
                i += 1
                break
            i += 1
        spans.append((start, i))
    return spans


def in_spans(pos, spans):
    for a, b in spans:
        if pos < a:
            return False
        if pos < b:
            return True
    return False


def shell_code(line):
    """The part of a line the shell executes, without comments (# outside quotes)."""
    if line.lstrip().startswith("#!"):
        return ""
    q = None
    i = 0
    while i < len(line):
        c = line[i]
        if q:
            if c == "\\" and q == '"':
                i += 2
                continue
            if c == q:
                q = None
        elif c in ("'", '"'):
            q = c
        elif c == "#" and (i == 0 or line[i - 1] in " \t;|&()"):
            return line[:i]
        i += 1
    return line


def call_end(s, i):
    """i points at '(' -> index after the closing ')' (string aware)"""
    depth, q = 0, False
    while i < len(s):
        c = s[i]
        if q:
            if c == "\\":
                i += 1
            elif c == '"':
                q = False
        elif c == '"':
            q = True
        elif c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return -1


def dangerous_edify(name, text):
    if LOCK_RE.search(text):
        return True
    if name in ALWAYS:
        return True
    if name in ("mount", "unmount"):
        return False                      # mounting /data deletes nothing
    if name == "run_program":
        return bool(SH_WIPE_RE.search(text) or (DATA_RE.search(text) and RISKY_CMD.search(text)))
    return bool(DATA_RE.search(text))


def sanitize_edify(s):
    names = ALWAYS + IF_DATA
    pat = re.compile(r'\b(' + "|".join(names) + r')\s*\(')
    spans = string_spans(s)
    out, pos, done = [], 0, []
    for m in pat.finditer(s):
        if m.start() < pos or in_spans(m.start(), spans):
            continue                      # inside an already replaced call / inside a string
        end = call_end(s, m.end() - 1)
        if end < 0:
            continue
        text = s[m.start():end]
        if dangerous_edify(m.group(1), text):
            out.append(s[pos:m.start()])
            out.append(MSG)
            done.append(" ".join(text.split())[:160])
            pos = end
    out.append(s[pos:])
    return "".join(out), done


def remaining_edify(s):
    left = []
    spans = string_spans(s)
    for m in re.finditer(r'\b(' + "|".join(ALWAYS + IF_DATA) + r')\s*\(', s):
        if in_spans(m.start(), spans):
            continue                      # text inside a string, not a command
        end = call_end(s, m.end() - 1)
        if end > 0 and dangerous_edify(m.group(1), s[m.start():end]):
            left.append(" ".join(s[m.start():end].split())[:160])
    return left


def dangerous_shell(code):
    """True when a shell line must be neutralized; the exact cache cleanup stays."""
    if code.strip() == SAFE_CACHE_CMD:
        return False
    return bool(LOCK_RE.search(code) or SH_WIPE_RE.search(code))


def sanitize_shell(s):
    out, done = [], []
    for line in s.split("\n"):
        code = shell_code(line)
        if code.strip() and dangerous_shell(code):
            indent = line[:len(line) - len(line.lstrip())]
            out.append(indent + ":")
            done.append(line.strip()[:160])
        else:
            out.append(line)
    return "\n".join(out), done


def is_text(path):
    with open(path, "rb") as f:
        head = f.read(4096)
    return b"\0" not in head and not head.startswith(b"\x7fELF")


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    meta = sys.argv[1]
    fixed, left = 0, 0
    for root, _d, files in os.walk(meta):
        for fn in sorted(files):
            p = os.path.join(root, fn)
            rel = os.path.relpath(p, os.path.dirname(meta))
            if not is_text(p):
                if fn == "update-binary":
                    print("INFO  %s: binary (edify interpreter), only runs updater-script" % rel)
                continue
            with open(p, encoding="utf-8", errors="surrogateescape") as f:
                s = f.read()
            if fn == "updater-script":
                if s.startswith("#!"):
                    new, done = sanitize_shell(s)       # dummy / shell updater-script
                else:
                    new, done = sanitize_edify(s)
                    left_items = remaining_edify(new)
                    for t in left_items:
                        print("LEFT  %s: %s" % (rel, t))
                    left += len(left_items)
            elif fn == "update-binary" or fn.endswith(".sh"):
                new, done = sanitize_shell(s)
                for line in new.split("\n"):
                    code = shell_code(line)
                    if code.strip() and dangerous_shell(code):
                        print("LEFT  %s: %s" % (rel, line.strip()[:160]))
                        left += 1
            else:
                continue
            for t in done:
                print("FIX   %s: %s" % (rel, t))
            if done:
                with open(p, "w", encoding="utf-8", errors="surrogateescape") as f:
                    f.write(new)
                fixed += len(done)
    print("RESULT %d %d" % (fixed, left))
    return 0


if __name__ == "__main__":
    sys.exit(main())
