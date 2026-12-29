#!/usr/bin/env python3
"""Label the marble runtime tweak files and add the SELinux domain they need.

devices/marble/vendor/etc holds three files copied into the base vendor tree by
apply_device_files():

  * marble-tweaks.sh     writes the thermal sconfig and the block I/O scheduler;
  * marble-tweaks-pm.sh  disables the telemetry packages with pm;
  * init/marble-tweaks.rc starts both once sys.boot_completed=1.

The repacker labels unknown files as vendor_file, so this helper adds the
fs_config/file_contexts entries and the runtime vendor_file_contexts patterns.
marble-tweaks.sh runs in a new vendor domain, marble_tweaks, because a
coredomain (shell) may not write sysfs. The helper declares the domain and its
exec type (vendor_file_type, so init can exec a script outside /system), the
init transition and the narrow sysfs/toolbox rules in vendor_sepolicy.cil, then
drops the stale precompiled policy so init compiles the updated CIL.

marble-tweaks-pm.sh runs in the shell domain (seclabel): the package manager is
reachable from an appdomain, while the shell may not write sysfs.

The thermal node (/sys/class/thermal/thermal_message/sconfig) may be labeled
sysfs_thermal. Rules for that type are added only when a policy CIL declares it,
so an unknown type can never break the policy compile.

Usage: marble_tweaks_fix.py <base_fs_root> [port_fs_root]
"""
import glob
import os
import re
import sys

ESCAPE = re.compile(r"([^-_/a-zA-Z0-9])")

RC = "etc/init/marble-tweaks.rc"
SCRIPT = "etc/marble-tweaks.sh"
PM_SCRIPT = "etc/marble-tweaks-pm.sh"

# (path relative to the vendor partition, fs_config value, file_contexts label)
LABEL_ENTRIES = [
    (RC, "0 0 0644", "u:object_r:vendor_configs_file:s0"),
    (SCRIPT, "0 0 0755", "u:object_r:marble_tweaks_exec:s0"),
    (PM_SCRIPT, "0 0 0644", "u:object_r:vendor_configs_file:s0"),
]

RUNTIME_FC = [
    ("/(vendor|system/vendor)/etc/init/marble-tweaks\\.rc",
     "u:object_r:vendor_configs_file:s0"),
    ("/(vendor|system/vendor)/etc/marble-tweaks\\.sh",
     "u:object_r:marble_tweaks_exec:s0"),
    ("/(vendor|system/vendor)/etc/marble-tweaks-pm\\.sh",
     "u:object_r:vendor_configs_file:s0"),
]

SYSFS_TYPES = ["sysfs", "sysfs_devices_block", "sysfs_dm", "sysfs_loop", "sysfs_zram"]

CIL_BLOCK = [
    # the domain and its exec type
    "(type marble_tweaks)",
    "(roletype object_r marble_tweaks)",
    "(typeattributeset domain (marble_tweaks))",
    "(type marble_tweaks_exec)",
    "(roletype object_r marble_tweaks_exec)",
    "(typeattributeset file_type (marble_tweaks_exec))",
    "(typeattributeset exec_type (marble_tweaks_exec))",
    "(typeattributeset vendor_file_type (marble_tweaks_exec))",
    # init starts the service with seclabel u:r:marble_tweaks:s0
    "(allow init marble_tweaks_exec (file (read open getattr map execute)))",
    "(allow init marble_tweaks (process (transition)))",
    "(allow init marble_tweaks (process (siginh rlimitinh)))",
    "(dontaudit init marble_tweaks (process (noatsecure)))",
    "(allow marble_tweaks marble_tweaks_exec (file (entrypoint read open getattr map execute)))",
    # the script is a #!/system/bin/sh script and calls chmod (toybox)
    "(allow marble_tweaks shell_exec (file (read open getattr map execute execute_no_trans)))",
    "(allow marble_tweaks toolbox_exec (file (read open getattr map execute execute_no_trans)))",
]

for _t in SYSFS_TYPES:
    CIL_BLOCK.append("(allow marble_tweaks %s (file (open read getattr setattr write)))" % _t)
    CIL_BLOCK.append("(allow marble_tweaks %s (dir (search open read getattr)))" % _t)


THERMAL_BLOCK = [
    "(allow marble_tweaks sysfs_thermal (file (open read getattr setattr write)))",
    "(allow marble_tweaks sysfs_thermal (dir (search open read getattr)))",
    "(allow marble_tweaks sysfs_thermal (lnk_file (read getattr open)))",
]
THERMAL_DECL = re.compile(r"^\(type\s+sysfs_thermal\s*\)", re.MULTILINE)


def thermal_declared(roots):
    for root in roots:
        for sub in ("system/system/etc/selinux", "system_ext/etc/selinux",
                    "vendor/etc/selinux"):
            for path in glob.glob(os.path.join(root, sub, "*.cil")):
                if THERMAL_DECL.search(read_text(path)):
                    return True
    return False


def escape(key):
    return ESCAPE.sub(r"\\\1", key)


def read_text(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def write_text(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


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


def update_fs_config(root):
    path = os.path.join(root, "config", "vendor_fs_config")
    lines = read_text(path).splitlines()
    changed = []
    for rel, value, _ in LABEL_ENTRIES:
        key = "vendor/" + rel
        idx, _ = find_entry(lines, key)
        if idx is None:
            idx, _ = find_entry(lines, "/" + key)
        if idx is None:
            lines.append(key + " " + value)
            changed.append("fs_config " + key + " = " + value)
    if changed:
        write_text(path, "\n".join(lines) + "\n")
    return changed


def update_file_contexts(root):
    path = os.path.join(root, "config", "vendor_file_contexts")
    lines = read_text(path).splitlines()
    changed = []
    for rel, _, label in LABEL_ENTRIES:
        key = "/vendor/" + rel
        idx, _ = find_entry(lines, key, unescape=True)
        if idx is None:
            lines.append(escape(key) + " " + label)
            changed.append("file_contexts " + key + " = " + label)
    if changed:
        write_text(path, "\n".join(lines) + "\n")
    return changed


def update_runtime_file_contexts(root):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_file_contexts")
    if not os.path.isfile(path):
        raise SystemExit("marble-tweaks: vendor/etc/selinux/vendor_file_contexts missing")
    lines = read_text(path).splitlines()
    changed = []
    for pattern, label in RUNTIME_FC:
        found = False
        for line in lines:
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            parts = s.split()
            if len(parts) >= 2 and parts[0] == pattern:
                found = True
                break
        if not found:
            lines.append(pattern + " " + label)
            changed.append("vendor_file_contexts " + pattern + " = " + label)
    if changed:
        write_text(path, "\n".join(lines) + "\n")
    return changed


def update_policy(root, port_root=None):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_sepolicy.cil")
    if not os.path.isfile(path):
        raise SystemExit("marble-tweaks: vendor/etc/selinux/vendor_sepolicy.cil missing")
    text = read_text(path)
    rules = list(CIL_BLOCK)
    if thermal_declared([r for r in (root, port_root) if r]):
        rules += THERMAL_BLOCK
    else:
        print("marble-tweaks: sysfs_thermal not declared in the policy, thermal rules omitted")
    missing = [rule for rule in rules if rule not in text]
    changed = []
    if missing:
        if text and not text.endswith("\n"):
            text += "\n"
        text += "\n".join(missing) + "\n"
        write_text(path, text)
        changed.extend("vendor_sepolicy.cil " + rule for rule in missing)
    for pattern in ("odm/etc/selinux/precompiled_sepolicy",
                    "odm/etc/selinux/precompiled_sepolicy.*",
                    "vendor/etc/selinux/precompiled_sepolicy",
                    "vendor/etc/selinux/precompiled_sepolicy.*"):
        for path2 in sorted(glob.glob(os.path.join(root, pattern))):
            if os.path.isfile(path2):
                os.remove(path2)
                changed.append("removed " + os.path.relpath(path2, root).replace(os.sep, "/"))
    return changed


def main(argv):
    if len(argv) not in (2, 3):
        print(__doc__, file=sys.stderr)
        return 2
    root = argv[1]
    vendor = os.path.join(root, "vendor")
    for rel, _, _ in LABEL_ENTRIES:
        if not os.path.isfile(os.path.join(vendor, rel)):
            print("marble-tweaks: missing vendor/" + rel, file=sys.stderr)
            return 1

    changed = []
    changed += update_fs_config(root)
    changed += update_file_contexts(root)
    changed += update_runtime_file_contexts(root)
    changed += update_policy(root, argv[2] if len(argv) == 3 else None)
    for line in changed:
        print("marble-tweaks: " + line)
    if not changed:
        print("marble-tweaks: vendor tree already prepared")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
