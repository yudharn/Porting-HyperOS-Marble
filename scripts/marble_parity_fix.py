#!/usr/bin/env python3
"""BaSO4X/marble_rom_build parity fixes for the ported marble ROM.

Applies three device-side changes from BaSO4X/marble_rom_build that the port
previously skipped:

  * keep MGLRU: remove the SmartCacheEnable write that disables
    /sys/kernel/mm/lru_gen/enabled in the ported system init.rc;
  * remove the duplicate swapon_all /vendor/etc/fstab.default from the
    per_boot_created block of system_ext/etc/init/perfservice.rc;
  * allow the platform/vendor app domains to read vendor_turbosched_prop in
    system_ext_sepolicy.cil.

The TurboSched rules are only appended for types actually declared in the
policy of this port (base vendor/odm plus port system/system_ext/product CIL).
An allow rule for an undeclared type makes secilc fail and bootloops the
phone, so unknown domains are omitted with a warning. When rules are added
the stale precompiled policies are removed so init compiles the updated CIL.

Finally system_ext_sepolicy_and_mapping.sha256 is refreshed from the current
system_ext_sepolicy.cil and the matching mapping CIL (BaSO4X hardcodes
mapping/202604.cil; this helper picks the mapping from plat_sepolicy_vers.txt
when present, then 202604.cil, then the only mapping file). Because the hash
must cover every earlier CIL patch (cust feature resolve, Vulkan property),
this helper runs after those steps.

Usage: marble_parity_fix.py <base_fs_root> <port_fs_root>
"""
import glob
import hashlib
import os
import re
import sys

TYPE_DECL_RE = re.compile(r"\(\s*(?:type|typealias|typeattribute)\s+([A-Za-z0-9_.]+)")
PRECOMPILED_GLOBS = (
    "vendor/etc/selinux/precompiled_sepolicy",
    "vendor/etc/selinux/precompiled_sepolicy.*",
    "odm/etc/selinux/precompiled_sepolicy",
    "odm/etc/selinux/precompiled_sepolicy.*",
    "system/etc/selinux/precompiled_sepolicy",
    "system/etc/selinux/precompiled_sepolicy.*",
    "system/system/etc/selinux/precompiled_sepolicy",
    "system/system/etc/selinux/precompiled_sepolicy.*",
    "system_ext/etc/selinux/precompiled_sepolicy",
    "system_ext/etc/selinux/precompiled_sepolicy.*",
)

TURBOSCHED_PROP = "vendor_turbosched_prop"
TURBOSCHED_DOMAINS = (
    "bluetooth",
    "mediaprovider",
    "mediaserver",
    "nfc",
    "platform_app",
    "platform_app_36",
    "priv_app",
    "priv_app_36",
    "radio",
    "system_app",
    "vendor_qcc_app",
)

MGLRU_RC = "system/system/etc/init/hw/init.rc"
PERF_RC = "system_ext/etc/init/perfservice.rc"

SMARTCACHE_START = re.compile(
    r"^on property:persist\.sys\.stability\.SmartCacheEnable=true\s*$")
MGLRU_WRITE = re.compile(
    r"^\s*write\s+/sys/kernel/mm/lru_gen/enabled\s+0\s*$")
PER_BOOT_START = re.compile(
    r"^on property:ro\.vendor\.qti\.per_boot_created=1\s*$")
SWAPON_ALL = re.compile(
    r"^\s*swapon_all\s+/vendor/etc/fstab\.default\s*$")
BLOCK_END = re.compile(r"^[^ \t#]")


def read_text(path):
    with open(path, encoding="utf-8", errors="replace", newline="") as f:
        return f.read()


def write_text(path, text):
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(text)


def split_lines(text):
    """Return (lines_without_newlines, had_trailing_newline)."""
    if text.endswith("\r\n"):
        return text[:-2].replace("\r\n", "\n").split("\n"), True
    if text.endswith("\n"):
        return text[:-1].split("\n"), True
    return text.split("\n") if text else [], False


def join_lines(lines, trailing):
    if not lines:
        return ""
    return "\n".join(lines) + ("\n" if trailing else "")


def remove_in_blocks(path, start_re, target_re, label, what):
    if not os.path.isfile(path):
        return ["%s missing, %s skipped" % (label, what)]
    text = read_text(path)
    lines, trailing = split_lines(text)
    out = []
    in_block = False
    removed = 0
    for line in lines:
        if start_re.match(line):
            in_block = True
            out.append(line)
            continue
        if in_block:
            if BLOCK_END.match(line):
                in_block = False
                out.append(line)
                continue
            if target_re.match(line):
                removed += 1
                continue
            out.append(line)
            continue
        out.append(line)
    if not removed:
        return ["%s: %s already absent" % (label, what)]
    write_text(path, join_lines(out, trailing))
    return ["%s: removed %d %s line(s)" % (label, removed, what)]


def cil_files(base_root, port_root):
    out = []
    for root, subdirs in (
        (base_root, ("vendor/etc/selinux", "odm/etc/selinux")),
        (port_root, (
            "system_ext/etc/selinux",
            "system/system/etc/selinux",
            "product/etc/selinux",
            "vendor/etc/selinux",
            "odm/etc/selinux",
        )),
    ):
        for sub in subdirs:
            out.extend(sorted(glob.glob(os.path.join(root, sub, "*.cil"))))
    return out


def declared_names(paths):
    names = set()
    for path in paths:
        for match in TYPE_DECL_RE.finditer(read_text(path)):
            names.add(match.group(1))
    return names


def rule_text(domain):
    return "(allow %s %s (file (getattr open read map)))" % (domain, TURBOSCHED_PROP)


def normalized_lines(text):
    return set(" ".join(line.split()) for line in text.splitlines()
               if line.strip() and not line.lstrip().startswith(";"))


def remove_precompiled(base_root, port_root):
    changed = []
    roots = [base_root] if base_root == port_root else [base_root, port_root]
    for root in roots:
        for pattern in PRECOMPILED_GLOBS:
            for path in sorted(glob.glob(os.path.join(root, pattern))):
                if os.path.isfile(path):
                    os.remove(path)
                    changed.append("removed " + os.path.relpath(path, root).replace(os.sep, "/"))
    return changed


def update_turbosched(base_root, port_root):
    path = os.path.join(port_root, "system_ext", "etc", "selinux",
                        "system_ext_sepolicy.cil")
    changed = []
    if not os.path.isfile(path):
        print("parity-fix: system_ext/etc/selinux/system_ext_sepolicy.cil missing, "
              "TurboSched rules skipped")
        return changed, path
    declared = declared_names(cil_files(base_root, port_root))
    if TURBOSCHED_PROP not in declared:
        print("parity-fix: warning: %s not declared in the policy, "
              "TurboSched rules not added" % TURBOSCHED_PROP)
        return changed, path
    text = read_text(path)
    existing = normalized_lines(text)
    missing = []
    omitted = []
    for domain in TURBOSCHED_DOMAINS:
        rule = rule_text(domain)
        if rule in existing:
            continue
        if domain not in declared:
            omitted.append(domain)
            continue
        missing.append(rule)
    if omitted:
        print("parity-fix: omitted %d TurboSched domain(s) not declared in the policy: %s"
              % (len(omitted), ", ".join(omitted)))
    if missing:
        if text and not text.endswith("\n"):
            text += "\n"
        text += "\n".join(missing) + "\n"
        write_text(path, text)
        changed.append("system_ext_sepolicy.cil += %d TurboSched rule(s)" % len(missing))
        changed += remove_precompiled(base_root, port_root)
    else:
        print("parity-fix: TurboSched rules already present")
    return changed, path


def find_mapping(base_root, port_root, se_dir):
    mapping_dir = os.path.join(se_dir, "mapping")
    candidates = sorted(glob.glob(os.path.join(mapping_dir, "*.cil")))
    if not candidates:
        return None
    for root in (base_root, port_root):
        vers_path = os.path.join(root, "vendor", "etc", "selinux",
                                 "plat_sepolicy_vers.txt")
        if not os.path.isfile(vers_path):
            continue
        vers = read_text(vers_path).strip()
        ver = vers.split()[0] if vers else ""
        if ver:
            target = os.path.join(mapping_dir, ver + ".cil")
            if os.path.isfile(target):
                return target
    target = os.path.join(mapping_dir, "202604.cil")
    if os.path.isfile(target):
        return target
    if len(candidates) == 1:
        return candidates[0]
    return None


def update_hash(base_root, port_root, cil_path):
    se_dir = os.path.join(port_root, "system_ext", "etc", "selinux")
    hash_path = os.path.join(se_dir, "system_ext_sepolicy_and_mapping.sha256")
    if not os.path.isfile(cil_path):
        return []
    mapping = find_mapping(base_root, port_root, se_dir)
    changed = []
    if mapping is None:
        if os.path.isfile(hash_path):
            os.remove(hash_path)
            changed.append("removed stale system_ext_sepolicy_and_mapping.sha256 "
                           "(no mapping file found)")
        print("parity-fix: warning: system_ext sepolicy mapping/*.cil not found, "
              "system_ext_sepolicy_and_mapping.sha256 not updated")
        return changed
    digest = hashlib.sha256()
    with open(cil_path, "rb") as f:
        digest.update(f.read())
    with open(mapping, "rb") as f:
        digest.update(f.read())
    value = digest.hexdigest() + "\n"
    rel = os.path.relpath(mapping, se_dir).replace(os.sep, "/")
    old = None
    if os.path.isfile(hash_path):
        old = read_text(hash_path)
    if old == value:
        print("parity-fix: system_ext_sepolicy_and_mapping.sha256 up to date (%s)" % rel)
        return changed
    write_text(hash_path, value)
    changed.append("system_ext_sepolicy_and_mapping.sha256 updated from "
                   "system_ext_sepolicy.cil + %s" % rel)
    return changed


def main(argv):
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    base_root, port_root = argv[1], argv[2]
    changed = []
    changed += remove_in_blocks(
        os.path.join(port_root, MGLRU_RC), SMARTCACHE_START, MGLRU_WRITE,
        MGLRU_RC, "lru_gen/enabled SmartCache write")
    changed += remove_in_blocks(
        os.path.join(port_root, PERF_RC), PER_BOOT_START, SWAPON_ALL,
        PERF_RC, "swapon_all")
    policy_changed, cil_path = update_turbosched(base_root, port_root)
    changed += policy_changed
    changed += update_hash(base_root, port_root, cil_path)
    for line in changed:
        print("parity-fix: " + line)
    if not changed:
        print("parity-fix: already prepared")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
