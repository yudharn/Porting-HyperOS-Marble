#!/usr/bin/env bash
# Regression test for scripts/framework_sigpatch.py: the build-time APK signature
# bypass patcher (replaces the old bundled CorePatch APK). Tests the smali
# transformation logic directly (without Java/baksmali) by importing the Python
# module and checking that each patch operation rewrites smali method bodies as
# expected from DisableApkSignatureVerification@kashis_cringey_stuffs.zip.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

python3 - "$repo" "$work" <<'PY'
import sys, os, importlib.util
repo = sys.argv[1]
work = sys.argv[2]
spec = importlib.util.spec_from_file_location("framework_sigpatch",
    os.path.join(repo, "scripts", "framework_sigpatch.py"))
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

# A synthetic StrictJarVerifier.smali with verifyMessageDigest returning false
sjv = os.path.join(work, "StrictJarVerifier.smali")
with open(sjv, "w") as f:
    f.write('''.class public LStrictJarVerifier;
.super Ljava/lang/Object;

.method public constructor <init>()V
    .locals 0
    invoke-direct {p0}, Ljava/lang/Object;-><init>()V
    return-void
.end method

.method public verifyMessageDigest([B[B)Z
    .locals 2
    invoke-static {p1, p2}, Ljava/security/MessageDigest;->isEqual([B[B)Z
    move-result v0
    return v0
.end method
''')

# Patch: remake verifyMessageDigest -> always true
changed = mod.patch_smali_file(sjv, [
    ("verifyMessageDigest([B[B)Z", "remake", [mod.SIG_REMAKE_TRUE]),
])
with open(sjv) as f:
    patched = f.read()
assert changed, "verifyMessageDigest should be changed"
assert "Landroid/os/XdConfig;->RETURN_TRUE()Z" in patched, "XdConfig.RETURN_TRUE should be injected"
assert "return v0" in patched
assert patched.count(".end method") == 2

# A synthetic ApkSignatureSchemeV2Verifier.smali with verifySigner
v2 = os.path.join(work, "ApkSignatureSchemeV2Verifier.smali")
with open(v2, "w") as f:
    f.write('''.class public LApkSignatureSchemeV2Verifier;
.super Ljava/lang/Object;

.method public verifySigner(Ljava/security/PublicKey;)Z
    .locals 3
    invoke-virtual {p1, p2}, Ljava/security/MessageDigest;->isEqual([B[B)Z
    move-result v0
    return v0
.end method
''')

# Patch: before-line S1, insert invoke-static XdConfig.RETURN_TRUE (never between
# an invoke and its move-result: ART rejects that, issue #10)
changed = mod.patch_smali_file(v2, [
    ("verifySigner(Ljava/security/PublicKey;)Z", "before-line",
     ["Ljava/security/MessageDigest;->isEqual([B[B)Z",
      "    invoke-static {}, Landroid/os/XdConfig;->RETURN_TRUE()Z"]),
])
with open(v2) as f:
    patched = f.read()
assert changed, "verifySigner should be changed"
lines = patched.splitlines()
iseq_idx = [i for i, l in enumerate(lines) if "isEqual" in l][0]
assert "RETURN_TRUE" in lines[iseq_idx - 1], "RETURN_TRUE should precede the isEqual line"
assert "move-result" not in lines[iseq_idx - 1], "no instruction between invoke and move-result"
assert lines[iseq_idx + 1].strip().startswith("move-result"), lines[iseq_idx + 1]

# before-line test: insert const/4 before iput-boolean
sjf = os.path.join(work, "StrictJarFile.smali")
with open(sjf, "w") as f:
    f.write('''.class public LStrictJarFile;
.super Ljava/lang/Object;

.method public <init>(Ljava/lang/String;Ljava/io/FileDescriptor;ZZ)V
    .locals 4
    invoke-direct {p0}, Ljava/lang/Object;-><init>()V
    iput-boolean p4, p0, Ljava/util/jar/StrictJarFile;->signatureSchemeRollbackProtectionsEnforced:Z
    return-void
.end method
''')
changed = mod.patch_smali_file(sjf, [
    ("<init>(Ljava/lang/String;Ljava/io/FileDescriptor;ZZ)V", "before-line",
     ["iput-boolean p4, p0, Ljava/util/jar/StrictJarFile;->signatureSchemeRollbackProtectionsEnforced:Z",
      "const/4 p4, 0x0"]),
])
with open(sjf) as f:
    patched = f.read()
assert changed, "StrictJarFile.<init> should be changed"
lines = patched.splitlines()
iput_idx = [i for i, l in enumerate(lines) if "iput-boolean" in l][0]
assert "const/4 p4, 0x0" in lines[iput_idx - 1], "const/4 should precede iput-boolean"

# No-op test: method not present -> no change
nom = os.path.join(work, "NoSuch.smali")
with open(nom, "w") as f:
    f.write('''.class public LNoSuch;
.super Ljava/lang/Object;
.method public doesNotExist()V
    return-void
.end method
''')
changed = mod.patch_smali_file(nom, [
    ("verifyMessageDigest([B[B)Z", "remake", [mod.SIG_REMAKE_TRUE]),
])
assert not changed, "non-matching method should not change the file"
with open(nom) as f:
    assert "doesNotExist" in f.read()

# Partial method names match every overload (the module specs use bare names)
assert mod._method_matches("canBeUpdate", "canBeUpdate(Ljava/lang/String;)V")
assert mod._method_matches("verifySigner", "verifySigner(Ljava/security/PublicKey;)Z")
assert mod._method_matches("verifyMessageDigest([B[B)Z", "verifyMessageDigest([B[B)Z")
assert not mod._method_matches("canBeUpdate", "canBeUpdated(Ljava/lang/String;)V"), "prefix must not match another method"

# The remake body adapts to the declared return type (a donor jar can declare
# the same method with another return type; smali rejects return-void there)
assert "return-void" in mod.remake_body("canBeUpdate(Ljava/lang/String;)V", mod.SIG_REMAKE_VOID)
assert "RETURN_TRUE" in mod.remake_body("canBeUpdate(Ljava/lang/String;)Z", mod.SIG_REMAKE_TRUE)
assert "RETURN_FALSE" in mod.remake_body("canBeUpdate(Ljava/lang/String;)Z", mod.SIG_REMAKE_FALSE)
assert "return-object" in mod.remake_body("foo()Ljava/lang/String;", mod.SIG_REMAKE_VOID)
assert "const/4 v0, 0x1" in mod.remake_body("foo()I", mod.SIG_REMAKE_TRUE)

# replace-line op (vibrator mode: point the IVibrator lookup at the Xiaomi instance)
vm = os.path.join(work, "VintfHalVibratorManager.smali")
with open(vm, "w") as f:
    f.write('''.class public LVintfHalVibratorManager;
.super Ljava/lang/Object;

.method static createHalVibratorManager()V
    .locals 1
    const-string v1, "/default"
    return-void
.end method
''')
changed = mod.patch_smali_file(vm, [
    ("createHalVibratorManager", "replace-line",
     ['const-string v1, "/default"', 'const-string v1, "/vibratorfeature"']),
])
with open(vm) as f:
    text = f.read()
assert changed and 'const-string v1, "/vibratorfeature"' in text
assert 'const-string v1, "/default"' not in text

# vibrator specs: capability mask inserted before int-to-long
dv = os.path.join(work, "VintfHalVibrator$DefaultHalVibrator.smali")
with open(dv, "w") as f:
    f.write('''.class public LVintfHalVibrator$DefaultHalVibrator;
.super Ljava/lang/Object;

.method private loadVibratorInfo(I)V
    .locals 3
    move-result v1
    int-to-long v2, v1
    return-void
.end method
''')
changed = mod.patch_smali_file(dv, [
    ("loadVibratorInfo", "before-line", ["int-to-long v2, v1", "and-int/lit8 v1, v1, -0x4"]),
])
with open(dv) as f:
    lines = f.read().splitlines()
assert changed
i = lines.index("    int-to-long v2, v1")
assert lines[i - 1] == "    and-int/lit8 v1, v1, -0x4", lines[i - 1]

# StrictJarFile: the const/4 must come AFTER move-result-object, never between
# the invoke and its move-result (ART VerifyError in zygote -> bootloop, #10)
sjf2 = os.path.join(work, "StrictJarFile2.smali")
with open(sjf2, "w") as f:
    f.write('''.class public LStrictJarFile;
.super Ljava/lang/Object;

.method public <init>(Ljava/lang/String;Ljava/io/FileDescriptor;ZZ)V
    .locals 7
    invoke-virtual {p1, p2}, Ljava/util/jar/StrictJarFile;->findEntry(Ljava/lang/String;)Ljava/util/zip/ZipEntry;
    move-result-object v6
    return-void
.end method
''')
changed = mod.patch_smali_file(sjf2, [
    ("<init>(Ljava/lang/String;Ljava/io/FileDescriptor;ZZ)V", "after-line",
     ["move-result-object v6", "const/4 v6, 0x1"]),
])
with open(sjf2) as f:
    lines = [l.strip() for l in f.read().splitlines()]
assert changed
mi = lines.index("move-result-object v6")
assert lines[mi + 1] == "const/4 v6, 0x1", lines[mi:mi + 2]
assert not lines[mi - 1].startswith("const/4"), "const/4 must not sit between invoke and move-result"

# vibrator mode is separate so a missing class cannot disable the services patch
assert "vibrator" in mod.MODE_SPECS and "services" in mod.MODE_SPECS
assert mod.MODE_SPECS["vibrator"] is not mod.MODE_SPECS["services"]

# before-last op (thermal mode: insert above the LAST return-void only)
ar = os.path.join(work, "ActivityRecord.smali")
with open(ar, "w") as f:
    f.write('''.class public LActivityRecord;
.super Ljava/lang/Object;

.method setState()V
    .locals 2
    return-void
    nop
    return-void
.end method
''')
changed = mod.patch_smali_file(ar, [
    ("setState", "before-last", ["return-void", "    inserted_thermal"]),
])
with open(ar) as f:
    lines = f.read().splitlines()
assert changed
idx = [i for i, l in enumerate(lines) if l.strip() == "return-void"]
assert lines[idx[-1] - 1].strip() == "inserted_thermal", lines[idx[-1] - 1]
assert lines[idx[0] - 1].strip() != "inserted_thermal", "must only insert before the last return-void"

# thermal mode injects a whole smali tree into the first dex
inj = os.path.join(work, "inj")
os.makedirs(os.path.join(inj, "com", "thermalzk"))
with open(os.path.join(inj, "com", "thermalzk", "ThermalManager.smali"), "w") as f:
    f.write(".class public Lcom/thermalzk/ThermalManager;\n")
dst = os.path.join(work, "dexroot")
n = mod.inject_smali_tree(dst, inj)
assert n == 1 and os.path.isfile(os.path.join(dst, "com", "thermalzk", "ThermalManager.smali"))
assert "thermal" in mod.MODE_SPECS

print("all framework_sigpatch smali patch checks passed")
PY
check "framework_sigpatch smali transformations work" true

# port.sh calls framework_sigpatch_install instead of corepatch_install
check "port.sh calls framework_sigpatch_install" \
    grep -qE '^[[:space:]]+framework_sigpatch_install[[:space:]]*#' "$repo/scripts/port.sh"
check "port.sh no longer calls corepatch_install" \
    bash -c "! grep -q 'corepatch_install' '$repo/scripts/port.sh'"
check "port_extras.sh no longer defines corepatch_install" \
    bash -c "! grep -q '^corepatch_install()' '$repo/scripts/port_extras.sh'"
check "port_extras.sh defines framework_sigpatch_install" \
    grep -q '^framework_sigpatch_install()' "$repo/scripts/port_extras.sh"

# no CorePatch remnants anywhere (excluding git)
check "no prebuilts/CorePatch directory" bash -c "test ! -e '$repo/prebuilts/CorePatch'"
check "no tests/test_corepatch.sh" bash -c "test ! -e '$repo/tests/test_corepatch.sh'"

# Workflow: no CorePatch / signature workflow toggle, input cap still <=25
python3 - "$repo/.github/workflows/port-hyperos.yml" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
block = text.split("  workflow_dispatch:", 1)[1].split("\npermissions:", 1)[0]
names = re.findall(r"^      ([A-Za-z0-9_-]+):\s*$", block, re.M)
assert len(names) <= 25, "workflow_dispatch inputs = %d (>25): %s" % (len(names), names)
assert not any("corepatch" in n.lower() or "sigpatch" in n.lower() for n in names), names
print("ok: no CorePatch/sigpatch workflow toggle, %d inputs" % len(names))
PY
check "no CorePatch/sigpatch workflow option, input cap respected" true

# README: CorePatch removed, signature patch documented
check "README no longer lists CorePatch as bundled APK" \
    bash -c "! grep -q 'CorePatch (bundled APK)' '$repo/README.md'"
check "README mentions framework signature patch" \
    grep -qi 'signature' "$repo/README.md"

exit "$fail"
