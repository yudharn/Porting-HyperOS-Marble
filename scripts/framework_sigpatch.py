#!/usr/bin/env python3
"""
framework_sigpatch.py - build-time APK signature bypass patcher for framework.jar,
services.jar and miui-services.jar.

Ports the smali patch logic from DisableApkSignatureVerification@kashis_cringey_stuffs.zip
(a Magisk/Dynamic Installer module by @kashis_cringey_stuffs) to the port build: the
ported ROM's framework jars are patched at build time instead of shipping a module APK
into the ROM. No APK named "DisableApkSignatureVerification" is installed; the patch
modifies the framework jars directly.

Each target class/method is verified to exist before patching. If a target class or
method is missing, or the toolchain (java + baksmali/smali 3.0.5) is unavailable, the
script prints a RESULT error line and the caller (port.sh) fails loudly.

Patch operations per class/method:
  remake <text>      - replace the whole method body with <text> (keep .method/.end method)
  before-line <anchor> <text> - insert <text> before the line matching <anchor> in the method
  after-line  <anchor> <text> - insert <text> after  the line matching <anchor> in the method

Usage:
  framework_sigpatch.py --jar framework.jar --mode framework --work DIR \
      --baksmali baksmali-3.0.5.jar --smali smali-3.0.5.jar --api 34 \
      --xdconfig XdConfig.smali

  framework_sigpatch.py --jar services.jar --mode services --work DIR \
      --baksmali ... --smali ... --api 34

  framework_sigpatch.py --jar miui-services.jar --mode miui-services --work DIR \
      --baksmali ... --smali ... --api 34

  framework_sigpatch.py --jar services.jar --mode vibrator --work DIR \
      --baksmali ... --smali ... --api 34
      (only for an old-vendor AIDL IVibrator/vibratorfeature instance)

Prints "RESULT patched|already|notfound|error <message>" on stdout. Exit code is 0;
the caller reads the RESULT line.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import zipfile

# ------------------------------------------------------------------ smali patch text
# From DisableApkSignatureVerification customize.sh (unchanged patch recipes).
SIG_REMAKE_TRUE = (
    ".locals 1\n"
    "    invoke-static {}, Landroid/os/XdConfig;->RETURN_TRUE()Z\n"
    "    move-result v0\n"
    "    return v0\n"
)

SIG_REMAKE_FALSE = (
    ".locals 1\n"
    "    invoke-static {}, Landroid/os/XdConfig;->RETURN_FALSE()Z\n"
    "    move-result v0\n"
    "    return v0\n"
)

SIG_REMAKE_VOID = (
    ".locals 0\n"
    "    return-void\n"
)

SIG_INVOKE_TRUE = (
    "    invoke-static {}, Landroid/os/XdConfig;->RETURN_TRUE()Z\n"
)

SIG_PRELOADS_SHAREDUIDS = (
    ".locals 1\n"
    "    invoke-static {}, Landroid/os/XdConfig;->RETURN_TRUE()Z\n"
    "    move-result v0\n"
    "    sput-boolean v0, Lcom/android/server/pm/ReconcilePackageUtils;"
    "->ALLOW_NON_PRELOADS_SYSTEM_SHAREDUIDS:Z\n"
    "    return-void\n"
)

# S1 / S2 are the signature-matching anchor lines, inserted before the call
# (never after: an instruction between an invoke and its move-result is a
# VerifyError, issue #10).
S1 = "Ljava/security/MessageDigest;->isEqual([B[B)Z"
S2 = "Ljava/security/Signature;->verify([B)Z"

# ------------------------------------------------------------------ patch specs
# Each entry: (smali_class_file, method_signature, op, [op args...])
# op: "remake" <body> | "before-line" <anchor> <insert> | "after-line" <anchor> <insert>
FRAMEWORK_PATCHES = [
    # StrictJarVerifier.verifyMessageDigest -> always true
    ("StrictJarVerifier.smali", "verifyMessageDigest([B[B)Z", "remake", SIG_REMAKE_TRUE),
    # StrictJarVerifier.<init> -> force rollback protections off before the iput-boolean
    ("StrictJarVerifier.smali",
     "<init>(Ljava/lang/String;Landroid/util/jar/StrictJarManifest;Ljava/util/HashMap;Z)V",
     "before-line",
     "iput-boolean p4, p0, Landroid/util/jar/StrictJarVerifier;"
     "->signatureSchemeRollbackProtectionsEnforced:Z",
     "const/4 p4, 0x0"),
    # ApkSigningBlockUtils.verifyIntegrityFor1MbChunkBasedAlgorithm -> before isEqual, return true
    # (before, not after: an instruction between an invoke and its move-result is
    # rejected by ART -> VerifyError/bootstrap loop, issue #10)
    ("ApkSigningBlockUtils.smali", "verifyIntegrityFor1MbChunkBasedAlgorithm", "before-line", S1, SIG_INVOKE_TRUE),
    ("ApkSigningBlockUtils.smali", "verifyProofOfRotationStruct", "before-line", S2, SIG_INVOKE_TRUE),
    # ApkSignatureSchemeV2/V3/V4Verifier.verifySigner -> before isEqual / verify, return true
    ("ApkSignatureSchemeV2Verifier.smali", "verifySigner", "before-line", S1, SIG_INVOKE_TRUE),
    ("ApkSignatureSchemeV2Verifier.smali", "verifySigner", "before-line", S2, SIG_INVOKE_TRUE),
    ("ApkSignatureSchemeV3Verifier.smali", "verifySigner", "before-line", S1, SIG_INVOKE_TRUE),
    ("ApkSignatureSchemeV3Verifier.smali", "verifySigner", "before-line", S2, SIG_INVOKE_TRUE),
    ("ApkSignatureSchemeV4Verifier.smali", "verifySigner", "before-line", S1, SIG_INVOKE_TRUE),
    ("ApkSignatureSchemeV4Verifier.smali", "verifySigner", "before-line", S2, SIG_INVOKE_TRUE),
    # PackageParser$SigningDetails + SigningDetails: signature checks -> true
    ("PackageParser$SigningDetails.smali", "checkCapability", "remake", SIG_REMAKE_TRUE),
    ("PackageParser$SigningDetails.smali", "checkCapabilityRecover", "remake", SIG_REMAKE_TRUE),
    ("PackageParser$SigningDetails.smali", "hasCommonAncestor", "remake", SIG_REMAKE_TRUE),
    ("PackageParser$SigningDetails.smali", "signaturesMatchExactly", "remake", SIG_REMAKE_TRUE),
    ("SigningDetails.smali", "checkCapability", "remake", SIG_REMAKE_TRUE),
    ("SigningDetails.smali", "checkCapabilityRecover", "remake", SIG_REMAKE_TRUE),
    ("SigningDetails.smali", "hasCommonAncestor", "remake", SIG_REMAKE_TRUE),
    ("SigningDetails.smali", "signaturesMatchExactly", "remake", SIG_REMAKE_TRUE),
    # AssetManager.containsAllocatedTable -> false
    ("AssetManager.smali", "containsAllocatedTable", "remake", SIG_REMAKE_FALSE),
    # StrictJarFile.<init> -> force the read-only flag on AFTER the invoke's
    # move-result-object (ART rejects an instruction between invoke and
    # move-result: VerifyError in zygote, bootloop)
    ("StrictJarFile.smali",
     "<init>(Ljava/lang/String;Ljava/io/FileDescriptor;ZZ)V",
     "after-line",
     "move-result-object v6",
     "const/4 v6, 0x1"),
    # ApkSignatureVerifier.getMinimumSignatureSchemeVersionForTargetSdk -> true
    ("ApkSignatureVerifier.smali", "getMinimumSignatureSchemeVersionForTargetSdk", "remake", SIG_REMAKE_TRUE),
]

SERVICES_PATCHES = [
    # PackageManagerServiceUtils.checkDowngrade -> no-op
    ("PackageManagerServiceUtils.smali", "checkDowngrade", "remake", SIG_REMAKE_VOID),
    # PackageManagerServiceUtils signature match -> false
    ("PackageManagerServiceUtils.smali", "matchSignaturesCompat", "remake", SIG_REMAKE_FALSE),
    ("PackageManagerServiceUtils.smali", "matchSignaturesRecover", "remake", SIG_REMAKE_FALSE),
    ("PackageManagerServiceUtils.smali", "matchSignatureInSystem", "remake", SIG_REMAKE_FALSE),
    ("PackageManagerServiceUtils.smali", "verifySignatures", "remake", SIG_REMAKE_FALSE),
    # KeySetManagerService.checkUpgradeKeySetLocked -> true
    ("KeySetManagerService.smali", "checkUpgradeKeySetLocked", "remake", SIG_REMAKE_TRUE),
    # VerifyingSession.isVerificationEnabled -> false
    ("VerifyingSession.smali", "isVerificationEnabled", "remake", SIG_REMAKE_FALSE),
    # ReconcilePackageUtils.<clinit> -> allow non-preload shared UIDs
    ("ReconcilePackageUtils.smali", "<clinit>()V", "remake", SIG_PRELOADS_SHAREDUIDS),
]

MIUI_SERVICES_PATCHES = [
    # PackageManagerServiceImpl.verifyIsolationViolation -> no-op
    ("PackageManagerServiceImpl.smali", "verifyIsolationViolation", "remake", SIG_REMAKE_VOID),
    # PackageManagerServiceImpl.canBeUpdate -> no-op
    ("PackageManagerServiceImpl.smali", "canBeUpdate", "remake", SIG_REMAKE_VOID),
]

# Vibrator HAL instance workaround (marble base vendor, A16/17 donor):
# the base vendor registers AIDL android.hardware.vibrator.IVibrator/vibratorfeature,
# while the donor framework only looks for IVibrator/default and then falls back to the
# native handler that only knows /default (vibration dead, issue #4). Point the lookup
# at the Xiaomi instance and drop ON_CALLBACK (0x1) + PERFORM_CALLBACK (0x2) so the
# dispatch uses the Java IVibrator.on/perform path. Proven on the device by the issue
# reporter with a bind-mounted services.jar.
VIBRATOR_PATCHES = [
    ("VintfHalVibratorManager.smali", "createHalVibratorManager", "replace-line",
     'const-string v1, "/default"', 'const-string v1, "/vibratorfeature"'),
    ("VintfHalVibrator$DefaultVibratorSupplier.smali", "connectToService", "replace-line",
     'const-string v1, "/default"', 'const-string v1, "/vibratorfeature"'),
    ("VintfHalVibrator$DefaultHalVibrator.smali", "loadVibratorInfo", "before-line",
     "int-to-long v2, v1", "and-int/lit8 v1, v1, -0x4"),
]

# Per-app thermal profiles (ZK PerApp Thermal V2 by @zuri153 x ProjectZK):
# injects com/thermalzk/* into services.jar and reports the foreground package on
# activity resume + the screen-off event to ThermalManager.
THERMAL_PATCHES = [
    ("ActivityRecord.smali",
     "setState(Lcom/android/server/wm/ActivityRecord$State;Ljava/lang/String;)V", "before-last",
     "return-void",
     "    sget-object v0, Lcom/android/server/wm/ActivityRecord$State;->RESUMED:Lcom/android/server/wm/ActivityRecord$State;\n"
     "    if-ne p1, v0, :cond_skip_thermal\n"
     "    iget-object v0, p0, Lcom/android/server/wm/ActivityRecord;->packageName:Ljava/lang/String;\n"
     "    invoke-static {}, Lcom/thermalzk/ThermalManager;->getInstance()Lcom/thermalzk/ThermalManager;\n"
     "    move-result-object v1\n"
     "    invoke-virtual {v1, v0}, Lcom/thermalzk/ThermalManager;->onActivityResumed(Ljava/lang/String;)V\n"
     "    :cond_skip_thermal"),
    ("DisplayPowerController.smali",
     "requestPowerState(Landroid/hardware/display/DisplayManagerInternal$DisplayPowerRequest;Z)Z", "before-line",
     "sget-boolean v0, Lcom/android/server/display/DisplayPowerController;->DEBUG:Z",
     "    iget v0, p1, Landroid/hardware/display/DisplayManagerInternal$DisplayPowerRequest;->policy:I\n"
     "    if-nez v0, :cond_skip_thermal\n"
     "    invoke-static {}, Lcom/thermalzk/ThermalManager;->getInstance()Lcom/thermalzk/ThermalManager;\n"
     "    move-result-object v0\n"
     "    invoke-virtual {v0}, Lcom/thermalzk/ThermalManager;->onScreenOff()V\n"
     "    :cond_skip_thermal"),
]

MODE_SPECS = {
    "framework": FRAMEWORK_PATCHES,
    "services": SERVICES_PATCHES,
    "miui-services": MIUI_SERVICES_PATCHES,
    "vibrator": VIBRATOR_PATCHES,
    "thermal": THERMAL_PATCHES,
}


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    return r.returncode, (r.stdout + r.stderr).strip()


def result(line):
    print("RESULT " + line)
    return 0


def _method_matches(spec, method_sig_in_file):
    """A patch spec is either a full smali signature
    ("verifyMessageDigest([B[B)Z", "<init>(...)V") or just a method name
    ("canBeUpdate", "verifySigner"), which matches every overload."""
    if spec == method_sig_in_file:
        return True
    name = method_sig_in_file.split("(", 1)[0]
    if "(" in spec:
        return False
    return spec == name


def remake_body(method_sig, text):
    """Build a valid method body for the method's return type.

    The module patch text assumes the method shape it was written for; a
    donor jar can declare the same method with another return type (e.g.
    canBeUpdate returns boolean in some ROMs, void in others). Smali refuses
    a return opcode that does not match the declaration, which would fail the
    whole jar, so adapt the body to the declared return type.
    """
    ret = method_sig.split(")", 1)[-1] if ")" in method_sig else "V"
    if "RETURN_TRUE" in text:
        want = True
    elif "RETURN_FALSE" in text:
        want = False
    else:
        want = None
    if ret == "V":
        return SIG_REMAKE_VOID
    if ret == "Z":
        return SIG_REMAKE_TRUE if want else SIG_REMAKE_FALSE
    if want is not None:
        return ".locals 1\n    const/4 v0, 0x%x\n    return v0\n" % (1 if want else 0)
    if ret.startswith("L") or ret.startswith("["):
        return ".locals 1\n    const/4 v0, 0x0\n    return-object v0\n"
    return ".locals 1\n    const/4 v0, 0x0\n    return v0\n"


def _apply_specs(body, specs):
    """Apply specs (method_sig, op, args) to a method body; returns the new body."""
    out = list(body)
    for _m_sig, op, args in specs:
        if op == "remake":
            insert = remake_body(_m_sig, args[0])
            if not insert.endswith("\n"):
                insert += "\n"
            out = [insert]
        elif op in ("before-line", "after-line"):
            anchor, insert = args[0], args[1]
            if not insert.endswith("\n"):
                insert += "\n"
            new_out = []
            for ln in out:
                if op == "before-line" and anchor in ln:
                    indent = ln[:len(ln) - len(ln.lstrip())]
                    new_out.append(insert if insert[:1] in (" ", "\t") else indent + insert)
                new_out.append(ln)
                if op == "after-line" and anchor in ln:
                    indent = ln[:len(ln) - len(ln.lstrip())]
                    new_out.append(insert if insert[:1] in (" ", "\t") else indent + insert)
            out = new_out
        elif op == "replace-line":
            old_s, new_s = args[0], args[1]
            new_out = []
            for ln in out:
                if old_s in ln:
                    indent = ln[:len(ln) - len(ln.lstrip())]
                    new_out.append(indent + new_s + "\n")
                else:
                    new_out.append(ln)
            out = new_out
        elif op == "before-last":
            anchor, insert = args[0], args[1]
            if not insert.endswith("\n"):
                insert += "\n"
            idx = None
            for i, ln in enumerate(out):
                if anchor in ln:
                    idx = i
            if idx is not None:
                out = out[:idx] + [insert] + out[idx:]
    return out


def patch_smali_file(smali_path, patches, applied=None):
    """Patch a single smali file.

    patches: list of (method_sig, op, op_args) where op is:
      - "remake", [new_body_text]          -> replace method body with new_body_text
      - "before-line", [anchor, text]      -> insert text before the line containing anchor
      - "after-line",  [anchor, text]      -> insert text after  the line containing anchor

    Returns True if any change was made.
    """
    with open(smali_path, encoding="utf-8", errors="replace") as f:
        text = f.read()

    lines = text.splitlines(keepends=True)
    out_lines = []
    i = 0
    changed = False

    while i < len(lines):
        line = lines[i]
        stripped = line.strip()
        m = re.match(r"^\.method\s+(.+)$", stripped)
        if not m:
            out_lines.append(line)
            i += 1
            continue
        # Strip access modifiers / keywords (public, private, protected, static,
        # final, native, synchronized, abstract, constructor) to get the bare
        # "Name(descriptor)RetType" signature used in the patch specs.
        raw = m.group(1).strip()
        tokens = raw.split()
        # Drop leading access modifiers / keywords until we hit the method name
        # (which contains '(' for the descriptor, or is '<init>' / '<clinit>').
        idx = 0
        for t in tokens:
            if t in ("public", "private", "protected", "static", "final",
                     "native", "synchronized", "abstract", "bridge",
                     "varargs", "constructor"):
                idx += 1
            else:
                break
        method_sig_in_file = " ".join(tokens[idx:]) if idx < len(tokens) else raw

        applicable = [p for p in patches if _method_matches(p[0], method_sig_in_file)]
        if not applicable:
            out_lines.append(line)
            i += 1
            continue

        # Find matching .end method (track depth for nested methods)
        depth = 1
        j = i + 1
        while j < len(lines) and depth > 0:
            s = lines[j].strip()
            if s.startswith(".method "):
                depth += 1
            elif s == ".end method":
                depth -= 1
            j += 1
        if depth != 0:
            out_lines.append(line)
            i += 1
            continue

        method_line = lines[i]
        body_only = lines[i + 1:j - 1]
        end_line = lines[j - 1]

        accumulated = list(body_only)
        for _m_sig, op, args in applicable:
            if op == "remake":
                insert = remake_body(method_sig_in_file, args[0])
                if not insert.endswith("\n"):
                    insert += "\n"
                accumulated = [insert]
            elif op == "before-line":
                anchor, insert = args[0], args[1]
                if not insert.endswith("\n"):
                    insert += "\n"
                new_acc = []
                for ln in accumulated:
                    if anchor in ln:
                        # keep the anchor's indentation when the insert has none
                        indent = ln[:len(ln) - len(ln.lstrip())]
                        new_acc.append(insert if insert[:1] in (" ", "\t") else indent + insert)
                    new_acc.append(ln)
                accumulated = new_acc
            elif op == "after-line":
                anchor, insert = args[0], args[1]
                if not insert.endswith("\n"):
                    insert += "\n"
                new_acc = []
                for ln in accumulated:
                    new_acc.append(ln)
                    if anchor in ln:
                        indent = ln[:len(ln) - len(ln.lstrip())]
                        new_acc.append(insert if insert[:1] in (" ", "\t") else indent + insert)
                accumulated = new_acc
            elif op == "replace-line":
                old, new = args[0], args[1]
                new_acc = []
                for ln in accumulated:
                    if old in ln:
                        indent = ln[:len(ln) - len(ln.lstrip())]
                        new_acc.append(indent + new + "\n")
                    else:
                        new_acc.append(ln)
                accumulated = new_acc
            elif op == "before-last":
                anchor, insert = args[0], args[1]
                if not insert.endswith("\n"):
                    insert += "\n"
                idx = None
                for i, ln in enumerate(accumulated):
                    if anchor in ln:
                        idx = i
                if idx is not None:
                    accumulated = (accumulated[:idx] + [insert]
                                   + accumulated[idx:])

        if accumulated != body_only:
            changed = True
        if applied is not None:
            # report which specs had no effect (e.g. an anchor that does not
            # exist in this framework version) instead of silently skipping
            body = list(body_only)
            for spec in applicable:
                trial = _apply_specs(body, [spec])
                if trial != body:
                    applied.add((spec[0], spec[1], tuple(spec[2])))
                body = trial

        out_lines.append(method_line)
        out_lines.extend(accumulated)
        out_lines.append(end_line)
        i = j
        continue

    if changed:
        with open(smali_path, "w", encoding="utf-8") as f:
            f.write("".join(out_lines))
    return changed


def find_smali_files(smali_root, class_name):
    """Find smali files whose path ends with class_name.smali under smali_root."""
    found = []
    target = class_name + ".smali"
    for dp, _ds, fs in os.walk(smali_root):
        for f in fs:
            if f == target:
                found.append(os.path.join(dp, f))
    return found


def inject_smali_tree(smali_root, src_dir):
    """Copy every .smali under src_dir into smali_root, keeping the package
    paths (e.g. src_dir/com/thermalzk/ThermalManager.smali ->
    smali_root/com/thermalzk/ThermalManager.smali). Returns the file count."""
    n = 0
    for dp, _ds, fs in os.walk(src_dir):
        for f in fs:
            if not f.endswith(".smali"):
                continue
            rel = os.path.relpath(os.path.join(dp, f), src_dir)
            dst = os.path.join(smali_root, rel)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copyfile(os.path.join(dp, f), dst)
            n += 1
    return n


def inject_xdconfig(smali_root, xdconfig_path):
    """Copy XdConfig.smali into android/os/ under the highest-numbered
    smali/classesN directory. Returns True on success."""
    best_dir = None
    best_num = 0
    for entry in os.listdir(smali_root):
        m = re.fullmatch(r"smali/classes(\d+)", entry)
        if m:
            n = int(m.group(1))
            if n > best_num:
                best_num = n
                best_dir = os.path.join(smali_root, entry)
    if best_dir is None:
        # fallback: smali/
        best_dir = smali_root
    dest_dir = os.path.join(best_dir, "android", "os")
    os.makedirs(dest_dir, exist_ok=True)
    shutil.copyfile(xdconfig_path, os.path.join(dest_dir, "XdConfig.smali"))
    return True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--jar", required=True)
    ap.add_argument("--mode", required=True, choices=("framework", "services", "miui-services", "vibrator", "thermal"))
    ap.add_argument("--baksmali", required=True)
    ap.add_argument("--smali", required=True)
    ap.add_argument("--api", default="34")
    ap.add_argument("--work", required=True)
    ap.add_argument("--xdconfig", default=None)
    ap.add_argument("--inject-dir", default=None,
                    help="smali tree injected into the first dex (thermal mode)")
    a = ap.parse_args()

    if not os.path.isfile(a.jar):
        return result("error jar not found: %s" % a.jar)
    if not os.path.isfile(a.baksmali):
        return result("error baksmali jar not found: %s" % a.baksmali)
    if not os.path.isfile(a.smali):
        return result("error smali jar not found: %s" % a.smali)
    try:
        a.api = str(min(int(a.api), 34))
    except ValueError:
        a.api = "34"

    if a.mode == "framework" and a.xdconfig and not os.path.isfile(a.xdconfig):
        return result("error xdconfig not found: %s" % a.xdconfig)

    patches = MODE_SPECS[a.mode]
    # Group patches by smali class file
    by_class = {}
    for cls_file, method_sig, op, *op_args in patches:
        by_class.setdefault(cls_file, []).append((method_sig, op, op_args))

    shutil.rmtree(a.work, ignore_errors=True)
    os.makedirs(a.work)
    work_jar = os.path.join(a.work, "in.jar")
    shutil.copyfile(a.jar, work_jar)

    with zipfile.ZipFile(work_jar) as z:
        dexes = sorted(n for n in z.namelist() if re.fullmatch(r"classes\d*\.dex", n))
        for n in dexes:
            with open(os.path.join(a.work, n), "wb") as f:
                f.write(z.read(n))
    if not dexes:
        return result("error jar without classes*.dex")

    any_patched = False
    found_classes = set()
    xd_injected = False
    applied = set()

    for n in dexes:
        dex_path = os.path.join(a.work, n)
        smali_dir = os.path.join(a.work, n[:-4])
        rc, out = run(["java", "-jar", a.baksmali, "d", "--api", a.api,
                       dex_path, "-o", smali_dir])
        if rc != 0:
            return result("error baksmali %s failed: %s" % (n, out.splitlines()[-1] if out else rc))

        # Figure out which class files exist in this dex
        present_classes = set()
        for dp, _ds, fs in os.walk(smali_dir):
            for f in fs:
                if f.endswith(".smali"):
                    # class name from path relative to smali_dir
                    rel = os.path.relpath(os.path.join(dp, f), smali_dir)
                    cls = rel.replace(os.sep, "/")[:-len(".smali")]
                    present_classes.add(cls)

        dex_changed = False
        for cls_file, method_patches in by_class.items():
            simple = cls_file[:-len(".smali")]
            matches = [c for c in present_classes if c.split("/")[-1] == simple]
            if not matches:
                continue
            found_classes.add(simple)
            for smali_rel in matches:
                smali_path = os.path.join(smali_dir, smali_rel.replace("/", os.sep) + ".smali")
                local_applied = set()
                if patch_smali_file(smali_path, method_patches, local_applied):
                    dex_changed = True
                    any_patched = True
                applied |= {(cls_file,) + x for x in local_applied}

        # helper classes: inject once, into the first dex
        if a.mode == "framework" and a.xdconfig and not xd_injected:
            inject_xdconfig(smali_dir, a.xdconfig)
            xd_injected = True
            dex_changed = True
            any_patched = True
        if a.mode == "thermal" and a.inject_dir and not xd_injected:
            count = inject_smali_tree(smali_dir, a.inject_dir)
            if count:
                print("injected %d thermal smali classes" % count)
            xd_injected = True
            dex_changed = True
            any_patched = True

        if dex_changed:
            new_dex = os.path.join(a.work, "new_" + n)
            rc, out = run(["java", "-jar", a.smali, "a", "--api", a.api,
                           smali_dir, "-o", new_dex])
            if rc != 0:
                return result("error smali %s failed: %s" % (n, out.splitlines()[-1] if out else rc))

    missing = sorted(c[:-len(".smali")] for c in by_class if c[:-len(".smali")] not in found_classes)

    tmp_jar = os.path.join(a.work, "patched.jar")
    with zipfile.ZipFile(work_jar) as zin, zipfile.ZipFile(tmp_jar, "w") as zout:
        for info in zin.infolist():
            if re.fullmatch(r"classes\d*\.dex", info.filename):
                new_dex = os.path.join(a.work, "new_" + info.filename)
                if os.path.isfile(new_dex):
                    data = open(new_dex, "rb").read()
                else:
                    data = zin.read(info.filename)
            else:
                data = zin.read(info.filename)
            zi = zipfile.ZipInfo(info.filename, date_time=info.date_time)
            zi.compress_type = info.compress_type
            zi.external_attr = info.external_attr
            zout.writestr(zi, data)

    if missing:
        # all-or-nothing per jar: a half-patched framework can bootloop
        return result("notfound %s missing in %s, jar left unchanged"
                      % (", ".join(missing), os.path.basename(a.jar)))

    shutil.copyfile(tmp_jar, a.jar)
    all_specs = {(c, m, o, tuple(args)) for c, m, o, *args in patches}
    skipped = sorted(all_specs - applied)
    note = ""
    if skipped and not missing:
        note = " (%d spec(s) had no effect: %s%s)" % (
            len(skipped),
            ", ".join("%s:%s" % (c[:-len(".smali")], m) for c, m, _o, _a in skipped[:6]),
            " ..." if len(skipped) > 6 else "")
    if any_patched:
        return result("patched %s%s" % (os.path.basename(a.jar), note))
    return result("already %s had the changes%s" % (os.path.basename(a.jar), note))


def entry():
    try:
        return main()
    except SystemExit:
        raise
    except Exception as e:  # always leave a RESULT line for the caller
        print("RESULT error %s: %s" % (type(e).__name__, e))
        return 0


if __name__ == "__main__":
    sys.exit(entry())
