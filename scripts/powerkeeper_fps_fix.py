#!/usr/bin/env python3
"""Remove PowerKeeper's FPS / refresh-rate limits from the ported ROM at build time.

Ports the PowerKeeper part of FPS Limitations Patcher v4.0
(@kashis_cringey_stuffs, released to the public domain) from a Magisk module
to a dex patch that runs on the build host:

  * DisplayFrameSetting.setScreenEffect* -> no-op (no refresh-rate caps from
    app lists, video/idle drops, Game Turbo or thermal caps)
  * DisplayDfpsHandler.onForegroundChanged -> no-op (no video dynamic refresh)
  * ThermalManager.getDisplayCtrlCode -> 0 (no display cap when hot)
  * PowerSaveModeHandler: /sys/powersave/limit_buf -> a node that does not
    exist, so the battery-saver CPU cap is skipped (other savings stay)
  * CloudUpdateReceiver: the *#*#76937#*#* info page works on every build
  * CloudUpdateHideMode.setTestFunc -> no-op (the exported cloud-test intent
    can no longer replace the policy URLs)

The patches match class file name + exact method signature (never line
numbers), so they work across PowerKeeper versions. A missing class or method
is reported and skipped; the APK is only rewritten when at least one patch
applied. The caller signs it again and drops stale odex/vdex.

Usage: powerkeeper_fps_fix.py --apk PowerKeeper.apk --baksmali baksmali.jar \
           --smali smali.jar [--api 34] --work DIR

Output (stdout): one line per applied patch, then "RESULT patched N",
"RESULT notfound ..." or "RESULT error ...".
"""
import argparse
import glob
import os
import re
import shutil
import subprocess
import sys
import zipfile

PKG_DIR = os.path.join("com", "miui", "powerkeeper")

VOID_BODY = """    .locals 0

    return-void"""
ZERO_BODY = """    .locals 1

    const/4 v0, 0x0

    return v0"""

# (class file under com/miui/powerkeeper, method signature, replacement body)
REMAKE = [
    ("statemachine/DisplayFrameSetting.smali",
     "setScreenEffect(Ljava/lang/String;II)V", VOID_BODY),
    ("statemachine/DisplayFrameSetting.smali",
     "setScreenEffectInternal(IILjava/lang/String;)V", VOID_BODY),
    ("statemachine/DisplayFrameSetting.smali",
     "setScreenEffect(II)V", VOID_BODY),
    ("statemachine/DisplayDfpsHandler.smali",
     "onForegroundChanged(Lmiui/process/ForegroundInfo;)V", VOID_BODY),
    ("feedbackcontrol/ThermalManager.smali",
     "getDisplayCtrlCode()I", ZERO_BODY),
    ("cloudcontrol/CloudUpdateHideMode.smali",
     "setTestFunc(Landroid/content/Context;Landroid/content/Intent;)V", VOID_BODY),
]

# (class file, text that must exist, replacement)
SUBST = [
    ("statemachine/PowerSaveModeHandler.smali",
     '"/sys/powersave/limit_buf"', '"/sys/powersave/kashi_limit_buf_off"'),
]

DEBUGGABLE_RE = re.compile(r"sget-boolean (v\d+), Lmiui/os/Build;->IS_DEBUGGABLE:Z")
DEBUGGABLE = [("cloudcontrol/CloudUpdateReceiver.smali", '"76937"')]


def remake_method(text, sig, body):
    """Replace the body of the method whose signature is sig (keep .method/.end method)."""
    out, lines, i, n = [], text.splitlines(), 0, 0
    while i < len(lines):
        line = lines[i]
        out.append(line)
        if line.startswith(".method ") and line.split()[-1] == sig:
            i += 1
            while i < len(lines) and not lines[i].startswith(".end method"):
                i += 1
            out.append(body)
            if i < len(lines):
                out.append(lines[i])
            n += 1
        i += 1
    new = "\n".join(out)
    if text.endswith("\n"):
        new += "\n"
    return new, n


def patch_text(text, rel):
    """Apply every patch that targets rel. Returns (text, [applied labels])."""
    applied = []
    for cls, sig, body in REMAKE:
        if cls != rel:
            continue
        text, n = remake_method(text, sig, body)
        if n:
            applied.append("%s %s" % (rel, sig))
    for cls, old, new in SUBST:
        if cls == rel and old in text:
            text = text.replace(old, new)
            applied.append("%s %s -> %s" % (rel, old, new))
    for cls, marker in DEBUGGABLE:
        if cls != rel or marker not in text:
            continue
        text, n = DEBUGGABLE_RE.subn(lambda m: "const/16 %s, 0x1" % m.group(1), text)
        if n:
            applied.append("%s IS_DEBUGGABLE -> 1" % rel)
    return text, applied


def find_class(root, rel):
    hits = glob.glob(os.path.join(root, "**", PKG_DIR, rel), recursive=True)
    return sorted(hits)[0] if hits else None


def patch_tree(roots):
    """Patch every PowerKeeper smali file under roots. Returns (applied, changed_dirs)."""
    applied, changed = [], set()
    for root in roots:
        for rel in sorted({c for c, _, _ in REMAKE} | {c for c, _, _ in SUBST}
                          | {c for c, _ in DEBUGGABLE}):
            path = find_class(root, rel)
            if not path:
                continue
            with open(path, encoding="utf-8", errors="replace") as f:
                text = f.read()
            new, hits = patch_text(text, rel)
            if hits and new != text:
                with open(path, "w", encoding="utf-8") as f:
                    f.write(new)
                applied += hits
                changed.add(root)
    return applied, changed


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    return r.returncode, (r.stdout + r.stderr).strip()


def rewrite_apk(apk, new_dexes, work):
    """Replace classes*.dex entries, drop the old v1 signature metadata."""
    tmp = os.path.join(work, "patched.apk")
    drop = re.compile(r"^META-INF/(?:MANIFEST\.MF|.*\.(?:SF|RSA|DSA|EC))$", re.I)
    with zipfile.ZipFile(apk) as zin, zipfile.ZipFile(tmp, "w") as zout:
        for info in zin.infolist():
            if drop.match(info.filename):
                continue
            data = new_dexes.get(info.filename)
            if data is None:
                data = zin.read(info.filename)
            zi = zipfile.ZipInfo(info.filename, date_time=info.date_time)
            zi.compress_type = info.compress_type
            zi.external_attr = info.external_attr
            zout.writestr(zi, data)
    shutil.move(tmp, apk)


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--apk", required=True)
    ap.add_argument("--baksmali", required=True)
    ap.add_argument("--smali", required=True)
    ap.add_argument("--api", default="34")
    ap.add_argument("--work", required=True)
    a = ap.parse_args()
    # smali/baksmali 3.0.5 only knows API <= 34; dex 039 is still read by ART.
    try:
        api = str(min(int(a.api), 34))
    except ValueError:
        api = "34"

    shutil.rmtree(a.work, ignore_errors=True)
    os.makedirs(a.work)
    with zipfile.ZipFile(a.apk) as z:
        dexes = sorted(n for n in z.namelist() if re.fullmatch(r"classes\d*\.dex", n))
        if not dexes:
            print("RESULT error apk without classes*.dex")
            return 0

    roots = []
    for name in dexes:
        with zipfile.ZipFile(a.apk) as z:
            data = z.read(name)
        path = os.path.join(a.work, name)
        with open(path, "wb") as f:
            f.write(data)
        out = path[:-4]
        rc, msg = run(["java", "-jar", a.baksmali, "d", "--api", api, path, "-o", out])
        if rc != 0:
            print("RESULT error baksmali %s failed: %s" % (name, msg.splitlines()[-1] if msg else rc))
            return 0
        roots.append(out)

    applied, changed = patch_tree(roots)
    for line in applied:
        print("APPLY " + line)
    if not applied:
        print("RESULT notfound no PowerKeeper patch matched")
        return 0

    new_dexes = {}
    for name in dexes:
        root = os.path.join(a.work, name[:-4])
        if root not in changed:
            continue
        out = os.path.join(a.work, "new_" + name)
        rc, msg = run(["java", "-jar", a.smali, "a", "--api", api, root, "-o", out])
        if rc != 0:
            print("RESULT error smali %s failed: %s" % (name, msg.splitlines()[-1] if msg else rc))
            return 0
        with open(out, "rb") as f:
            new_dexes[name] = f.read()

    rewrite_apk(a.apk, new_dexes, a.work)
    print("RESULT patched %d" % len(applied))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
