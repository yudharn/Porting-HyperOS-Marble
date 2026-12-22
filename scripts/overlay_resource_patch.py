#!/usr/bin/env python3
"""Patch resource values in a decoded RRO overlay directory (apktool output).

Modes:
  eyecare <decoded_dir>
      Set integer green_mountain_eyecare_version to 4 (HyperOS 4 eye-care).
  credential <decoded_dir>
      Point the framework credential provider string/arrays at
      com.miui.passwords when the port ships com.miui.passwords.

Edits only res/values*/*.xml (never public.xml) and is idempotent.
"""
import glob
import os
import sys
import xml.etree.ElementTree as ET

OLD_PROVIDER = "com.miui.contentcatcher/com.miui.credential.provider.XiaomiCredentialProviderService"
NEW_PROVIDER = "com.miui.passwords/com.miui.passwords.credential.provider.XiaomiCredentialProviderService"
CRED_STRING = "config_defaultCredentialManagerHybridService"
CRED_ARRAYS = (
    "config_enabledCredentialProviderService",
    "config_primaryCredentialProviderService",
)
EYECARE_KEY = "green_mountain_eyecare_version"
EYECARE_VALUE = "4"


def value_files(decoded):
    files = []
    for directory in sorted(glob.glob(os.path.join(decoded, "res", "values*"))):
        if not os.path.isdir(directory):
            continue
        for name in sorted(os.listdir(directory)):
            if name.endswith(".xml") and name != "public.xml":
                files.append(os.path.join(directory, name))
    return files


def parse_tree(path):
    try:
        return ET.parse(path)
    except ET.ParseError as exc:
        print("overlay patch: cannot parse %s: %s" % (path, exc), file=sys.stderr)
        return None


def write_tree(path, tree):
    tree.write(path, encoding="utf-8", xml_declaration=True)


def patch_credential(decoded):
    parsed = []
    found_string = False
    found_arrays = set()
    changed = 0
    for path in value_files(decoded):
        tree = parse_tree(path)
        if tree is None:
            return None
        root = tree.getroot()
        if root.tag != "resources":
            continue
        dirty = False
        for el in root.iter():
            if el.tag == "string" and el.get("name") == CRED_STRING:
                found_string = True
                text = el.text or ""
                if OLD_PROVIDER in text:
                    count = text.count(OLD_PROVIDER)
                    el.text = text.replace(OLD_PROVIDER, NEW_PROVIDER)
                    changed += count
                    dirty = True
            elif el.tag == "string-array" and el.get("name") in CRED_ARRAYS:
                found_arrays.add(el.get("name"))
                for item in list(el):
                    if item.tag != "item" or not item.text:
                        continue
                    if OLD_PROVIDER in item.text:
                        count = item.text.count(OLD_PROVIDER)
                        item.text = item.text.replace(OLD_PROVIDER, NEW_PROVIDER)
                        changed += count
                        dirty = True
        if dirty:
            parsed.append((path, tree))
    missing = []
    if not found_string:
        missing.append(CRED_STRING)
    for name in CRED_ARRAYS:
        if name not in found_arrays:
            missing.append(name)
    if missing:
        print("overlay patch: expected credential resource(s) missing: %s" % ", ".join(missing),
              file=sys.stderr)
        return None
    for path, tree in parsed:
        write_tree(path, tree)
    if changed:
        print("changed=%d credential: %d credential provider reference(s) updated" % (changed, changed))
    else:
        print("changed=0 credential: already uses com.miui.passwords")
    return 0


def patch_eyecare(decoded):
    parsed = []
    changed = 0
    found = False
    for path in value_files(decoded):
        tree = parse_tree(path)
        if tree is None:
            return None
        root = tree.getroot()
        if root.tag != "resources":
            continue
        dirty = False
        for el in root.iter("integer"):
            if el.get("name") != EYECARE_KEY:
                continue
            found = True
            if (el.text or "").strip() != EYECARE_VALUE:
                el.text = EYECARE_VALUE
                changed += 1
                dirty = True
        if dirty:
            parsed.append((path, tree))
    if not found:
        path = os.path.join(decoded, "res", "values", "integers.xml")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        if os.path.isfile(path):
            tree = parse_tree(path)
            if tree is None:
                return None
            root = tree.getroot()
            if root.tag != "resources":
                print("overlay patch: %s is not a <resources> file" % path, file=sys.stderr)
                return None
        else:
            root = ET.Element("resources")
            tree = ET.ElementTree(root)
        node = ET.SubElement(root, "integer", {"name": EYECARE_KEY})
        node.text = EYECARE_VALUE
        parsed.append((path, tree))
        changed = 1
        print("changed=1 eyecare: added %s=%s" % (EYECARE_KEY, EYECARE_VALUE))
    for path, tree in parsed:
        write_tree(path, tree)
    if found:
        if changed:
            print("changed=%d eyecare: %s set to %s" % (changed, EYECARE_KEY, EYECARE_VALUE))
        else:
            print("changed=0 eyecare: %s already %s" % (EYECARE_KEY, EYECARE_VALUE))
    return 0


def main(argv):
    if len(argv) != 3 or argv[1] not in ("eyecare", "credential"):
        print(__doc__, file=sys.stderr)
        return 2
    if argv[1] == "credential":
        result = patch_credential(argv[2])
    else:
        result = patch_eyecare(argv[2])
    return 2 if result is None else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
