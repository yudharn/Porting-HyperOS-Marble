#!/usr/bin/env bash
# Regression test for the build-time PowerKeeper FPS patch:
# scripts/powerkeeper_fps_fix.py ports the PowerKeeper part of FPS Limitations
# Patcher v4.0 (@kashis_cringey_stuffs) to a dex patch. Without java/baksmali
# here, this tests the smali transformation logic directly: method bodies are
# remade by exact signature, string/debuggable edits apply only to the target
# class, missing classes are skipped and a second run changes nothing.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

python3 - "$repo" "$work" <<'PY'
import os, sys
repo, work = sys.argv[1], sys.argv[2]
sys.path.insert(0, os.path.join(repo, "scripts"))
import powerkeeper_fps_fix as m

# every patch of the reference module is ported (6 methods + 1 path + 1 debuggable)
assert len(m.REMAKE) == 6, m.REMAKE
assert len(m.SUBST) == 1, m.SUBST
assert len(m.DEBUGGABLE) == 1, m.DEBUGGABLE

root = os.path.join(work, "dex")
pkg = os.path.join(root, "com", "miui", "powerkeeper")

def write(rel, text):
    path = os.path.join(pkg, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)
    return path

def method(sig, body):
    return ".method public %s\n%s\n.end method\n\n" % (sig, body)

write("statemachine/DisplayFrameSetting.smali",
      method("setScreenEffect(Ljava/lang/String;II)V", "    .locals 2\n\n    invoke-virtual {p0}, Lx;->y()V\n\n    return-void") +
      method("setScreenEffectInternal(IILjava/lang/String;)V", "    .locals 1\n\n    return-void") +
      method("setScreenEffect(II)V", "    .locals 1\n\n    return-void") +
      method("otherMethod()V", "    .locals 1\n\n    const/4 v0, 0x7\n\n    return-void"))
write("statemachine/DisplayDfpsHandler.smali",
      method("onForegroundChanged(Lmiui/process/ForegroundInfo;)V", "    .locals 1\n\n    return-void"))
write("feedbackcontrol/ThermalManager.smali",
      method("getDisplayCtrlCode()I", "    .locals 1\n\n    const/4 v0, 0x3\n\n    return v0"))
write("statemachine/PowerSaveModeHandler.smali",
      'const-string v0, "/sys/powersave/limit_buf"\n')
write("cloudcontrol/CloudUpdateReceiver.smali",
      'const-string v0, "76937"\n\nsget-boolean v2, Lmiui/os/Build;->IS_DEBUGGABLE:Z\n')
write("cloudcontrol/CloudUpdateHideMode.smali",
      method("setTestFunc(Landroid/content/Context;Landroid/content/Intent;)V", "    .locals 2\n\n    invoke-virtual {p1}, Landroid/content/Context;->startActivity()V\n\n    return-void"))

applied, changed = m.patch_tree([root])
assert len(applied) == 8, applied
assert changed == {root}, changed
text = open(os.path.join(pkg, "statemachine/DisplayFrameSetting.smali")).read()
assert "setScreenEffect(Ljava/lang/String;II)V" in text
assert ".method public setScreenEffect(Ljava/lang/String;II)V" in text
assert "invoke-virtual {p0}, Lx;->y()V" not in text
assert text.count("return-void") >= 4
assert "const/4 v0, 0x7" in text  # unrelated method untouched
thermal = open(os.path.join(pkg, "feedbackcontrol/ThermalManager.smali")).read()
assert "const/4 v0, 0x0" in thermal and "const/4 v0, 0x3" not in thermal
save = open(os.path.join(pkg, "statemachine/PowerSaveModeHandler.smali")).read()
assert "kashi_limit_buf_off" in save and '"/sys/powersave/limit_buf"' not in save
recv = open(os.path.join(pkg, "cloudcontrol/CloudUpdateReceiver.smali")).read()
assert "const/16 v2, 0x1" in recv and "IS_DEBUGGABLE" not in recv
hide = open(os.path.join(pkg, "cloudcontrol/CloudUpdateHideMode.smali")).read()
assert "startActivity" not in hide and "return-void" in hide

# second run: nothing left to change
applied2, changed2 = m.patch_tree([root])
assert applied2 == [] and changed2 == set(), (applied2, changed2)

# a debug prop without the magic marker is not touched
marker = os.path.join(pkg, "cloudcontrol/CloudUpdateReceiver.smali")
open(marker, "w").write('sget-boolean v1, Lmiui/os/Build;->IS_DEBUGGABLE:Z\n')
applied3, changed3 = m.patch_tree([root])
assert "IS_DEBUGGABLE" in open(marker).read(), "patched without the 76937 marker"

# a PowerKeeper without the expected version is skipped, not failed
empty = os.path.join(work, "empty")
os.makedirs(os.path.join(empty, "com", "miui", "powerkeeper"))
applied4, changed4 = m.patch_tree([empty])
assert applied4 == [] and changed4 == set()
print("ok: smali patch logic (8 specs, idempotent, marker-gated, missing version skipped)")
PY
check "pure patch logic" true

# wiring and documentation
check "port.sh has the POWERKEEPER_FPS_FIX switch" grep -q '^POWERKEEPER_FPS_FIX=' "$repo/scripts/port_extras.sh"
check "port.sh runs powerkeeper_fps_fix in main" grep -qE '^[[:space:]]+powerkeeper_fps_fix' "$repo/scripts/port.sh"
check "README lists the helper" grep -q 'scripts/powerkeeper_fps_fix.py' "$repo/README.md"
check "README lists the test" grep -q 'tests/test_powerkeeper_fps.sh' "$repo/README.md"

exit "$fail"
