#!/usr/bin/env bash
# Regression test for scripts/settings_zk_patch.py: adds the ZK thermal UI
# activity + Additional settings preference to a decoded Settings tree and
# replaces private framework drawable refs that aapt2 rejects.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

mkdec() { # dir
    local d=$1
    rm -rf "$d"
    mkdir -p "$d/res/values" "$d/res/xml"
    cat > "$d/AndroidManifest.xml" <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="com.android.settings">
    <application android:label="Settings">
        <activity android:name=".X" android:theme="@android:style/Theme.Holo.Light.CompactMenu" />
    </application>
</manifest>
XML
    cat > "$d/res/values/strings.xml" <<'XML'
<resources>
    <string name="additional_settings">Additional settings</string>
    <string name="other">Other</string>
</resources>
XML
    cat > "$d/res/xml/additional_settings.xml" <<'XML'
<PreferenceScreen xmlns:android="http://schemas.android.com/apk/res/android" android:title="@string/additional_settings">
    <Preference android:title="@string/other" />
</PreferenceScreen>
XML
    cat > "$d/res/xml/other.xml" <<'XML'
<PreferenceScreen xmlns:android="http://schemas.android.com/apk/res/android">
    <Preference android:title="@string/other" />
</PreferenceScreen>
XML
    cat > "$d/res/values/arrays.xml" <<'XML'
<resources>
    <array name="x">
        <item>@android:drawable/numberpicker_up_holo_light</item>
        <item>@android:drawable/panel_bg_holo_dark</item>
        <item>@android:drawable/ic_menu_add</item>
    </array>
</resources>
XML
    cat > "$d/res/values/colors.xml" <<'XML'
<resources>
    <color name="accent">@android:color/accent_material_dark</color>
    <color name="own">#FF123456</color>
</resources>
XML
    cat > "$d/res/values/styles.xml" <<'XML'
<resources>
    <style name="X">
        <item name="android:magnifierVerticalOffset">1.0dip</item>
        <item name="android:textColor">#FFFFFFFF</item>
    </style>
</resources>
XML
}

mkdec "$work/dec"
python3 "$repo/scripts/settings_zk_patch.py" --decoded "$work/dec" > "$work/out1" 2>&1
check "activity added" grep -q 'android:name="com.thermalzk.ThermalProfiles"' "$work/dec/AndroidManifest.xml"
check "activity is exported" grep -q 'android:exported="true"' "$work/dec/AndroidManifest.xml"
check "activity uses the Settings theme" grep -q 'Theme.DeviceDefault.Settings' "$work/dec/AndroidManifest.xml"
check "preference added to the Additional settings xml" grep -q 'com.thermalzk.ThermalProfiles' "$work/dec/res/xml/additional_settings.xml"
check "preference has the MAIN action" grep -q 'android.intent.action.MAIN' "$work/dec/res/xml/additional_settings.xml"
check "other xml untouched" bash -c "! grep -q thermalzk '$work/dec/res/xml/other.xml'"
check "private-safe prefix added to private drawables" \
    grep -q '@\*android:drawable/numberpicker_up_holo_light' "$work/dec/res/values/arrays.xml"
check "private-safe prefix added to public drawables too (same resource)" \
    grep -q '@\*android:drawable/ic_menu_add' "$work/dec/res/values/arrays.xml"
check "no unstarred framework reference left in values" \
    python3 -c "
import sys
for f in ['$work/dec/res/values/arrays.xml', '$work/dec/res/values/colors.xml']:
    s = open(f).read().replace('@*android:', '')
    assert '@android:' not in s, f
"
check "private color kept by name" \
    grep -q '@\*android:color/accent_material_dark' "$work/dec/res/values/colors.xml"
check "own color untouched" grep -q '#FF123456' "$work/dec/res/values/colors.xml"
check "manifest framework style made private-safe" \
    grep -q '@\*android:style/Theme.Holo.Light.CompactMenu' "$work/dec/AndroidManifest.xml"

# idempotent: a second run does not duplicate anything
python3 "$repo/scripts/settings_zk_patch.py" --decoded "$work/dec" > "$work/out2" 2>&1
check "second run keeps one activity" bash -c "test \$(grep -c 'com.thermalzk.ThermalProfiles' '$work/dec/AndroidManifest.xml') -eq 1"
check "second run keeps one preference" bash -c "test \$(grep -c 'com.thermalzk.ThermalProfiles' '$work/dec/res/xml/additional_settings.xml') -eq 1"

# --fix-log also replaces ?android:attr references to private attributes
mkdir -p "$work/dec/res/drawable"
cat > "$work/dec/res/drawable/ripple.xml" <<'XML'
<ripple xmlns:android="http://schemas.android.com/apk/res/android">
    <item android:color="?android:attr/clickColor" />
</ripple>
XML
# Private framework attrs can be decoded in the androidprv namespace or left as
# a raw numeric reference; both must be fixed too.
cat > "$work/dec/res/drawable/ripple_private.xml" <<'XML'
<ripple xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:androidprv="http://schemas.android.com/apk/prv/res/android">
    <item android:color="?androidprv:attr/clickColor" />
    <item android:color="?16843820" />
</ripple>
XML
cat > "$work/dec/res/drawable/ripple_numeric.xml" <<'XML'
<ripple xmlns:android="http://schemas.android.com/apk/res/android">
    <item android:color="?16843820" />
</ripple>
XML
# --fix-log removes style items that use private framework attributes
cat > "$work/rebuild.log" <<'LOG'
W: /tmp/settings_decoded/res/values/styles.xml:4927: error: style attribute 'android:attr/magnifierVerticalOffset' is private.
W: /tmp/settings_decoded/res/values/styles.xml:4928: error: style attribute 'android:attr/pathColor' is private.
LOG
sed "s|/tmp/settings_decoded|$work/dec|" "$work/rebuild.log" > "$work/rebuild2.log"
printf 'W: %s/res/drawable/ripple.xml:2: error: resource android:attr/clickColor is private.\n' "$work/dec" >> "$work/rebuild2.log"
printf 'W: %s/res/drawable/ripple_private.xml:3: error: resource android:attr/clickColor is private.\n' "$work/dec" >> "$work/rebuild2.log"
printf 'W: %s/res/drawable/ripple_numeric.xml:2: error: resource android:attr/clickColor is private.\n' "$work/dec" >> "$work/rebuild2.log"
python3 "$repo/scripts/settings_zk_patch.py" --decoded "$work/dec" --fix-log "$work/rebuild2.log" > "$work/fixlog" 2>&1
check "private style item removed" bash -c "! grep -q magnifierVerticalOffset '$work/dec/res/values/styles.xml'"
check "public style item kept" grep -q 'android:textColor' "$work/dec/res/values/styles.xml"
check "fix-log reports the removal" grep -q 'removed private framework style items: magnifierVerticalOffset pathColor' "$work/fixlog"
check "private theme attr replaced with a public color attr" \
    grep -q '?android:attr/colorAccent' "$work/dec/res/drawable/ripple.xml"
check "private namespace theme attr replaced" \
    grep -q '?android:attr/colorAccent' "$work/dec/res/drawable/ripple_private.xml"
check "numeric private attr reference replaced" \
    bash -c "grep -q '?android:attr/colorAccent' '$work/dec/res/drawable/ripple_numeric.xml' && ! grep -q '?16843820' '$work/dec/res/drawable/ripple_numeric.xml'"

# fails loudly when the Additional settings screen is missing
mkdec "$work/bad"
rm -f "$work/bad/res/xml/additional_settings.xml"
sed -i 's/Additional settings/Something else/' "$work/bad/res/values/strings.xml"
check "missing Additional settings fails the build" \
    bash -c "! python3 '$repo/scripts/settings_zk_patch.py' --decoded '$work/bad'"

# smali payload and the zk_thermal prebuilts are in the repo
check "ZK settings smali present" test -s "$repo/prebuilts/zk_thermal/settings_smali/com/thermalzk/ThermalProfiles.smali"
check "ZK services smali present" test -s "$repo/prebuilts/zk_thermal/services_smali/com/thermalzk/ThermalManager.smali"
check "ZK workflow calls the script" grep -q 'settings_zk_patch.py' "$repo/.github/workflows/patch-settings-zk.yml"

exit "$fail"
