#!/usr/bin/env bash
# Regression test for the default-installed apps: Morphe Gboard, YouTube and
# YouTube Music. They are installed by default with no workflow input/toggle.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

GBOARD_URL="https://github.com/yudharn/YouTube-Patched/releases/download/morphe-v2.7.0-dev.4-yt-21.49.128-ytm-9.50.51-gb-18.8.3.1022711984-p5.1.0/Gboard-18.8.3.1022711984-Morphe-5.1.0-NONROOT.apk"
YT_URL="https://github.com/yudharn/YouTube-Patched/releases/download/morphe-v2.7.0-dev.4-yt-21.49.128-ytm-9.50.51-gb-18.8.3.1022711984-p5.1.0/YouTube-21.49.128-Morphe-2.7.0-dev.4-ROOT.apk"
YTM_URL="https://github.com/yudharn/YouTube-Patched/releases/download/morphe-v2.7.0-dev.4-yt-21.49.128-ytm-9.50.51-gb-18.8.3.1022711984-p5.1.0/YouTube-Music-9.50.51-Morphe-2.7.0-dev.4-ROOT.apk"
CAL_URL="https://github.com/yudharn/Builder/releases/download/5.10.270-Melt-Rebase-20260915_2014/Calendar_G-18.0.13.apk"
SR_URL="https://github.com/yudharn/Builder/releases/download/5.10.270-Melt-Rebase-20260915_2014/Rekam.Layar_4.16.3.9.1.apk"

# defaults without any env override
unset YOUTUBE_APK YOUTUBE_MUSIC_APK GALLERY_APK MEDIAEDITOR_APK CAMERA_APK APPS_FROM_URL
unset CALENDAR_APK_URL SCREENRECORDER_APK_URL
is_true() { [[ ${1,,} == true || $1 == 1 || ${1,,} == yes ]]; }
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die()  { printf 'DIE %s\n' "$*"; exit 1; }
SCRIPT_DIR="$repo/scripts"
export SCRIPT_DIR
# shellcheck source=../scripts/port_apps.sh
source "$repo/scripts/port_apps.sh"

check "YouTube default URL" test "$YOUTUBE_APK" = "$YT_URL"
check "YouTube Music default URL" test "$YOUTUBE_MUSIC_APK" = "$YTM_URL"
check "Calendar default URL" test "$CALENDAR_APK_URL" = "$CAL_URL"
check "Screen Recorder default URL" test "$SCREENRECORDER_APK_URL" = "$SR_URL"
check "port.sh Gboard default URL" grep -qF "$GBOARD_URL" "$repo/scripts/port.sh"
check "port.sh Gboard expected package is Morphe Gboard" \
    grep -q '^GBOARD_PACKAGE=${GBOARD_PACKAGE:-com.google.android.inputmethod.latin}' "$repo/scripts/port.sh"

# URL checking covers the three default URL apps
check_url() { printf 'CHECK %s %s\n' "$1" "$2"; }
apps_check_urls > "$work/urls.out"
check "YouTube URL checked at stage 0" \
    grep -qF "CHECK YOUTUBE_APK $YT_URL" "$work/urls.out"
check "YouTube Music URL checked at stage 0" \
    grep -qF "CHECK YOUTUBE_MUSIC_APK $YTM_URL" "$work/urls.out"
check "Calendar URL checked at stage 0" \
    grep -qF "CHECK CALENDAR_APK_URL $CAL_URL" "$work/urls.out"
check "Screen Recorder URL checked at stage 0" \
    grep -qF "CHECK SCREENRECORDER_APK_URL $SR_URL" "$work/urls.out"
check "Camera URL still checked" grep -q '^CHECK CAMERA_APK ' "$work/urls.out"
check "empty Gallery/MediaEditor URLs not checked" \
    bash -c "! grep -qE 'CHECK (GALLERY|MEDIAEDITOR)_APK' '$work/urls.out'"

# Orchestration: all three defaults installed without options
WORK="$work/apps_work"
P_FS="$work/port_fs"; mkdir -p "$P_FS"
apps_install() { printf 'INSTALL %s|%s|%s|%s\n' "$1" "$2" "$3" "$4"; }
apps_from_url > "$work/apps.out"
check "YouTube installed by default" \
    grep -qxF "INSTALL youtube|com.google.android.youtube|$YT_URL|product/app/YouTube" "$work/apps.out"
check "YouTube Music installed by default" \
    grep -qxF "INSTALL youtube_music|com.google.android.apps.youtube.music|$YTM_URL|product/app/YouTubeMusic" "$work/apps.out"
check "camera still installed" grep -q '^INSTALL camera|com.android.camera|' "$work/apps.out"
check "gallery/mediaeditor skipped when empty" \
    bash -c "! grep -qE '^INSTALL (gallery|mediaeditor)\\|' '$work/apps.out'"
APPS_FROM_URL=false apps_from_url > "$work/apps-off.out"
check "APPS_FROM_URL=false disables URL installs" \
    bash -c "! grep -q '^INSTALL ' '$work/apps-off.out'"
APPS_FROM_URL=false apps_check_urls > "$work/urls-off.out"
check "Calendar/Screen Recorder URLs still checked when APPS_FROM_URL=false" \
    bash -c "grep -qF 'CHECK CALENDAR_APK_URL $CAL_URL' '$work/urls-off.out' && grep -qF 'CHECK SCREENRECORDER_APK_URL $SR_URL' '$work/urls-off.out'"
check "YouTube URLs not checked when APPS_FROM_URL=false" \
    bash -c "! grep -qE 'CHECK (YOUTUBE|YOUTUBE_MUSIC)_APK' '$work/urls-off.out'"

# ------------------------------------------------------------------ Gallery default for HyperOS 4
# HyperOS 4 donors always get the project's modded global Gallery; HyperOS 3
# donors keep theirs, and an explicit GALLERY_APK still wins.
eval "$(sed -n '/^get_prop()/,/^}/p' "$repo/scripts/port.sh")"
GALLERY_OS4_APK="https://example.invalid/Gallery-os4.apk"
mkdir -p "$P_FS/system/system"
printf 'ro.mi.os.version.name=OS4.0.100.1.XPICNXM\n' > "$P_FS/system/system/build.prop"
apps_from_url > "$work/gallery-os4.out" 2>&1
check "HyperOS 4 donor installs the default Gallery" \
    grep -qxF "INSTALL gallery|com.miui.gallery|$GALLERY_OS4_APK|product/priv-app/MiuiGallery" "$work/gallery-os4.out"
check "HyperOS 4 default Gallery URL checked" \
    grep -qF "CHECK GALLERY_OS4_APK $GALLERY_OS4_APK" "$work/gallery-os4.out"
check "HyperOS 4 default Gallery logged" \
    grep -q 'HyperOS 4 donor -> default Gallery' "$work/gallery-os4.out"

GALLERY_APK="https://example.invalid/Gallery-custom.apk" apps_from_url > "$work/gallery-custom.out" 2>&1
check "explicit GALLERY_APK overrides the HyperOS 4 default" \
    grep -qxF "INSTALL gallery|com.miui.gallery|https://example.invalid/Gallery-custom.apk|product/priv-app/MiuiGallery" "$work/gallery-custom.out"
check "explicit GALLERY_APK is used once" \
    test "$(grep -c '^INSTALL gallery|' "$work/gallery-custom.out")" -eq 1
# shellcheck disable=SC2034  # read by the sourced gallery_source/apps_from_url
GALLERY_APK=""
printf 'ro.mi.os.version.name=OS3.0.30.0.XEQCNXM\n' > "$P_FS/system/system/build.prop"
apps_from_url > "$work/gallery-os3.out" 2>&1
check "HyperOS 3 donor keeps the donor Gallery" \
    bash -c "! grep -q '^INSTALL gallery|' '$work/gallery-os3.out'"

printf 'ro.mi.os.version.name=OS4.0.100.1.XPICNXM\n' > "$P_FS/system/system/build.prop"
if ( # shellcheck disable=SC2034  # read by the sourced apps_from_url
     apps_install() { APPS_INSTALL_SKIPPED=1; }; apps_from_url > "$work/gallery-fail.out" 2>&1 ); then
    echo "FAIL: unusable HyperOS 4 default Gallery fails loudly"; fail=1
else
    echo "ok: unusable HyperOS 4 default Gallery fails loudly"
fi
check "Gallery failure names the default Gallery" \
    grep -q 'Gallery: the HyperOS 4 default Gallery could not be installed' "$work/gallery-fail.out"

# add_gboard(): installs the APK, extracts native libs, removes duplicate package copies
python3 - "$work/fake_gboard.apk" <<'PY'
import struct, sys, zipfile

def spool(strings):
    data, offs = b"", []
    for s in strings:
        offs.append(len(data))
        b = s.encode()
        data += bytes([len(s), len(b)]) + b + b"\x00"
    hsize = 28
    total = hsize + 4 * len(strings) + len(data)
    head = struct.pack("<HHIIIIII", 0x0001, hsize, total, len(strings), 0, 0x100,
                       hsize + 4 * len(strings), 0)
    return head + struct.pack("<%dI" % len(strings), *offs) + data

strings = ["manifest", "package", "com.google.android.inputmethod.latin"]
pool = spool(strings)
attr = struct.pack("<IIIHBBI", 0xffffffff, 1, 2, 8, 0, 3, 2)
ext = struct.pack("<IIHHHHHH", 0xffffffff, 0, 20, 20, 1, 0, 0, 0)
node = struct.pack("<II", 1, 0)
elem = struct.pack("<HHI", 0x0102, 16, 8 + len(node) + len(ext) + len(attr)) + node + ext + attr
manifest = struct.pack("<HHI", 0x0003, 8, 8 + len(pool) + len(elem)) + pool + elem
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("AndroidManifest.xml", manifest)
    z.writestr("lib/arm64-v8a/libgboard_test.so", b"fake")
PY
P_FS="$work/fs"
mkdir -p "$P_FS/product/app/OldGboard" "$work/dl"
cp "$work/fake_gboard.apk" "$P_FS/product/app/OldGboard/Gboard.apk"
eval "$(sed -n '/^add_gboard()/,/^}/p' "$repo/scripts/port.sh")"
fetch() { echo "$1"; }
# shellcheck disable=SC2034  # consumed by the evaluated add_gboard()
GBOARD_APK="$work/fake_gboard.apk"
# shellcheck disable=SC2034
GBOARD_DIR=product/app/LatinImeGoogle
# shellcheck disable=SC2034
GBOARD_PACKAGE=com.google.android.inputmethod.latin
# shellcheck disable=SC2034
WORK="$work/gboard_work"; mkdir -p "$WORK"
add_gboard > "$work/gboard.out" 2>&1
check "Gboard APK installed as system app" \
    test -s "$P_FS/product/app/LatinImeGoogle/LatinImeGoogle.apk"
check "Gboard native lib extracted" \
    test -s "$P_FS/product/app/LatinImeGoogle/lib/arm64/libgboard_test.so"
check "Gboard duplicate package copy removed" test ! -e "$P_FS/product/app/OldGboard"
check "Gboard duplicate warning logged" grep -q 'Gboard: duplicate copy in product/app/OldGboard removed' "$work/gboard.out"
check "Gboard package recorded for debloat keep" test "$GBOARD_PKG_REAL" = "com.google.android.inputmethod.latin"
check "Gboard success logged" grep -q 'Gboard: com.google.android.inputmethod.latin -> product/app/LatinImeGoogle/LatinImeGoogle.apk' "$work/gboard.out"

# Workflow: no Gboard/YouTube inputs or toggles, input cap stays <= 25
python3 - "$repo/.github/workflows/port-hyperos.yml" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
block = text.split("  workflow_dispatch:", 1)[1].split("\npermissions:", 1)[0]
names = re.findall(r"^      ([A-Za-z0-9_-]+):\s*$", block, re.M)
assert len(names) <= 25, "workflow_dispatch inputs = %d (>25): %s" % (len(names), names)
for bad in ("gboard", "youtube", "ytmusic", "yt_music"):
    assert not any(bad in n.lower() for n in names), (bad, names)
assert "gboard_apk_url" not in text
assert "inputs.youtube" not in text.lower() and "inputs.gboard" not in text.lower()
assert "GBOARD_APK: ${{" not in text
assert "GBOARD_PACKAGE: com.google.android.inputmethod.latin" in text
assert "mount_rw" in names, names
assert text.count("MOUNT_RW: ${{ inputs.mount_rw }}") == 2, "MOUNT_RW must be wired in Port ROM and Summary"
assert "Mount rw at boot | ${MOUNT_RW}" in text
print("ok: no Gboard/YouTube workflow options, %d inputs" % len(names))
PY
check "workflow has no app options and stays under input cap" true
check "workflow exposes mount_rw and wires MOUNT_RW" \
    grep -q 'MOUNT_RW: \${{ inputs.mount_rw }}' "$repo/.github/workflows/port-hyperos.yml"

# ------------------------------------------------------------------ default_apps_install (new default system APKs)
# Stub apps_install + helpers to record calls, then verify default_apps_install
# selects HyperOS 3 vs HyperOS 4 launcher by donor version and installs every
# default app unconditionally.
INSTALL_CALLS="$work/default_apps_calls"
: > "$INSTALL_CALLS"
apps_install() {
    printf 'INSTALL %s|%s|%s|%s\n' "$1" "$2" "$3" "$4" >> "$INSTALL_CALLS"
    # shellcheck disable=SC2034  # read by default_apps_install()
    if [[ ${FAIL_CALENDAR:-0} == 1 && $1 == calendar ]]; then APPS_INSTALL_SKIPPED=1; fi
}
apps_drop_package() { printf 'DROP %s|%s\n' "$1" "$2" >> "$INSTALL_CALLS"; }
install_overlay_apk() { printf 'OVERLAY %s\n' "$1" >> "$INSTALL_CALLS"; }
install_privapp_xml() { printf 'PRIVAPP_XML %s %s\n' "$1" "$2" >> "$INSTALL_CALLS"; }
install_launcher_perms() { printf 'LAUNCHER_PERMS %s\n' "$1" >> "$INSTALL_CALLS"; }
apps_privapp_allowlist() { printf 'ALLOWLIST %s|%s|%s\n' "$1" "$2" "$3" >> "$INSTALL_CALLS"; }
donor_hyperos_major() { echo "$DONOR_MAJOR|fake build.prop key=value"; }

log()  { :; }
ok()   { :; }
warn() { printf 'WARN %s\n' "$*"; }
die()  { echo "DIE $*" >&2; exit 1; }

# Need P_FS + WORK for default_apps_install (it calls install_* helpers that use P_FS)
P_FS="$work/default_fs"; mkdir -p "$P_FS/product" "$P_FS/product/etc/permissions" "$P_FS/work"
WORK="$work/default_work"; mkdir -p "$WORK"

# HyperOS 3 donor
DONOR_MAJOR=3
default_apps_install > "$work/os3.out" 2>&1 || true
check "OS3: MiuiHome installed to product/priv-app/MiuiHome" \
    grep -q "INSTALL launcher_hyperos3|com.miui.home|.*/prebuilts/default_apps/launcher/hyperos3/MiuiHome.apk|product/priv-app/MiuiHome" "$INSTALL_CALLS"
check "OS3: XiaomiEUExt installed" \
    grep -q "INSTALL xiaomi_eu_ext|eu.xiaomi.ext|.*/prebuilts/default_apps/launcher/hyperos3/XiaomiEUExt.apk|product/priv-app/XiaomiEuExt" "$INSTALL_CALLS"
check "OS3: KashiMiuiHomeOverlay copied to overlay" \
    grep -q "OVERLAY .*/prebuilts/default_apps/launcher/hyperos3/KashiMiuiHomeOverlay.apk" "$INSTALL_CALLS"
check "OS3: launcher perms XMLs installed" \
    grep -q 'LAUNCHER_PERMS' "$INSTALL_CALLS"

# HyperOS 4 donor
: > "$INSTALL_CALLS"
DONOR_MAJOR=4
default_apps_install > "$work/os4.out" 2>&1 || true
check "OS4: MiuiHome installed to product/priv-app/MiuiHome" \
    grep -q "INSTALL launcher_hyperos4|com.miui.home|.*/prebuilts/default_apps/launcher/hyperos4/MiuiHome.apk|product/priv-app/MiuiHome" "$INSTALL_CALLS"
check "OS4: HyperLauncherExt installed" \
    grep -q "INSTALL hyperlauncherext|com.miui.home.kashi.ext|.*/prebuilts/default_apps/launcher/hyperos4/HyperLauncherExt.apk|product/priv-app/HyperLauncherExt" "$INSTALL_CALLS"
check "OS4: KashiMiuiHomeOverlay copied to overlay" \
    grep -q "OVERLAY .*/prebuilts/default_apps/launcher/hyperos4/KashiMiuiHomeOverlay.apk" "$INSTALL_CALLS"

# All default apps installed regardless of HyperOS generation
: > "$INSTALL_CALLS"
DONOR_MAJOR=3
default_apps_install > "$work/all.out" 2>&1 || true
check "Security Center installed" \
    grep -q "INSTALL security_center|com.miui.securitycenter|.*/prebuilts/default_apps/security/MIUISecurityCenter.apk|product/priv-app/MIUISecurityCenter" "$INSTALL_CALLS"
check "Theme Manager installed" \
    grep -q "INSTALL theme_manager|com.android.thememanager|.*/prebuilts/default_apps/theme/MIUIThemeManager.apk|product/app/MIUIThemeManager" "$INSTALL_CALLS"
check "Theme Manager gets a privileged permission allowlist (android.uid.theme)" \
    grep -q "ALLOWLIST .*/prebuilts/default_apps/theme/MIUIThemeManager.apk|com.android.thememanager|product/app/MIUIThemeManager" "$INSTALL_CALLS"
check "InstallerX Revived installed" \
    grep -q "INSTALL package_installer_revived|com.rosan.installer.x.revived|.*/prebuilts/default_apps/package_installer/InstallerX-Revived.apk|product/priv-app/InstallerXRevived" "$INSTALL_CALLS"
check "GooglePackageInstaller installed" \
    grep -q "INSTALL package_installer_google|com.google.android.packageinstaller|.*/prebuilts/default_apps/package_installer/GooglePackageInstaller.apk|product/priv-app/GooglePackageInstaller" "$INSTALL_CALLS"
check "global Weather installed over the debloated CN folder" \
    grep -q "INSTALL weather|com.miui.weather2|https://github.com/yudharn/Builder/releases/download/5.10.270-Melt-Rebase-20260915_2014/Weather_G-18.0.1.6-R.apk|product/priv-app/Weather" "$INSTALL_CALLS"
check "AppVault installed" \
    grep -q "INSTALL appvault|com.miui.personalassistant|.*/prebuilts/default_apps/appvault/AppVault.apk|product/priv-app/MIUIPersonalAssistantPhoneOS2NoBeta" "$INSTALL_CALLS"
check "Screenshot (Kashi) installed" \
    grep -q "INSTALL screenshot|com.miui.screenshot|.*/prebuilts/default_apps/screenshot/MIUIScreenshot.apk|product/app/MIUIScreenshot" "$INSTALL_CALLS"
check "global Calendar installed over the donor CN package" \
    grep -qxF "INSTALL calendar|com.xiaomi.calendar|$CAL_URL|product/app/MiuiCalendarGlobal" "$INSTALL_CALLS"
check "donor com.android.calendar dropped after Calendar install" \
    grep -qxF "DROP com.android.calendar|replaced by global com.xiaomi.calendar" "$INSTALL_CALLS"
check "Screen Recorder installed" \
    grep -qxF "INSTALL screenrecorder|com.miui.screenrecorder|$SR_URL|product/data-app/MIUIScreenRecorder" "$INSTALL_CALLS"
check "Privapp XMLs installed for security/package installer/appvault" \
    grep -qc 'PRIVAPP_XML' "$INSTALL_CALLS"

# If the global Calendar cannot be installed, keep the donor CN calendar
: > "$INSTALL_CALLS"
FAIL_CALENDAR=1 DONOR_MAJOR=3 default_apps_install > "$work/calendar-fail.out" 2>&1 || true
unset FAIL_CALENDAR
check "failed Calendar install leaves com.android.calendar alone" \
    bash -c "! grep -q '^DROP ' '$INSTALL_CALLS'"
check "failed Calendar install warns" \
    grep -q 'Calendar could not be installed' "$work/calendar-fail.out"

# port.sh calls default_apps_install unconditionally
check "port.sh calls default_apps_install" \
    grep -qE '^[[:space:]]+default_apps_install[[:space:]]*#' "$repo/scripts/port.sh"

# ------------------------------------------------------------------ Lunaris Dolby (optional, default off)
log() { printf 'LOG %s\n' "$*"; }
: > "$INSTALL_CALLS"
lunaris_dolby_install > "$work/lunaris_off.out" 2>&1 || true
check "Lunaris Dolby off: nothing installed" \
    bash -c "! grep -q Lunaris '$INSTALL_CALLS'"
check "Lunaris Dolby off: logged disabled" \
    grep -q 'Lunaris Dolby: disabled' "$work/lunaris_off.out"

: > "$INSTALL_CALLS"
# shellcheck disable=SC2034  # consumed by the sourced lunaris_dolby_install()
LUNARIS_DOLBY=true
lunaris_dolby_install > "$work/lunaris_on.out" 2>&1 || true
check "Lunaris Dolby on: APK installed to product/priv-app" \
    grep -q "INSTALL lunaris_dolby|org.lunaris.dolby|.*/prebuilts/lunaris_dolby/LunarisDolby.apk|product/priv-app/LunarisDolby" "$INSTALL_CALLS"
check "Lunaris Dolby on: privapp allowlist installed" \
    grep -q "PRIVAPP_XML .*/prebuilts/lunaris_dolby/privapp-permissions-dolby.xml product" "$INSTALL_CALLS"
check "Lunaris Dolby on: hiddenapi whitelist installed" \
    grep -q "PRIVAPP_XML .*/prebuilts/lunaris_dolby/hiddenapi-whitelist-dolby.xml product" "$INSTALL_CALLS"

check "port.sh calls lunaris_dolby_install" \
    grep -qE '^[[:space:]]+lunaris_dolby_install[[:space:]]*#' "$repo/scripts/port.sh"
check "prebuilts: Lunaris Dolby APK present" test -s "$repo/prebuilts/lunaris_dolby/LunarisDolby.apk"

# prebuilts/default_apps tree contains all expected APKs
check "prebuilts: HyperOS 3 MiuiHome present" test -s "$repo/prebuilts/default_apps/launcher/hyperos3/MiuiHome.apk"
check "prebuilts: HyperOS 4 MiuiHome present" test -s "$repo/prebuilts/default_apps/launcher/hyperos4/MiuiHome.apk"
check "prebuilts: HyperLauncherExt present" test -s "$repo/prebuilts/default_apps/launcher/hyperos4/HyperLauncherExt.apk"
check "prebuilts: XiaomiEUExt present" test -s "$repo/prebuilts/default_apps/launcher/hyperos3/XiaomiEUExt.apk"
check "prebuilts: KashiMiuiHomeOverlay (OS3) present" test -s "$repo/prebuilts/default_apps/launcher/hyperos3/KashiMiuiHomeOverlay.apk"
check "prebuilts: KashiMiuiHomeOverlay (OS4) present" test -s "$repo/prebuilts/default_apps/launcher/hyperos4/KashiMiuiHomeOverlay.apk"
check "prebuilts: MIUISecurityCenter present" test -s "$repo/prebuilts/default_apps/security/MIUISecurityCenter.apk"
check "prebuilts: MIUIThemeManager present" test -s "$repo/prebuilts/default_apps/theme/MIUIThemeManager.apk"
check "prebuilts: InstallerX-Revived present" test -s "$repo/prebuilts/default_apps/package_installer/InstallerX-Revived.apk"
check "prebuilts: InstallerX-Revived is com.rosan.installer.x.revived" \
    test "$(python3 "$repo/scripts/apk_index.py" --apk "$repo/prebuilts/default_apps/package_installer/InstallerX-Revived.apk")" = "com.rosan.installer.x.revived"
check "prebuilts: GooglePackageInstaller present" test -s "$repo/prebuilts/default_apps/package_installer/GooglePackageInstaller.apk"
check "prebuilts: AppVault present" test -s "$repo/prebuilts/default_apps/appvault/AppVault.apk"
check "prebuilts: Kashi Screenshot APK present" test -s "$repo/prebuilts/default_apps/screenshot/MIUIScreenshot.apk"
check "prebuilts: Kashi Screenshot APK is valid and com.miui.screenshot" \
    test "$(python3 "$repo/scripts/apk_index.py" --apk "$repo/prebuilts/default_apps/screenshot/MIUIScreenshot.apk")" = "com.miui.screenshot"
check "prebuilts: obsolete XdConfig.smali removed" test ! -e "$repo/prebuilts/default_apps/DisableApkSignatureVerification/XdConfig.smali"

# apps_drop_package() removes every folder whose APK has the given package
# re-source the real function (the default_apps_install stub above replaced it)
unset -f apps_drop_package
eval "$(sed -n '/^apps_drop_package()/,/^}/p' "$repo/scripts/port_apps.sh")"
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
python3 - "$work/old_calendar.apk" <<'PY'
import struct, sys, zipfile

def spool(strings):
    data, offs = b"", []
    for s in strings:
        offs.append(len(data))
        b = s.encode()
        data += bytes([len(s), len(b)]) + b + b"\x00"
    hsize = 28
    total = hsize + 4 * len(strings) + len(data)
    head = struct.pack("<HHIIIIII", 0x0001, hsize, total, len(strings), 0, 0x100,
                       hsize + 4 * len(strings), 0)
    return head + struct.pack("<%dI" % len(strings), *offs) + data

strings = ["manifest", "package", "com.android.calendar"]
pool = spool(strings)
attr = struct.pack("<IIIHBBI", 0xffffffff, 1, 2, 8, 0, 3, 2)
ext = struct.pack("<IIHHHHHH", 0xffffffff, 0, 20, 20, 1, 0, 0, 0)
node = struct.pack("<II", 1, 0)
elem = struct.pack("<HHI", 0x0102, 16, 8 + len(node) + len(ext) + len(attr)) + node + ext + attr
manifest = struct.pack("<HHI", 0x0003, 8, 8 + len(pool) + len(elem)) + pool + elem
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("AndroidManifest.xml", manifest)
PY
DROP_FS="$work/drop_fs"
mkdir -p "$DROP_FS/product/data-app/MIUICalendar" "$DROP_FS/product/app/KeepCalendar"
cp "$work/old_calendar.apk" "$DROP_FS/product/data-app/MIUICalendar/MIUICalendar.apk"
P_FS="$DROP_FS"
WORK="$work/drop_work"; mkdir -p "$WORK/apps"
apps_drop_package com.android.calendar "test replacement" > "$work/drop.out" 2>&1
check "apps_drop_package removes the matching package folder" \
    test ! -e "$DROP_FS/product/data-app/MIUICalendar"
check "apps_drop_package leaves unrelated folders alone" \
    test -d "$DROP_FS/product/app/KeepCalendar"
check "apps_drop_package logs the removal" \
    grep -q 'Apps: com.android.calendar -> product/data-app/MIUICalendar removed' "$work/drop.out"

# prebuilts: permission XMLs present
check "prebuilts: launcher perms XML (OS3)" test -s "$repo/prebuilts/default_apps/launcher/hyperos3/privapp-permissions-com.miui.home-kashi.xml"
check "prebuilts: launcher perms XML (OS4 mod)" test -s "$repo/prebuilts/default_apps/launcher/hyperos4/privapp-permissions-com.miui.home-mod.xml"
check "prebuilts: launcher perms XML (OS4 ext)" test -s "$repo/prebuilts/default_apps/launcher/hyperos4/privapp-permissions-com.miui.home.kashi.ext.xml"
check "prebuilts: security privapp allowlist" test -s "$repo/prebuilts/default_apps/security/privapp_whitelist_com.miui.securitycenter.xml"
check "prebuilts: appvault privapp allowlist" test -s "$repo/prebuilts/default_apps/appvault/privapp_whitelist_com.miui.personalassistant.xml"

exit "$fail"
