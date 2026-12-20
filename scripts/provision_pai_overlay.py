#!/usr/bin/env python3
"""
provision_pai_overlay.py - build the ProvisionPaiFix static RRO.

Android SetupWizard loads its real wizard scripts from com.android.provision
(Provision.apk, res/raw/wizard_script_*.xml), not from its own APK. Two actions in
those scripts trigger Play Store's Play Setup final hold (PlaySetupServiceV2
runFinalHold -> VpaService), which then installs the Play Auto Install (PAI/VPA)
preload apps (Files, Google Pay, Find My Device, ...) without asking the user:

  finish_restore          (ACTION_FINISH_RESTORE -> GoogleRestore finish -> runFinalHold)
  final_hold              (SetupWizard FinalHoldFragment -> runFinalHold)
  usb_migration_final_hold
  final_hold_before_work_setup

This helper takes the five scripts that carry those actions from the donor
Provision.apk, drops only the wizard:uri attribute from those WizardAction tags
(the action becomes a no-op / falls through to its default result), and builds a
static RRO (package com.magicporter.paifix, target com.android.provision) with
aapt2 extracted from an apktool jar (or aapt2 in PATH + an Android framework).

Usage:
  provision_pai_overlay.py <Provision.apk> <work-dir> --out <apk> [--apktool-jar <jar>]

Output: the unsigned overlay APK at --out; the caller signs it (apk_sign) and
installs it into product/overlay. Exit code 2 means a tool is unavailable.
"""
import argparse
import glob
import os
import re
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

OVERLAY_PACKAGE = "com.magicporter.paifix"
OVERLAY_TARGET = "com.android.provision"

RAW_SCRIPTS = (
    "wizard_script_quick_start_restore_flow",
    "wizard_script_post_account_flow",
    "wizard_script_no_account_flow",
    "wizard_script_finish_cloud_restore_flow",
    "wizard_script_user_account_flow",
)

DROP_URI_IDS = {
    "finish_restore",
    "final_hold",
    "usb_migration_final_hold",
    "final_hold_before_work_setup",
}

MANIFEST = """<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="{package}" android:versionCode="1" android:versionName="1.0">
  <uses-sdk android:minSdkVersion="29" android:targetSdkVersion="37" />
  <application android:hasCode="false" />
  <overlay android:targetPackage="{target}" android:isStatic="true" android:priority="100" />
</manifest>
"""

# Comments may contain commented-out <WizardAction> tags: leave them untouched.
COMMENT_OR_ACTION = re.compile(r"<!--.*?-->|<WizardAction\b[^>]*>", re.S)
ACTION_ID = re.compile(r'\bid="([^"]+)"')
URI_ATTR = re.compile(r'\s+wizard:uri="[^"]*"')


def patch_script(text):
    """Drop wizard:uri from the target WizardAction tags; return (xml, changed)."""
    changed = 0

    def repl(match):
        nonlocal changed
        tag = match.group(0)
        if tag.startswith("<!--"):
            return tag
        found = ACTION_ID.search(tag)
        if not found or found.group(1) not in DROP_URI_IDS:
            return tag
        new, n = URI_ATTR.subn("", tag)
        changed += n
        return new

    return COMMENT_OR_ACTION.sub(repl, text), changed


def extract_scripts(provision_apk, work_dir):
    """Extract and patch the raw wizard scripts; return (files, changed)."""
    raw_dir = work_dir / "res" / "raw"
    raw_dir.mkdir(parents=True, exist_ok=True)
    files = 0
    changed = 0
    try:
        with zipfile.ZipFile(provision_apk) as zf:
            names = set(zf.namelist())
            for name in RAW_SCRIPTS:
                entry = "res/raw/%s.xml" % name
                if entry not in names:
                    print("warning: %s has no %s, skipped" % (provision_apk, entry), file=sys.stderr)
                    continue
                text = zf.read(entry).decode("utf-8")
                patched, n = patch_script(text)
                with open(raw_dir / (name + ".xml"), "w", encoding="utf-8", newline="") as fh:
                    fh.write(patched)
                files += 1
                changed += n
    except (OSError, zipfile.BadZipFile) as exc:
        print("error: cannot read %s: %s" % (provision_apk, exc), file=sys.stderr)
        return 0, 0
    return files, changed


def find_android_jar():
    roots = [
        os.environ.get("ANDROID_HOME"),
        os.environ.get("ANDROID_SDK_ROOT"),
        os.path.expanduser("~/Android/Sdk"),
        "/usr/lib/android-sdk",
        "/opt/android-sdk",
    ]
    best = None
    best_api = -1
    for root in roots:
        if not root:
            continue
        for path in glob.glob(os.path.join(root, "platforms", "android-*", "android.jar")):
            m = re.search(r"android-(\d+)[/\\]android\.jar$", path)
            if m and int(m.group(1)) > best_api:
                best = path
                best_api = int(m.group(1))
    if best:
        return Path(best)
    cache = Path.home() / ".local" / "share" / "apktool" / "framework" / "1.apk"
    if cache.is_file():
        return cache
    return None


def setup_tools(work_dir, apktool_jar):
    """Return (aapt2, framework) paths, extracting them from apktool.jar when given."""
    aapt2 = None
    framework = None
    if apktool_jar:
        try:
            with zipfile.ZipFile(apktool_jar) as zf:
                names = set(zf.namelist())
                if "prebuilt/linux/aapt2" in names:
                    aapt2 = work_dir / "aapt2"
                    aapt2.write_bytes(zf.read("prebuilt/linux/aapt2"))
                    aapt2.chmod(0o755)
                # apktool 3.x: prebuilt/android-framework.jar; apktool 2.x: brut/androlib/android-framework.jar
                for entry in ("prebuilt/android-framework.jar", "brut/androlib/android-framework.jar"):
                    if entry in names:
                        framework = work_dir / "android-framework.jar"
                        framework.write_bytes(zf.read(entry))
                        break
        except (OSError, zipfile.BadZipFile) as exc:
            print("error: cannot read apktool.jar %s: %s" % (apktool_jar, exc), file=sys.stderr)
    if aapt2 is None:
        found = shutil.which("aapt2")
        if found:
            aapt2 = Path(found)
    if framework is None:
        framework = find_android_jar()
    return aapt2, framework


def run(cmd, cwd=None):
    try:
        res = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    except OSError as exc:
        print("error: %s: %s" % (cmd[0], exc), file=sys.stderr)
        return False
    if res.returncode != 0:
        print("error: %s failed (exit %d)" % (" ".join(cmd), res.returncode), file=sys.stderr)
        for stream in (res.stdout, res.stderr):
            if stream:
                print(stream.rstrip(), file=sys.stderr)
        return False
    return True


def main():
    parser = argparse.ArgumentParser(description="Build the ProvisionPaiFix static RRO")
    parser.add_argument("provision_apk")
    parser.add_argument("work_dir")
    parser.add_argument("--out", required=True, help="output overlay APK (unsigned)")
    parser.add_argument("--apktool-jar", help="apktool.jar to extract aapt2/framework from")
    args = parser.parse_args()

    work_dir = Path(args.work_dir).resolve()
    out_apk = Path(args.out).resolve()
    work_dir.mkdir(parents=True, exist_ok=True)
    out_apk.parent.mkdir(parents=True, exist_ok=True)

    files, changed = extract_scripts(args.provision_apk, work_dir)
    if files == 0:
        print("error: no wizard_script_*.xml raw resources found in %s" % args.provision_apk, file=sys.stderr)
        return 1
    if changed == 0:
        print("error: no wizard:uri action to drop in the Provision scripts", file=sys.stderr)
        return 1

    manifest = work_dir / "AndroidManifest.xml"
    manifest.write_text(MANIFEST.format(package=OVERLAY_PACKAGE, target=OVERLAY_TARGET),
                        encoding="utf-8", newline="")

    aapt2, framework = setup_tools(work_dir, args.apktool_jar)
    if aapt2 is None:
        print("error: aapt2 not available (no apktool.jar with prebuilt/linux/aapt2, no aapt2 in PATH)",
              file=sys.stderr)
        return 2
    if framework is None:
        print("error: Android framework resources not available (no android-framework.jar in apktool.jar, "
              "no android.jar in ANDROID_HOME/ANDROID_SDK_ROOT)", file=sys.stderr)
        return 2

    compiled = work_dir / "compiled.zip"
    if not run([str(aapt2), "compile", "--dir", "res", "-o", "compiled.zip"], cwd=work_dir):
        return 1
    if not run([str(aapt2), "link", "-o", str(out_apk), "--manifest", "AndroidManifest.xml",
                "-I", str(framework), "--auto-add-overlay", "--no-resource-removal", str(compiled)],
               cwd=work_dir):
        return 1

    print("dropped %d wizard:uri action(s) in %d raw script(s)" % (changed, files))
    return 0


if __name__ == "__main__":
    sys.exit(main())
