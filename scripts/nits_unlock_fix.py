#!/usr/bin/env python3
"""Apply and label the 1000NitsUnlock marble panel XMLs in a vendor tree.

The two mdss_dsi panel XMLs from 1000NitsUnlock-v0.2.zip live under
devices/marble/vendor/etc/ and are copied over the base vendor tree by
apply_device_files(). The repacker labels files without a config entry as
vendor_file, so this helper verifies the modded brightness values (so a stock
or wrong XML cannot slip in) and makes sure config/vendor_fs_config,
config/vendor_file_contexts and the runtime vendor_file_contexts label both
files as vendor_configs_file.

Usage: nits_unlock_fix.py <base_fs_root>
"""
import os
import re
import sys
import xml.etree.ElementTree as ET

XML_NAMES = [
    "mdss_dsi_m16t_36_02_0a_dsc_vid_mi.xml",
    "mdss_dsi_m16t_36_0d_0b_dsc_vid_mi.xml",
]
EXPECTED = {
    "maxBrightnessEnable": "0",
    "typicalBrightness": "500",
    "startBrightness": "408",
    "brightnessStep": "1.5",
    "PanelMaxDbv": "4095",
    "ManualMaxBl": "8191",
    "autoMaxBl": "8191",
    "maxBL": "8191",
}
ESCAPE = re.compile(r"([^-_/a-zA-Z0-9])")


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
            return idx
    return None


def verify_xml(path):
    name = os.path.basename(path)
    try:
        root = ET.parse(path).getroot()
    except ET.ParseError as exc:
        raise SystemExit("nits-unlock: %s is not valid XML: %s" % (name, exc))
    for tag, want in EXPECTED.items():
        node = root.find(".//" + tag)
        got = node.text.strip() if node is not None and node.text else None
        if got != want:
            raise SystemExit(
                "nits-unlock: %s has %s=%r, expected %r "
                "(stock or wrong XML)" % (name, tag, got, want)
            )
    return name


def reference_value(lines, target_rels, unescape=False):
    """Value of a sibling vendor/etc XML entry, preferring mdss_dsi files."""
    found = []
    for line in lines:
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        parts = stripped.split(None, 1)
        if len(parts) != 2:
            continue
        key = parts[0].replace("\\", "") if unescape else parts[0]
        rel = key.lstrip("/")
        if rel in target_rels:
            continue
        if rel.startswith("vendor/etc/") and rel.endswith(".xml"):
            priority = 0 if os.path.basename(rel).startswith("mdss_dsi_") else 1
            found.append((priority, parts[1]))
    if not found:
        return None
    found.sort(key=lambda item: item[0])
    return found[0][1]


def ensure_configs(root):
    fs_path = os.path.join(root, "config", "vendor_fs_config")
    fc_path = os.path.join(root, "config", "vendor_file_contexts")
    if not os.path.isfile(fs_path) or not os.path.isfile(fc_path):
        raise SystemExit(
            "nits-unlock: config/vendor_fs_config or "
            "config/vendor_file_contexts missing"
        )
    fs_lines = read_text(fs_path).splitlines()
    fc_lines = read_text(fc_path).splitlines()
    target_rels = {"vendor/etc/" + name for name in XML_NAMES}
    changed = []
    fs_changed = False
    fc_changed = False

    for name in XML_NAMES:
        dst = "etc/" + name
        new_fs = "vendor/" + dst
        if find_entry(fs_lines, new_fs) is None and \
                find_entry(fs_lines, "/" + new_fs) is None:
            value = reference_value(fs_lines, target_rels) or "0 0 0644"
            fs_lines.append(new_fs + " " + value)
            changed.append("fs_config " + new_fs + " = " + value)
            fs_changed = True

        want_fc = "/vendor/" + dst
        if find_entry(fc_lines, want_fc, unescape=True) is None:
            value = reference_value(fc_lines, target_rels, unescape=True) or \
                "u:object_r:vendor_configs_file:s0"
            fc_lines.append(escape(want_fc) + " " + value)
            changed.append("file_contexts " + want_fc + " = " + value)
            fc_changed = True

    if fs_changed:
        write_text(fs_path, "\n".join(fs_lines) + "\n")
    if fc_changed:
        write_text(fc_path, "\n".join(fc_lines) + "\n")
    return changed


def ensure_runtime_contexts(root):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_file_contexts")
    if not os.path.isfile(path):
        return []
    lines = read_text(path).splitlines()
    existing = set()
    for line in lines:
        stripped = line.strip()
        if stripped and not stripped.startswith("#"):
            existing.add(stripped.split(None, 1)[0])
    changed = []
    for name in XML_NAMES:
        pattern = r"/(vendor|system/vendor)/etc/" + re.escape(name)
        if pattern in existing:
            continue
        lines.append(pattern + " u:object_r:vendor_configs_file:s0")
        changed.append("vendor_file_contexts " + pattern)
    if changed:
        write_text(path, "\n".join(lines) + "\n")
    return changed


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: nits_unlock_fix.py <base_fs_root>")
    root = sys.argv[1]
    etc = os.path.join(root, "vendor", "etc")
    for name in XML_NAMES:
        path = os.path.join(etc, name)
        if not os.path.isfile(path):
            raise SystemExit(
                "nits-unlock: missing vendor/etc/%s "
                "(devices/marble/vendor/etc not copied?)" % name
            )
        verify_xml(path)

    changed = ensure_configs(root)
    changed += ensure_runtime_contexts(root)
    if changed:
        print("nits-unlock: labeled the 1000NitsUnlock panel XMLs")
        for line in changed:
            print("nits-unlock: " + line)
    else:
        print("nits-unlock: 1000NitsUnlock panel XMLs already prepared")
    print(
        "nits-unlock: verified maxBrightnessEnable=0, typicalBrightness=500, "
        "startBrightness=408, brightnessStep=1.5, PanelMaxDbv=4095, "
        "ManualMaxBl=8191 on 2 panel XMLs"
    )


if __name__ == "__main__":
    main()
