#!/usr/bin/env bash
# Regression test for the default-installed apps: Morphe Gboard, YouTube and
# YouTube Music. They are installed by default with no workflow input/toggle.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

GBOARD_URL="https://github.com/yudharn/YouTube-Patched/releases/download/morphe-v2.7.0-dev.4-yt-21.49.128-ytm-9.50.51-gb-18.8.3.1022711984-p5.1.0/Gboard-18.8.3.1022711984-Morphe-5.1.0-ROOT.apk"
YT_URL="https://github.com/yudharn/YouTube-Patched/releases/download/morphe-v2.7.0-dev.4-yt-21.49.128-ytm-9.50.51-gb-18.8.3.1022711984-p5.1.0/YouTube-21.49.128-Morphe-2.7.0-dev.4-ROOT.apk"
YTM_URL="https://github.com/yudharn/YouTube-Patched/releases/download/morphe-v2.7.0-dev.4-yt-21.49.128-ytm-9.50.51-gb-18.8.3.1022711984-p5.1.0/YouTube-Music-9.50.51-Morphe-2.7.0-dev.4-NONROOT.apk"

# defaults without any env override
unset YOUTUBE_APK YOUTUBE_MUSIC_APK GALLERY_APK MEDIAEDITOR_APK CAMERA_APK APPS_FROM_URL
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
check "Camera URL still checked" grep -q '^CHECK CAMERA_APK ' "$work/urls.out"
check "empty Gallery/MediaEditor URLs not checked" \
    bash -c "! grep -qE 'CHECK (GALLERY|MEDIAEDITOR)_APK' '$work/urls.out'"

# Orchestration: all three defaults installed without options
WORK="$work/apps_work"
apps_install() { printf 'INSTALL %s|%s|%s|%s\n' "$1" "$2" "$3" "$4"; }
apps_from_url > "$work/apps.out"
check "YouTube installed by default" \
    grep -qxF "INSTALL youtube|com.google.android.youtube|$YT_URL|product/app/YouTube" "$work/apps.out"
check "YouTube Music installed by default" \
    grep -qxF "INSTALL youtube_music|app.morphe.android.apps.youtube.music|$YTM_URL|product/app/YouTubeMusic" "$work/apps.out"
check "camera still installed" grep -q '^INSTALL camera|com.android.camera|' "$work/apps.out"
check "gallery/mediaeditor skipped when empty" \
    bash -c "! grep -qE '^INSTALL (gallery|mediaeditor)\\|' '$work/apps.out'"
APPS_FROM_URL=false apps_from_url > "$work/apps-off.out"
check "APPS_FROM_URL=false disables URL installs" \
    bash -c "! grep -q '^INSTALL ' '$work/apps-off.out'"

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
print("ok: no Gboard/YouTube workflow options, %d inputs" % len(names))
PY
check "workflow has no app options and stays under input cap" true

exit "$fail"
