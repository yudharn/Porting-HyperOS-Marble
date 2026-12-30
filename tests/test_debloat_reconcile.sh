#!/usr/bin/env bash
# Regression test for the debloat keep/remove reconciliation.
#
# Features that still rely on system packages must not be removed by the
# default debloat list: Switch Access, MIUIAccessibility, Gallery + Global
# Calendar, Mi Account, IR Remote, Play Store, and the apps main keeps (Gemini,
# Maps, Photos, Gmail, YouTube, YouTube Music). TalkBack, Mi Share, Joyose,
# Google TV, Mi Home, BSGameCenter, TinyGame, MiRadio and Wallpaper Carousel
# (MIGalleryLockscreen) were explicitly requested for removal, so they must be
# gone even though older lists kept them. The donor NFC apps are removed and the
# base NQNfcNci app replaces them (covered by tests/test_nfc_from_base.sh). The
# old donor AppVault folder is removed before the bundled patched AppVault is
# installed by default_apps_install (covered by tests/test_default_apps.sh).
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }
absent() { ! grep -qxF "$1" "$2"; }

log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die()  { printf 'DIE %s\n' "$*"; exit 1; }

eval "$(sed -n '/^PROTECTED_PACKAGES=/,/^$/p;/^PROTECTED_APPS=/,/^$/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^debloat_tokens()/,/^}/p;/^debloat_keep()/,/^}/p;/^is_kept()/,/^}/p;/^debloat_packages()/,/^}/p' "$repo/scripts/port.sh")"

# shellcheck disable=SC2034  # used by the eval'd port.sh functions
DEBLOAT_PACKAGES_FILE="$repo/debloat_packages.txt"
# shellcheck disable=SC2034
DEBLOAT=""
# shellcheck disable=SC2034
SCRIPT_DIR="$repo/scripts"
# shellcheck disable=SC2034
DEBLOAT_KEEP=$(debloat_keep)
debloat_tokens | grep -v '^!' | sort -u > "$work/remove_tokens"
debloat_tokens | grep '^!' | sort -u > "$work/keep_tokens"

# --- token-level checks: requested removals present, keep entries present
for pkg in com.google.android.videos com.xiaomi.smarthome com.google.android.marvin.talkback \
           com.miui.mishare.connectivity MiShare com.xiaomi.joyose XMNfcNci Nfc_st \
           BSGameCenter TinyGame MiRadio MIGalleryLockscreen; do
    check "removed by request: $pkg" grep -qxF "$pkg" "$work/remove_tokens"
done
check "Wallpaper Carousel typo MiGalleryLockscreen is not present" absent MiGalleryLockscreen "$work/remove_tokens"
for keep in com.google.android.accessibility.switchaccess \
            SwitchAccess com.miui.gallery \
            HyperGalleryPluginCn com.xiaomi.calendar MiuiCalendarGlobal \
            com.xiaomi.account XiaomiAccount \
            com.duokan.phone.remotecontroller MiRemote com.miui.accessibility \
            com.google.android.apps.bard com.google.android.apps.maps \
            com.google.android.apps.photos com.google.android.gm \
            com.google.android.youtube com.google.android.apps.youtube.music; do
    check "keep list: !$keep" grep -qxF "!$keep" "$work/keep_tokens"
done

# --- end-to-end debloat_packages() on a fake ROM tree
P_FS="$work/fs"
WORK="$work/work"; mkdir -p "$WORK"
python3 - "$P_FS" <<'PY'
import os, struct, sys, zipfile

def manifest(pkg):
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

    strings = ["manifest", "package", pkg]
    pool = spool(strings)
    attr = struct.pack("<IIIHBBI", 0xffffffff, 1, 2, 8, 0, 3, 2)
    ext = struct.pack("<IIHHHHHH", 0xffffffff, 0, 20, 20, 1, 0, 0, 0)
    node = struct.pack("<II", 1, 0)
    elem = struct.pack("<HHI", 0x0102, 16, 8 + len(node) + len(ext) + len(attr)) + node + ext + attr
    return struct.pack("<HHI", 0x0003, 8, 8 + len(pool) + len(elem)) + pool + elem

root = sys.argv[1]
apps = {
    "product/app/talkback/talkback.apk": "com.google.android.marvin.talkback",
    "product/app/SwitchAccess/SwitchAccess.apk": "com.google.android.accessibility.switchaccess",
    "product/app/MiShare/MiShare.apk": "com.miui.mishare.connectivity",
    "product/data-app/MIUIGallery/MIUIGallery.apk": "com.miui.gallery",
    "product/app/HyperGalleryPluginCn/HyperGalleryPluginCn.apk": "com.hyper.gallery.plugin",
    "product/app/MiuiCalendarGlobal/MiuiCalendarGlobal.apk": "com.xiaomi.calendar",
    "product/app/MiRemote/MiRemote.apk": "com.duokan.phone.remotecontroller",
    "product/priv-app/MIUIAccessibility/MIUIAccessibility.apk": "com.miui.accessibility",
    "product/priv-app/Phonesky/Phonesky.apk": "com.android.vending",
    "product/priv-app/PersonalAssistant/PersonalAssistant.apk": "com.miui.personalassistant",
    "product/app/Joyose/Joyose.apk": "com.xiaomi.joyose",
    "product/app/Videos/Videos.apk": "com.google.android.videos",
    "product/app/MiHome/MiHome.apk": "com.xiaomi.smarthome",
    "product/pangu/system/app/XMNfcNci/XMNfcNci.apk": "com.example.xmnfcnci",
    "product/pangu/system/app/Nfc_st/Nfc_st.apk": "com.example.nfcst",
    "product/data-app/MIUINotes/MIUINotes.apk": "com.miui.notes",
    "product/app/MiuiCompass/MiuiCompass.apk": "com.miui.compass",
    "product/data-app/BSGameCenter/BSGameCenter.apk": "com.xiaomi.gamecenter",
    "product/data-app/TinyGame/TinyGame.apk": "com.xiaomi.minigame",
    "product/data-app/MiRadio/MiRadio.apk": "com.miui.fm",
    "product/data-app/MIGalleryLockscreen/MIGalleryLockscreen.apk": "com.miui.android.fashiongallery",
    "product/priv-app/XiaomiAccount/XiaomiAccount.apk": "com.xiaomi.account",
}
for rel, pkg in apps.items():
    path = os.path.join(root, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("AndroidManifest.xml", manifest(pkg))
PY

debloat_packages > "$work/debloat.out" 2>&1
check "TalkBack removed by request" test ! -e "$P_FS/product/app/talkback/talkback.apk"
check "SwitchAccess APK kept" test -f "$P_FS/product/app/SwitchAccess/SwitchAccess.apk"
check "Mi Share removed by request" test ! -e "$P_FS/product/app/MiShare/MiShare.apk"
check "Gallery APK kept" test -f "$P_FS/product/data-app/MIUIGallery/MIUIGallery.apk"
check "Gallery plugin kept" test -f "$P_FS/product/app/HyperGalleryPluginCn/HyperGalleryPluginCn.apk"
check "Global Calendar kept" test -f "$P_FS/product/app/MiuiCalendarGlobal/MiuiCalendarGlobal.apk"
check "IR Remote kept" test -f "$P_FS/product/app/MiRemote/MiRemote.apk"
check "IR Remote folder token is not a removal" absent MiRemote "$work/remove_tokens"
check "MIUIAccessibility kept" test -f "$P_FS/product/priv-app/MIUIAccessibility/MIUIAccessibility.apk"
check "Play Store kept" test -f "$P_FS/product/priv-app/Phonesky/Phonesky.apk"
check "donor Joyose removed by request" test ! -e "$P_FS/product/app/Joyose/Joyose.apk"
check "Google TV removed by request" test ! -e "$P_FS/product/app/Videos/Videos.apk"
check "Mi Home removed by request" test ! -e "$P_FS/product/app/MiHome/MiHome.apk"
check "donor XMNfcNci NFC app removed" test ! -e "$P_FS/product/pangu/system/app/XMNfcNci"
check "donor Nfc_st NFC app removed" test ! -e "$P_FS/product/pangu/system/app/Nfc_st"
check "old donor AppVault removed before patched install" test ! -e "$P_FS/product/priv-app/PersonalAssistant"
check "unwanted Notes still debloated" test ! -e "$P_FS/product/data-app/MIUINotes"
check "unwanted Compass still debloated" test ! -e "$P_FS/product/app/MiuiCompass"
check "BSGameCenter removed" test ! -e "$P_FS/product/data-app/BSGameCenter"
check "TinyGame removed" test ! -e "$P_FS/product/data-app/TinyGame"
check "MiRadio removed" test ! -e "$P_FS/product/data-app/MiRadio"
check "MIGalleryLockscreen removed" test ! -e "$P_FS/product/data-app/MIGalleryLockscreen"
check "Mi Account kept" test -f "$P_FS/product/priv-app/XiaomiAccount/XiaomiAccount.apk"
check "debloat still reports removals" grep -q 'debloat:' "$work/debloat.out"

exit "$fail"
