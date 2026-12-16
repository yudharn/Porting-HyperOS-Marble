#!/usr/bin/env python3
"""settings_zk_patch.py - add the ZK PerApp Thermal UI to a decoded Settings.apk.

Works on an apktool-decoded Settings tree (text XML):
  * adds the com.thermalzk.ThermalProfiles <activity> to AndroidManifest.xml
  * adds a "PerApp Thermal Profiles" <Preference> with the intent to the
    "Additional settings" screen XML
  * replaces private @android:drawable references that make aapt2 refuse the
    rebuild (the MIUI numberpicker array) with a public drawable

The smali classes (settings_smali/com/thermalzk) are copied into a smali dir by
the caller. Exits non-zero when a target is missing, so the build fails loudly.

  settings_zk_patch.py --decoded DIR [--string-name additional_settings]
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
# the @*android: / ?*android: form references the same resource without the
# private check (standard in AOSP resources), so nothing changes at runtime
FRAMEWORK_REF = re.compile(r"([@?])(?!\*)android:")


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
    """Prefix every @android: / ?android: reference with * (private-safe)."""
    n = 0
    for dp, _ds, fs in os.walk(os.path.join(d, "res")):
        for f in sorted(fs):
            if not f.endswith(".xml"):
                continue
            p = os.path.join(dp, f)
            try:
                s = open(p, encoding="utf-8").read()
            except (UnicodeDecodeError, OSError):
                continue
            t = FRAMEWORK_REF.sub(r"\1*android:", s)
            if t != s:
                with open(p, "w", encoding="utf-8") as fh:
                    fh.write(t)
                n += 1
    print("made framework references private-safe in %d file(s)" % n)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--decoded", required=True)
    a = ap.parse_args()
    if not os.path.isdir(a.decoded):
        raise SystemExit("ERROR: %s is not a directory" % a.decoded)
    add_activity(a.decoded)
    add_preference(a.decoded)
    fix_private_drawables(a.decoded)
    return 0


if __name__ == "__main__":
    sys.exit(main())
