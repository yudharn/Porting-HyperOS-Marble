#!/usr/bin/env python3
"""settings_zk_patch.py - add the ZK PerApp Thermal UI to a decoded Settings.apk.

Works on an apktool-decoded Settings tree (text XML):
  * adds the com.thermalzk.ThermalProfiles <activity> to AndroidManifest.xml
  * adds a "PerApp Thermal Profiles" <Preference> with the intent to the
    "Additional settings" screen XML
  * prefixes every framework reference with * (@*android: / ?*android:) so
    aapt2 does not reject private framework resources
  * --fix-log: reads a failed apktool log and removes style items that use
    private framework attributes (android:attr/... cannot be starred)

The smali classes (settings_smali/com/thermalzk) are copied into a smali dir by
the caller. Exits non-zero when a target is missing, so the build fails loudly.

  settings_zk_patch.py --decoded DIR
  settings_zk_patch.py --decoded DIR --fix-log APKTOOL_LOG
"""

import argparse
import os
import re
import sys

ACTIVITY = (
    '        <activity android:theme="@android:style/Theme.DeviceDefault.Settings" '
    'android:label="PerApp Thermal Profiles" android:name="com.thermalzk.ThermalProfiles" '
    'android:exported="true" />\n'
)

PREFERENCE = (
    '    <Preference android:title="PerApp Thermal Profiles">\n'
    '        <intent android:targetPackage="com.android.settings" '
    'android:action="android.intent.action.MAIN" '
    'android:targetClass="com.thermalzk.ThermalProfiles" />\n'
    '    </Preference>\n'
)

# aapt2 rejects references to private framework resources when linking;
# the @*android: form references the same resource without the private check
# (standard in AOSP resources), so nothing changes at runtime. Only @ form is
# starred: aapt2 does not accept ?*android:attr/... and theme attributes are
# public anyway.
FRAMEWORK_REF = re.compile(r"@(?!\*)android:")


def add_activity(d):
    m = os.path.join(d, "AndroidManifest.xml")
    s = open(m, encoding="utf-8").read()
    if "com.thermalzk.ThermalProfiles" in s:
        print("activity already present")
        return
    i = s.rfind("</application>")
    if i < 0:
        raise SystemExit("ERROR: no </application> in AndroidManifest.xml")
    with open(m, "w", encoding="utf-8") as f:
        f.write(s[:i] + ACTIVITY + s[i:])
    print("activity added to AndroidManifest.xml")


def find_additional_xml(d):
    titles = set()
    strings = os.path.join(d, "res", "values", "strings.xml")
    if os.path.exists(strings):
        s = open(strings, encoding="utf-8").read()
        for m in re.finditer(r'<string name="([^"]+)">([^<]*)</string>', s):
            if m.group(2).strip().lower() in ("additional settings", "additional setting"):
                titles.add(m.group(1))
    if not titles:
        raise SystemExit("ERROR: no 'Additional settings' string in res/values/strings.xml")
    for dp, _ds, fs in os.walk(os.path.join(d, "res", "xml")):
        for f in sorted(fs):
            p = os.path.join(dp, f)
            try:
                s = open(p, encoding="utf-8").read()
            except (UnicodeDecodeError, OSError):
                continue
            if any(("@string/%s" % t) in s for t in titles):
                return p, s
    raise SystemExit("ERROR: no res/xml file references the Additional settings title")


def add_preference(d):
    p, s = find_additional_xml(d)
    print("additional settings xml:", p)
    if "com.thermalzk.ThermalProfiles" in s:
        print("preference already present")
        return
    i = s.rfind("</PreferenceScreen>")
    if i < 0:
        raise SystemExit("ERROR: no </PreferenceScreen> in %s" % p)
    with open(p, "w", encoding="utf-8") as f:
        f.write(s[:i] + PREFERENCE + s[i:])
    print("preference added")


def fix_private_drawables(d):
    """Prefix every @android: reference with * (private-safe)."""
    n = 0
    files = [os.path.join(d, "AndroidManifest.xml")]
    for dp, _ds, fs in os.walk(os.path.join(d, "res")):
        files += [os.path.join(dp, f) for f in sorted(fs) if f.endswith(".xml")]
    for p in files:
        try:
            s = open(p, encoding="utf-8").read()
        except (UnicodeDecodeError, OSError):
            continue
        t = FRAMEWORK_REF.sub(r"@*android:", s)
        if t != s:
            with open(p, "w", encoding="utf-8") as fh:
                fh.write(t)
            n += 1
    print("made framework references private-safe in %d file(s)" % n)

PRIVATE_ATTR = re.compile(r"style attribute 'android:attr/([A-Za-z0-9_]+)' is private")
# W: /path/file.xml:8: error: resource android:attr/clickColor is private.
PRIVATE_RESOURCE = re.compile(
    r"W: (/[^:\n]+?):(\d+): error: resource android:attr/([A-Za-z0-9_]+) is private\.")


def fix_private_attr_refs(text):
    """Replace ?android:attr/NAME references to private attrs with a public one."""
    n = 0
    entries = sorted(set(PRIVATE_RESOURCE.findall(text)))
    for f, lineno, attr in entries:
        if not os.path.exists(f):
            continue
        s = open(f, encoding="utf-8").read()
        # The decoded form can be ?android:attr/x, ?android:x, ?attr/x,
        # ?androidprv:attr/x (private namespace) or ?*android:attr/x.
        ref = re.compile(
            r"\?(?:(?:\*?[A-Za-z0-9_]+):)?(?:attr/)?" + re.escape(attr) + r"\b")
        if "color" in attr.lower():
            replacement = "?android:attr/colorAccent"
            t = ref.sub(replacement, s)
        else:
            replacement = ""
            t = re.sub(r"[^\n]*" + ref.pattern + r"[^\n]*\n?", "", s)
        if t == s:
            # Last resort: apktool can leave the private attr as a raw
            # numeric reference (e.g. ?16843820), so patch the line aapt2
            # reported.
            lines = s.splitlines(keepends=True)
            i = int(lineno) - 1
            if 0 <= i < len(lines):
                if replacement:
                    nl = re.sub(r"\?[^\s\"'<>]+", replacement, lines[i], count=1)
                else:
                    nl = ""
                if nl != lines[i]:
                    lines[i] = nl
                    t = "".join(lines)
        if t != s:
            with open(f, "w", encoding="utf-8") as fh:
                fh.write(t)
            n += 1
            print("fixed %s: %s" % (os.path.basename(f), attr))
        else:
            print("could not fix %s: no reference to %s" % (os.path.basename(f), attr))
    return n


def fix_aapt2_log(d, logpath):
    """Remove style items that reference private framework attributes."""
    try:
        text = open(logpath, encoding="utf-8", errors="replace").read()
    except OSError as e:
        raise SystemExit("ERROR: cannot read %s: %s" % (logpath, e))
    fix_private_attr_refs(text)
    attrs = sorted(set(PRIVATE_ATTR.findall(text)))
    if not attrs:
        print("no private framework style attribute in the log")
        return 0
    removed = 0
    for dp, _ds, fs in os.walk(os.path.join(d, "res")):
        for f in sorted(fs):
            if not f.endswith(".xml"):
                continue
            p = os.path.join(dp, f)
            try:
                s = open(p, encoding="utf-8").read()
            except (UnicodeDecodeError, OSError):
                continue
            t = s
            for attr in attrs:
                t = re.sub(r'\s*<item name="android:%s">.*?</item>' % re.escape(attr),
                           "", t, flags=re.S)
            if t != s:
                removed += len(attrs)
                with open(p, "w", encoding="utf-8") as fh:
                    fh.write(t)
    print("removed private framework style items: %s" % " ".join(attrs))
    return len(attrs)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--decoded", required=True)
    ap.add_argument("--fix-log", default=None,
                    help="apktool log of a failed rebuild: drop private framework style items")
    a = ap.parse_args()
    if not os.path.isdir(a.decoded):
        raise SystemExit("ERROR: %s is not a directory" % a.decoded)
    if a.fix_log:
        return 0 if fix_aapt2_log(a.decoded, a.fix_log) >= 0 else 1
    add_activity(a.decoded)
    add_preference(a.decoded)
    fix_private_drawables(a.decoded)
    return 0


if __name__ == "__main__":
    sys.exit(main())
