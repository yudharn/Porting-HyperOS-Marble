#!/usr/bin/env bash
# Regression test for scripts/framework_sigpatch.py and the mode selection in
# scripts/port_extras.sh: the build-time APK signature bypass patcher
# (v4.2ApkProtectionRemove smali recipes from @kashis_cringey_stuffs).
# Tests the smali transformation logic directly (without Java/baksmali) by
# importing the Python module and checking each patch recipe rewrites smali
# method bodies as expected.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

python3 - "$repo" "$work" <<'PY'
import sys, os, importlib.util, subprocess
repo = sys.argv[1]
work = sys.argv[2]
spec = importlib.util.spec_from_file_location("framework_sigpatch",
    os.path.join(repo, "scripts", "framework_sigpatch.py"))
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

# ---------------------------------------------------------------- constants
# Hand-derived v4.2 recipe texts; no XdConfig helper class exists any more.
assert mod.REMAKE_TRUE.strip() == ".locals 1\n    const/4 v0, 0x1\n    return v0", mod.REMAKE_TRUE
assert mod.REMAKE_FALSE.strip() == ".locals 1\n    const/4 v0, 0x0\n    return v0", mod.REMAKE_FALSE
assert mod.REMAKE_VOID.strip() == ".locals 0\n    return-void", mod.REMAKE_VOID
assert not hasattr(mod, "inject_xdconfig"), "XdConfig injection must be removed"

# hand-derived excerpts of the v4.2 PROT1 recipe
for needle in (
    "getMinimumSignatureSchemeVersionForTargetSdk(I)I",
    "if-eqz p3, :cond_1",
    "const/4 v0, 0x2",
    "unsafeGetCertsWithoutVerification",
    ":cond_2",
    "Landroid/util/apk/ApkSignatureVerifier;->verify(",
    ":goto_1",
    ":cond_3",
    ":cond_4",
    "Signature;->areExactMatch",
    "ParseInput;->success",
    "return-object v2",
):
    assert needle in mod.PROT1, "PROT1 missing %r" % needle
assert "XdConfig" not in mod.PROT1

# ---------------------------------------------------------------- recipes
# Exact sets: the old services recipes (checkDowngrade, KeySetManagerService,
# VerifyingSession, ReconcilePackageUtils) and old framework recipes are gone.
assert {(c, m, o) for c, m, o, *_ in mod.FRAMEWORK_PATCHES} == {
    ("ApkSignatureVerifier.smali",
     "getMinimumSignatureSchemeVersionForTargetSdk", "remake"),
    ("ApkSignatureVerifier.smali",
     "verifySignaturesInternal", "before-line"),
}, mod.FRAMEWORK_PATCHES
assert {(c, m, o) for c, m, o, *_ in mod.SERVICES_PATCHES} == {
    ("ParsingPackageUtils.smali",
     "getSigningDetails(Landroid/content/pm/parsing/result/ParseInput;"
     "Ljava/lang/String;ZZLandroid/content/pm/SigningDetails;I)"
     "Landroid/content/pm/parsing/result/ParseResult;", "remake"),
    ("ScanPackageUtils.smali", "assertMinSignatureSchemeIsValid", "remake"),
    ("PackageManagerServiceUtils.smali", "matchSignaturesCompat", "remake"),
    ("PackageManagerServiceUtils.smali", "matchSignaturesRecover", "remake"),
}, mod.SERVICES_PATCHES
# Modes still include independent vibrator/thermal/miui-services recipes.
for mode in ("framework", "services", "miui-services", "vibrator", "thermal"):
    assert mode in mod.MODE_SPECS, mode
assert mod.MODE_SPECS["vibrator"] is not mod.MODE_SPECS["services"]

# ---------------------------------------------------------------- framework mode
# Android 15+ framework.jar recipe: getMinimumSignatureSchemeVersionForTargetSdk
# -> constant 1, and const/4 p3, 0x0 before EVERY verifyV call inside
# verifySignaturesInternal.
fw = os.path.join(work, "ApkSignatureVerifier.smali")
with open(fw, "w") as f:
    f.write('''.class public Landroid/util/apk/ApkSignatureVerifier;
.super Ljava/lang/Object;

.method public static getMinimumSignatureSchemeVersionForTargetSdk(I)I
    .locals 1
    invoke-static {p0}, Lfoo;->bar()I
    move-result v0
    return v0
.end method

.method private verifySignaturesInternal(Landroid/content/pm/parsing/result/ParseInput;Ljava/lang/String;)Landroid/content/pm/parsing/result/ParseResult;
    .locals 5
    invoke-static {p1}, Landroid/util/apk/ApkSignatureVerifier;->verifyV(Landroid/content/pm/parsing/result/ParseInput;Ljava/lang/String;)Landroid/content/pm/parsing/result/ParseResult;
    move-result-object v0
    invoke-static {p1}, Landroid/util/apk/ApkSignatureVerifier;->verifyV(Landroid/content/pm/parsing/result/ParseInput;Ljava/lang/String;)Landroid/content/pm/parsing/result/ParseResult;
    move-result-object v1
    return-object v0
.end method

.method public unrelated()V
    .locals 0
    return-void
.end method
''')
fw_specs = [(m, op, args) for c, m, op, *args in mod.FRAMEWORK_PATCHES
            if c == "ApkSignatureVerifier.smali"]
changed = mod.patch_smali_file(fw, fw_specs)
with open(fw) as f:
    patched = f.read()
assert changed, "framework methods should be patched"
assert "Lfoo;->bar" not in patched, "old method body must be replaced"
lines = patched.splitlines()
# locate getMinimumSignatureSchemeVersionForTargetSdk body
start = next(i for i, l in enumerate(lines) if l.strip().endswith("getMinimumSignatureSchemeVersionForTargetSdk(I)I"))
end = next(i for i in range(start + 1, len(lines)) if lines[i].strip() == ".end method")
body = [l.strip() for l in lines[start + 1:end]]
assert body == [".locals 1", "const/4 v0, 0x1", "return v0"], body
verify_idxs = [i for i, l in enumerate(lines) if "Landroid/util/apk/ApkSignatureVerifier;->verifyV" in l]
assert len(verify_idxs) == 2, verify_idxs
for i in verify_idxs:
    assert lines[i - 1].strip() == "const/4 p3, 0x0", (lines[i - 1], lines[i])
    assert lines[i + 1].strip() == "move-result-object v0" or lines[i + 1].strip() == "move-result-object v1"
assert patched.count("const/4 p3, 0x0") == 2
assert ".method public unrelated()V\n    .locals 0\n    return-void\n.end method" in patched
assert "XdConfig" not in patched
# Idempotent: a second run must neither duplicate const/4 nor report a change.
changed = mod.patch_smali_file(fw, fw_specs)
with open(fw) as f:
    patched2 = f.read()
assert not changed, "second framework run should be a no-op"
assert patched2 == patched
assert patched2.count("const/4 p3, 0x0") == 2, "const/4 p3, 0x0 duplicated on retry"

# ---------------------------------------------------------------- services mode
# Android 13-14 services.jar recipes.
ppu = os.path.join(work, "ParsingPackageUtils.smali")
with open(ppu, "w") as f:
    f.write('''.class public Lcom/android/server/pm/parsing/ParsingPackageUtils;
.super Ljava/lang/Object;

.method public getSigningDetails(Landroid/content/pm/parsing/result/ParseInput;Ljava/lang/String;ZZLandroid/content/pm/SigningDetails;I)Landroid/content/pm/parsing/result/ParseResult;
    .locals 1
    const/4 v0, 0x0
    return-object v0
.end method
''')
specs = [(m, op, args) for c, m, op, *args in mod.SERVICES_PATCHES
         if c == "ParsingPackageUtils.smali"]
assert mod.patch_smali_file(ppu, specs)
with open(ppu) as f:
    text = f.read()
assert mod.PROT1.strip() in text, "getSigningDetails body must be the v4.2 PROT1 recipe"
assert "const/4 v0, 0x0\n    return-object v0" not in text

spu = os.path.join(work, "ScanPackageUtils.smali")
with open(spu, "w") as f:
    f.write('''.class public Lcom/android/server/pm/parsing/ScanPackageUtils;
.super Ljava/lang/Object;

.method static assertMinSignatureSchemeIsValid(Landroid/content/pm/parsing/result/ParseInput;I)V
    .locals 2
    invoke-static {}, Lfoo;->bar()V
    return-void
.end method
''')
specs = [(m, op, args) for c, m, op, *args in mod.SERVICES_PATCHES
         if c == "ScanPackageUtils.smali"]
assert mod.patch_smali_file(spu, specs)
with open(spu) as f:
    lines = f.read().splitlines()
start = next(i for i, l in enumerate(lines) if "assertMinSignatureSchemeIsValid" in l)
end = lines.index(".end method", start)
assert [l.strip() for l in lines[start + 1:end]] == [".locals 0", "return-void"], lines[start:end]
assert "Lfoo;->bar" not in "\n".join(lines)

pmsu = os.path.join(work, "PackageManagerServiceUtils.smali")
with open(pmsu, "w") as f:
    f.write('''.class public Lcom/android/server/pm/PackageManagerServiceUtils;
.super Ljava/lang/Object;

.method public static matchSignaturesCompat(Ljava/lang/String;)Z
    .locals 1
    const/4 v0, 0x1
    return v0
.end method

.method public static matchSignaturesRecover(Ljava/lang/String;)Z
    .locals 1
    const/4 v0, 0x1
    return v0
.end method

.method public static checkDowngrade(Landroid/content/pm/PackageParser$Package;)V
    .locals 2
    invoke-static {}, Lfoo;->legacy()V
    return-void
.end method
''')
specs = [(m, op, args) for c, m, op, *args in mod.SERVICES_PATCHES
         if c == "PackageManagerServiceUtils.smali"]
assert mod.patch_smali_file(pmsu, specs)
with open(pmsu) as f:
    text = f.read()
lines = [l.strip() for l in text.splitlines()]
for name in ("matchSignaturesCompat", "matchSignaturesRecover"):
    start = next(i for i, l in enumerate(lines) if name in l and l.startswith(".method"))
    end = lines.index(".end method", start)
    assert lines[start + 1:end] == [".locals 1", "const/4 v0, 0x0", "return v0"], (name, lines[start + 1:end])
assert any("Lfoo;->legacy()V" in l for l in lines), "old services recipe target must stay untouched"

# ---------------------------------------------------------------- helpers
# remake_body adapts non-PROT1 bodies to the declared return type.
assert "return-void" in mod.remake_body("canBeUpdate(Ljava/lang/String;)V", mod.REMAKE_VOID)
assert "const/4 v0, 0x1" in mod.remake_body("canBeUpdate(Ljava/lang/String;)Z", mod.REMAKE_TRUE)
assert "const/4 v0, 0x1" in mod.remake_body("foo()I", mod.REMAKE_TRUE)
assert "const/4 v0, 0x0" in mod.remake_body("foo()I", mod.REMAKE_FALSE)
assert "return-object" in mod.remake_body("foo()Ljava/lang/String;", mod.REMAKE_VOID)
prot_sig = ("getSigningDetails(Landroid/content/pm/parsing/result/ParseInput;"
            "Ljava/lang/String;ZZLandroid/content/pm/SigningDetails;I)"
            "Landroid/content/pm/parsing/result/ParseResult;")
assert mod.remake_body(prot_sig, mod.PROT1).strip() == mod.PROT1.strip()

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

# after-line op: inserted line must immediately follow move-result-object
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

# vibrator mode is separate so a missing class cannot disable the signature patch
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

# partial method names match every overload
assert mod._method_matches("canBeUpdate", "canBeUpdate(Ljava/lang/String;)V")
assert mod._method_matches("verifySignaturesInternal", "verifySignaturesInternal(Lfoo;)V")
assert not mod._method_matches("canBeUpdate", "canBeUpdated(Ljava/lang/String;)V")

# CLI: the removed --xdconfig option must be rejected (argparse exit != 0)
r = subprocess.run([
    sys.executable, os.path.join(repo, "scripts", "framework_sigpatch.py"),
    "--jar", "x", "--mode", "framework", "--baksmali", "x", "--smali", "x",
    "--work", os.path.join(work, "cli"), "--xdconfig", "x",
], capture_output=True, text=True)
assert r.returncode != 0 and "--xdconfig" in r.stderr, (r.returncode, r.stderr)
print("all framework_sigpatch v4.2 smali patch checks passed")
PY
check "framework_sigpatch v4.2 smali transformations work" true

# port.sh calls framework_sigpatch_install instead of corepatch_install
check "port.sh calls framework_sigpatch_install" \
    grep -qE '^[[:space:]]+framework_sigpatch_install[[:space:]]*#' "$repo/scripts/port.sh"
check "port.sh no longer calls corepatch_install" \
    bash -c "! grep -q 'corepatch_install' '$repo/scripts/port.sh'"
check "port_extras.sh no longer defines corepatch_install" \
    bash -c "! grep -q '^corepatch_install()' '$repo/scripts/port_extras.sh'"
check "port_extras.sh defines framework_sigpatch_install" \
    grep -q '^framework_sigpatch_install()' "$repo/scripts/port_extras.sh"

# no CorePatch remnants anywhere
check "no prebuilts/CorePatch directory" bash -c "test ! -e '$repo/prebuilts/CorePatch'"
check "no tests/test_corepatch.sh" bash -c "test ! -e '$repo/tests/test_corepatch.sh'"
check "obsolete XdConfig.smali removed" \
    bash -c "test ! -e '$repo/prebuilts/default_apps/DisableApkSignatureVerification/XdConfig.smali'"
# non-XdConfig files in the obsolete module folder must not be the only reason it remains
python3 - "$repo/scripts/framework_sigpatch.py" "$repo/scripts/port_extras.sh" <<'PY'
import sys
for path in sys.argv[1:]:
    text = open(path, encoding="utf-8").read()
    assert "XdConfig" not in text and "xdconfig" not in text, path
PY
check "no XdConfig references remain in patcher/runner" true

# Runner mode selection: Android 15+ donor patches framework.jar recipe;
# Android 13-14 donor patches services.jar recipe; miui-services stays.
mkdir -p "$work/runner/bin" "$work/runner/tools/bin/apktool"
printf '#!/bin/sh\nexit 0\n' > "$work/runner/bin/java"
chmod +x "$work/runner/bin/java"
touch "$work/runner/tools/bin/apktool/baksmali-3.0.5.jar" "$work/runner/tools/bin/apktool/smali-3.0.5.jar"
cat > "$work/runner/run.sh" <<'SH'
set -euo pipefail
repo=$1; work=$2
log() { printf 'LOG %s\n' "$*"; }
ok() { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*" >&2; }
die() { printf 'DIE %s\n' "$*" >&2; exit 99; }
get_prop() {
    local f=$1 k=$2
    [[ -f $f ]] || return 0
    sed -n "s/^${k//./\\.}=//p" "$f" | tail -n1
}
source "$repo/scripts/port_extras.sh"
_sigpatch_run() {
    printf '%s\n' "$2" >> "$CALLS"
    printf 'already %s\n' "${1##*/}"
}
TOOLS_DIR="$work/tools"
B_FS="$work/base"; mkdir -p "$B_FS/vendor/etc/vintf"
SCRIPT_DIR="$repo/scripts"
FRAMEWORK_SIGPATCH=auto
run_case() {
    local label=$1 sdk=$2 release=$3
    P_FS="$work/fs-$label"; rm -rf "$P_FS" "$work/work" "$work/calls"
    CALLS="$work/calls"; : > "$CALLS"
    mkdir -p "$P_FS/system/system/framework" "$P_FS/system_ext/framework" "$P_FS/system/system/etc"
    printf 'ro.build.version.sdk=%s\nro.build.version.release=%s\n' "$sdk" "$release" > "$P_FS/system/system/build.prop"
    : > "$P_FS/system/system/framework/framework.jar"
    : > "$P_FS/system/system/framework/services.jar"
    : > "$P_FS/system_ext/framework/miui-services.jar"
    WORK="$work/work"
    export PATH="$work/bin:$PATH"
    framework_sigpatch_install > "$work/out-$label" 2>&1 || { cat "$work/out-$label" >&2; return 1; }
    printf 'CASE %s: ' "$label"; tr '\n' ' ' < "$work/calls"; printf '\n'
}
run_case a16 36 16
run_case a15 35 15
run_case a14 34 14
run_case a13 33 13
run_case a17 37 17
SH
if bash "$work/runner/run.sh" "$repo" "$work/runner" > "$work/runner/cases.out" 2>&1; then
    check "A16 donor selects framework mode" grep -q '^CASE a16: framework miui-services $' "$work/runner/cases.out"
    check "A15 donor selects framework mode" grep -q '^CASE a15: framework miui-services $' "$work/runner/cases.out"
    check "A17 donor selects framework mode" grep -q '^CASE a17: framework miui-services $' "$work/runner/cases.out"
    check "A14 donor selects services mode" grep -q '^CASE a14: services miui-services $' "$work/runner/cases.out"
    check "A13 donor selects services mode" grep -q '^CASE a13: services miui-services $' "$work/runner/cases.out"
else
    echo "FAIL: runner mode harness exited non-zero"; cat "$work/runner/cases.out"; fail=1
fi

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

# README: CorePatch removed, signature patch documented with v4.2 module name
check "README no longer lists CorePatch as bundled APK" \
    bash -c "! grep -q 'CorePatch (bundled APK)' '$repo/README.md'"
check "README mentions framework signature patch" \
    grep -qi 'signature' "$repo/README.md"
check "README documents the v4.2ApkProtectionRemove recipe source" \
    grep -q 'v4.2ApkProtectionRemove' "$repo/README.md"
check "README no longer claims XdConfig.smali is injected" \
    bash -c "! grep -q 'XdConfig' '$repo/README.md'"
check "validate workflow no longer credits the old signature module" \
    bash -c "! grep -q 'DisableApkSignatureVerification' '$repo/.github/workflows/validate.yml'"
check "validate workflow no longer claims cust_incremental branding" \
    bash -c "! grep -q 'cust_incremental' '$repo/.github/workflows/validate.yml'"

exit "$fail"
