#!/usr/bin/env python3
"""Label the marble micharge AIDL bridge files and extend the vendor policy.

The bridge exposes vendor.xiaomi.hardware.micharge.IMiCharge/default (AIDL V2)
on top of the stock marble charging sysfs. The binary, init rc and VINTF
fragment live under devices/marble/vendor/ and are copied into the base vendor
tree by apply_device_files(). This helper:

  * adds fs_config/file_contexts entries based on the stock HIDL micharge HAL
    (binary -> hal_micharge_default_exec, rc/xml -> vendor_configs_file);
  * adds the runtime vendor_file_contexts patterns;
  * registers the AIDL service name in vendor_service_contexts as
    hal_micharge_service and declares/adds the service type to vendor_sepolicy;
  * grants platform_app access to the bridge and the HIDL fallback (the
    PowerInsight client runs as platform_app and was denied both);
  * drops the stale precompiled_sepolicy so init compiles the updated CIL.

Usage: micharge_bridge_fix.py <base_fs_root>
"""
import glob
import os
import re
import sys

ESCAPE = re.compile(r"([^-_/a-zA-Z0-9])")

# (new path relative to the partition, stock reference file in the same partition)
LABEL_SOURCES = [
    ("bin/hw/micharge-bridge",
     "bin/hw/vendor.xiaomi.hardware.micharge@1.0-service"),
    ("etc/init/micharge-bridge.rc",
     "etc/init/vendor.xiaomi.hardware.micharge@1.0-service.rc"),
    ("etc/vintf/manifest/micharge-bridge.xml",
     "etc/vintf/manifest/vendor.xiaomi.hardware.micharge@1.0.xml"),
]

RUNTIME_FC = [
    ("/(vendor|system/vendor)/bin/hw/micharge-bridge",
     "u:object_r:hal_micharge_default_exec:s0"),
    ("/(vendor|system/vendor)/etc/init/micharge-bridge\\.rc",
     "u:object_r:vendor_configs_file:s0"),
    ("/(vendor|system/vendor)/etc/vintf/manifest/micharge-bridge\\.xml",
     "u:object_r:vendor_configs_file:s0"),
]

SERVICE_CONTEXTS = [
    ("vendor.xiaomi.hardware.micharge.IMiCharge/default",
     "u:object_r:hal_micharge_service:s0"),
]

CIL_BLOCK = [
    "(type hal_micharge_service)",
    "(roletype object_r hal_micharge_service)",
    "(typeattributeset service_manager_type (hal_micharge_service))",
    "(allow hal_micharge_default hal_micharge_service (service_manager (add find)))",
    "(allow system_server_32_0 hal_micharge_service (service_manager (find)))",
    "(allow system_app_32_0 hal_micharge_service (service_manager (find)))",
    "(allow platform_app_32_0 hal_micharge_service (service_manager (find)))",
    "(allow nfc_32_0 hal_micharge_service (service_manager (find)))",
    "(allow hal_micharge_default servicemanager_32_0 (binder (call transfer)))",
    "(allow hal_micharge_default servicemanager_32_0 (fd (use)))",
    "(allow servicemanager_32_0 hal_micharge_default (binder (call transfer)))",
    "(allow servicemanager_32_0 hal_micharge_default (fd (use)))",
    "(allow platform_app_32_0 hal_micharge_hwservice (hwservice_manager (find)))",
    "(allow platform_app_32_0 hal_micharge_default (binder (call transfer)))",
    "(allow hal_micharge_default platform_app_32_0 (binder (call transfer)))",
    "(allow platform_app_32_0 hal_micharge_default (fd (use)))",
    "(allow hal_micharge_default platform_app_32_0 (fd (use)))",
]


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


def copy_config_entry(root, rel, ref):
    """Add fs_config/file_contexts config entries for vendor/<rel>."""
    fs_path = os.path.join(root, "config", "vendor_fs_config")
    fc_path = os.path.join(root, "config", "vendor_file_contexts")
    changed = []

    fs_lines = read_text(fs_path).splitlines()
    new_fs_key = "vendor/" + rel
    ref_fs_key = "vendor/" + ref
    idx, _ = find_entry(fs_lines, new_fs_key)
    if idx is None:
        idx, _ = find_entry(fs_lines, "/" + new_fs_key)
    if idx is None:
        ridx, rline = find_entry(fs_lines, ref_fs_key)
        if ridx is None:
            ridx, rline = find_entry(fs_lines, "/" + ref_fs_key)
        if rline is None:
            raise SystemExit("micharge-bridge: no fs_config entry for reference vendor/" + ref)
        value = rline.strip().split(None, 1)[1]
        fs_lines.append(new_fs_key + " " + value)
        write_text(fs_path, "\n".join(fs_lines) + "\n")
        changed.append("fs_config " + new_fs_key + " = " + value)

    fc_lines = read_text(fc_path).splitlines()
    want_new = "/vendor/" + rel
    want_ref = "/vendor/" + ref
    idx, _ = find_entry(fc_lines, want_new, unescape=True)
    if idx is None:
        ridx, rline = find_entry(fc_lines, want_ref, unescape=True)
        if rline is None:
            raise SystemExit("micharge-bridge: no file_contexts entry for reference /vendor/" + ref)
        value = rline.strip().split(None, 1)[1]
        fc_lines.append(escape(want_new) + " " + value)
        write_text(fc_path, "\n".join(fc_lines) + "\n")
        changed.append("file_contexts " + want_new + " = " + value)
    return changed


def update_runtime_file_contexts(root):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_file_contexts")
    if not os.path.isfile(path):
        raise SystemExit("micharge-bridge: vendor/etc/selinux/vendor_file_contexts missing")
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


def update_service_contexts(root):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_service_contexts")
    if not os.path.isfile(path):
        raise SystemExit("micharge-bridge: vendor/etc/selinux/vendor_service_contexts missing")
    lines = read_text(path).splitlines()
    changed = []
    for name, label in SERVICE_CONTEXTS:
        found = False
        for line in lines:
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            parts = s.split()
            if parts and parts[0] == name:
                found = True
                break
        if not found:
            lines.append(name + " " + label)
            changed.append("vendor_service_contexts " + name + " = " + label)
    if changed:
        write_text(path, "\n".join(lines) + "\n")
    return changed


def update_policy(root):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_sepolicy.cil")
    if not os.path.isfile(path):
        raise SystemExit("micharge-bridge: vendor/etc/selinux/vendor_sepolicy.cil missing")
    text = read_text(path)
    missing = [rule for rule in CIL_BLOCK if rule not in text]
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
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    root = argv[1]
    vendor = os.path.join(root, "vendor")
    for rel, _ in LABEL_SOURCES:
        if not os.path.isfile(os.path.join(vendor, rel)):
            print("micharge-bridge: missing vendor/" + rel, file=sys.stderr)
            return 1

    changed = []
    for rel, ref in LABEL_SOURCES:
        if not os.path.isfile(os.path.join(vendor, ref)):
            print("micharge-bridge: missing stock reference vendor/" + ref, file=sys.stderr)
            return 1
        changed += copy_config_entry(root, rel, ref)
    changed += update_runtime_file_contexts(root)
    changed += update_service_contexts(root)
    changed += update_policy(root)
    for line in changed:
        print("micharge-bridge: " + line)
    if not changed:
        print("micharge-bridge: vendor tree already prepared")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
