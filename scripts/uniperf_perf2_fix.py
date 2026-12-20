#!/usr/bin/env python3
"""Extract the donor Android 17 AIDL perf2/uniperf/qnextgen services and wire
them into the ported vendor/odm trees.

The base (marble) vendor provides only HIDL perf 2.3, while an A17 framework
waits for the AIDL vendor.qti.hardware.perf2.IPerf/default and
vendor.xiaomi.hardware.uniperf.IUniperf/default instances. The donor vendor
ships those services plus qnextgen-api-fwk-mgr (the SnapdragonServices /
Qesdhal AIDL provider that perf2 blocks on during init).

Nothing proprietary is stored in the repository: the donor binaries, private
library closure, seccomp policies, VINTF manifests, perf configs and ODM
configs are pulled from the donor vendor/odm images during the port build.
The donor libraries are kept in private vendor directories so the base HIDL
perf 2.3 stack in /vendor/lib64 is not overwritten; init starts the services
through the small in-tree run-with-libs launcher (scripts/run_with_libs.c).

Usage:
  uniperf_perf2_fix.py <base_fs_root> [options]

Options:
  --donor-vendor IMG       donor vendor image (EROFS/ext4) or directory
  --donor-odm IMG          donor odm image (EROFS/ext4) or directory
  --donor-system-libs DIR  donor /system/lib64 (source of libapexsupport.so)
  --dump-erofs PATH        dump.erofs binary
  --extract-erofs PATH     extract.erofs binary (its directory may hold dump.erofs)
  --imgextractor PATH      imgextractor.py (ext4 fallback)
  --skip-extract           do not touch donor images; label/verify files that
                           are already present in <base_fs_root> (tests)
"""
import argparse
import glob
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile

ESCAPE = re.compile(r"([^-_/a-zA-Z0-9])")

# Donor vendor files copied to the same relative paths in the port vendor tree.
VENDOR_COPY = [
    "/bin/hw/vendor.qti.hardware.perf2-hal-service",
    "/bin/hw/vendor.xiaomi.hardware.uniperf-service",
    "/bin/qnextgen-api-fwk-mgr",
    "/etc/seccomp_policy/perf.hal.policy",
    "/etc/seccomp_policy/qesdk.policy",
    "/etc/vintf/manifest/vendor.qti.hardware.perf2.xml",
    "/etc/vintf/manifest/vendor.xiaomi.hardware.uniperf-service.xml",
    "/etc/vintf/manifest/qnextgen-api-fwk-mgr.xml",
    "/etc/perf/factorsconfig.xml",
    "/etc/perf/pinnerconfigstore.xml",
    "/etc/perf/qapeboostsconfig.xml",
    "/etc/perf/qapeconfigstore.xml",
    "/etc/perf/qapegameconfig.txt",
    "/etc/perf/OEM_SPECIFIC/rules",
]

# Donor ODM configs consumed by perf2/uniperf (all live under /odm/etc).
ODM_COPY = [
    "/etc/MispeedDeviceConfig.json",
    "/etc/MispeedMapConfig.json",
    "/etc/UniperfHintMapsConfig.xml",
]

# Binaries that must exist in the donor vendor image for the fix to apply.
REQUIRED_DONOR_BINS = [
    "/bin/hw/vendor.qti.hardware.perf2-hal-service",
    "/bin/hw/vendor.xiaomi.hardware.uniperf-service",
    "/bin/qnextgen-api-fwk-mgr",
]

PERF2_BINS = ["/bin/hw/vendor.qti.hardware.perf2-hal-service",
              "/bin/hw/vendor.xiaomi.hardware.uniperf-service"]
QNEXTGEN_BIN = "/bin/qnextgen-api-fwk-mgr"

# System libraries that the vendor linker namespace already gets from the
# platform (LLNDK); everything else resolved from the donor system (e.g.
# libapexsupport.so, needed by the donor libbinder.so) is copied privately.
STANDARD_SYSTEM_LIBS = {
    "libc.so", "libm.so", "libdl.so", "liblog.so", "libz.so",
    "libnativewindow.so", "libandroid.so", "libvulkan.so", "libEGL.so",
    "libGLESv1_CM.so", "libGLESv2.so", "libGLESv3.so", "libOpenSLES.so",
    "libOpenMAXAL.so", "libmediandk.so", "libcamera2ndk.so", "libaaudio.so",
    "libsync.so", "libneuralnetworks.so", "libnativehelper.so",
    "libstdc++.so", "libandroidicu.so", "libicu.so", "libjnigraphics.so",
    "libwebviewchromium_plat_support.so", "libvndksupport.so",
    "libcgrouprc.so", "libprocessgroup.so", "libcgrouprc_format.so",
    "libbinder_ndk.so", "libdl_android.so",
}

# Executable / config / library labels and modes for the new vendor files.
EXEC_LABEL_PERF = "u:object_r:vendor_hal_perf_default_exec:s0"
EXEC_LABEL_QESD = "u:object_r:vendor_hal_qesdhal_default_exec:s0"
CONFIG_LABEL = "u:object_r:vendor_configs_file:s0"
VENDOR_FILE_LABEL = "u:object_r:vendor_file:s0"

PERF_EXEC_REFS = [
    "vendor/bin/hw/vendor.qti.hardware.perf2-hal-service",
    "vendor/bin/hw/vendor.xiaomi.hardware.uniperf-service",
    "vendor/bin/hw/run-with-libs",
]
QESD_EXEC_REFS = [
    "vendor/bin/hw/qnextgen-api-fwk-mgr",
    "vendor/bin/hw/run-with-libs-qesd",
]
CONFIG_REFS = [
    "vendor/etc/init/uniperf-perf2-qnextgen.rc",
    "vendor/etc/init/qesdk-manager.rc",
    "vendor/etc/seccomp_policy/perf.hal.policy",
    "vendor/etc/seccomp_policy/qesdk.policy",
    "vendor/etc/vintf/manifest/vendor.qti.hardware.perf2.xml",
    "vendor/etc/vintf/manifest/vendor.xiaomi.hardware.uniperf-service.xml",
    "vendor/etc/vintf/manifest/qnextgen-api-fwk-mgr.xml",
    "vendor/etc/perf/factorsconfig.xml",
    "vendor/etc/perf/pinnerconfigstore.xml",
    "vendor/etc/perf/qapeboostsconfig.xml",
    "vendor/etc/perf/qapeconfigstore.xml",
    "vendor/etc/perf/qapegameconfig.txt",
    "vendor/etc/perf/OEM_SPECIFIC/rules",
]
ODM_CONFIG_REFS = [
    "odm/etc/MispeedDeviceConfig.json",
    "odm/etc/MispeedMapConfig.json",
    "odm/etc/UniperfHintMapsConfig.xml",
]
NEW_VENDOR_DIRS = [
    "vendor/uniperf-perf2",
    "vendor/uniperf-perf2/lib64",
    "vendor/qnextgen",
    "vendor/qnextgen/lib64",
]
PRIVATE_LIB_DIRS = [
    ("vendor/uniperf-perf2/lib64", PERF2_BINS),
    ("vendor/qnextgen/lib64", [QNEXTGEN_BIN]),
]
# Extra donor vendor libraries that are not DT_NEEDED of the main binaries but
# belong to the tested private set (uniperf client library).
EXTRA_CLOSURE_ROOTS = {
    "vendor/uniperf-perf2/lib64": ["/lib64/libuniperf_client_vendor.so"],
}

SERVICE_CONTEXTS = [
    ("vendor.qti.snapdragonServices.ISnapdragonServices/default",
     "u:object_r:vendor_hal_snapx_service:s0"),
    ("vendor.qti.qesdhalaidl.IQesdhal/default",
     "u:object_r:vendor_hal_qesdhalaidl_service:s0"),
    ("vendor.qti.hardware.perf2.IPerf/default",
     "u:object_r:hal_perf2_service:s0"),
    ("vendor.xiaomi.hardware.uniperf.IUniperf/default",
     "u:object_r:hal_uniperf_service:s0"),
]

RUNTIME_FC = [
    ("/(vendor|system/vendor)/bin/hw/vendor\\.qti\\.hardware\\.perf2-hal-service", EXEC_LABEL_PERF),
    ("/(vendor|system/vendor)/bin/hw/vendor\\.xiaomi\\.hardware\\.uniperf-service", EXEC_LABEL_PERF),
    ("/(vendor|system/vendor)/bin/hw/run-with-libs", EXEC_LABEL_PERF),
    ("/(vendor|system/vendor)/bin/hw/run-with-libs-qesd", EXEC_LABEL_QESD),
    ("/(vendor|system/vendor)/bin/hw/qnextgen-api-fwk-mgr", EXEC_LABEL_QESD),
    ("/(vendor|system/vendor)/uniperf-perf2(/.*)?", VENDOR_FILE_LABEL),
    ("/(vendor|system/vendor)/qnextgen(/.*)?", VENDOR_FILE_LABEL),
    ("/(vendor|system/vendor)/etc/init/uniperf-perf2-qnextgen\\.rc", CONFIG_LABEL),
    ("/(vendor|system/vendor)/etc/init/qesdk-manager\\.rc", CONFIG_LABEL),
    ("/(vendor|system/vendor)/etc/seccomp_policy/perf\\.hal\\.policy", CONFIG_LABEL),
    ("/(vendor|system/vendor)/etc/seccomp_policy/qesdk\\.policy", CONFIG_LABEL),
    ("/(vendor|system/vendor)/etc/vintf/manifest/vendor\\.qti\\.hardware\\.perf2\\.xml", CONFIG_LABEL),
    ("/(vendor|system/vendor)/etc/vintf/manifest/vendor\\.xiaomi\\.hardware\\.uniperf-service\\.xml", CONFIG_LABEL),
    ("/(vendor|system/vendor)/etc/vintf/manifest/qnextgen-api-fwk-mgr\\.xml", CONFIG_LABEL),
    ("/(vendor|system/vendor)/etc/perf/OEM_SPECIFIC/rules", CONFIG_LABEL),
    ("/(vendor|system/vendor)/etc/perf/qapeboostsconfig\\.xml", CONFIG_LABEL),
    ("/(vendor|system/vendor)/etc/perf/qapeconfigstore\\.xml", CONFIG_LABEL),
    ("/(vendor|system/vendor)/etc/perf/qapegameconfig\\.txt", CONFIG_LABEL),
    ("/(vendor|system/vendor)/etc/perf/factorsconfig\\.xml", CONFIG_LABEL),
    ("/(vendor|system/vendor)/etc/perf/pinnerconfigstore\\.xml", CONFIG_LABEL),
    ("/data/vendor/qesdk(/.*)?", "u:object_r:vendor_data_file:s0"),
]

# Missing service types and allow rules appended to vendor_sepolicy.cil.
# All four service types are declared in the vendor policy so the vendor CIL
# never has to reference a type owned by the donor system_ext policy.
CIL_BLOCK = [
    "(type hal_uniperf_service)",
    "(roletype object_r hal_uniperf_service)",
    "(type hal_perf2_service)",
    "(roletype object_r hal_perf2_service)",
    "(type vendor_hal_snapx_service)",
    "(roletype object_r vendor_hal_snapx_service)",
    "(type vendor_hal_qesdhalaidl_service)",
    "(roletype object_r vendor_hal_qesdhalaidl_service)",
    "(typeattributeset service_manager_type (hal_uniperf_service hal_perf2_service vendor_hal_snapx_service vendor_hal_qesdhalaidl_service))",
    "(allow vendor_hal_perf_server hal_perf2_service (service_manager (add find)))",
    "(allow vendor_hal_perf_client hal_perf2_service (service_manager (find)))",
    "(allow vendor_hal_perf_server hal_uniperf_service (service_manager (add find)))",
    "(allow vendor_hal_perf_client hal_uniperf_service (service_manager (find)))",
    "(allow audioserver_32_0 hal_uniperf_service (service_manager (find)))",
    "(allow vendor_hal_qesdhal_server vendor_hal_snapx_service (service_manager (add find)))",
    "(allow vendor_hal_qesdhal_server vendor_hal_qesdhalaidl_service (service_manager (add find)))",
    "(allow vendor_hal_qesdhal_client vendor_hal_snapx_service (service_manager (find)))",
    "(allow vendor_hal_qesdhal_client vendor_hal_qesdhalaidl_service (service_manager (find)))",
    "(allow vendor_hal_perf_default vendor_hal_snapx_service (service_manager (find)))",
    "(allow vendor_hal_perf_default vendor_hal_qesdhalaidl_service (service_manager (find)))",
    "(allow vendor_hal_perf_default vendor_hal_perf_default_exec (file (execute_no_trans)))",
    "(allow vendor_hal_qesdhal_default vendor_hal_qesdhal_default_exec (file (execute_no_trans)))",
    "(allow vendor_hal_qesdhal_default vendor_qesd_socket (sock_file (read ioctl getattr)))",
    "(allow vendor_hal_qesdhal_default vendor_data_file (dir (search read open getattr add_name remove_name write)))",
    "(allow vendor_hal_qesdhal_default vendor_data_file (file (read write open getattr create unlink rename map ioctl lock append watch watch_reads)))",
    "(allow vendor_hal_qesdhal_default vendor_hal_qesdhal_default (binder (call transfer)))",
    "(allow vendor_hal_qesdhal_default vendor_hal_qesdhal_default (fd (use)))",
    "(allow vendor_hal_perf_default vendor_hal_perf_default (binder (call transfer)))",
    "(allow vendor_hal_perf_default vendor_hal_perf_default (fd (use)))",
    "(allow vendor_hal_qesdhal_default vendor_hal_perf_default (binder (call transfer)))",
    "(allow vendor_hal_perf_default vendor_hal_qesdhal_default (binder (call transfer)))",
    "(allow vendor_hal_qesdhal_default vendor_hal_perf_default (fd (use)))",
    "(allow vendor_hal_perf_default vendor_hal_qesdhal_default (fd (use)))",
]

QESDK_RC_DISABLED = """# Disabled: replaced by the donor Android 17 qnextgen-api-fwk-mgr
# (SnapdragonServices / Qesdhal AIDL provider) staged by the port build.
"""


def escape(key):
    return ESCAPE.sub(r"\\\1", key)


def read_text(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def write_text(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def vendor_target(rel):
    """Destination path (relative to root) for a donor vendor file."""
    if rel == "/bin/qnextgen-api-fwk-mgr":
        return "vendor/bin/hw/qnextgen-api-fwk-mgr"
    return "vendor" + rel


def write_bytes(path, data, mode):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)
    os.chmod(path, mode)


def find_entry(lines, want, unescape=False):
    for idx, line in enumerate(lines):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        key = stripped.split(None, 1)[0]
        if unescape:
            key = key.replace("\\", "")
        if key == want:
            return idx, line
    return None, None


def ensure_fs_entry(root, part, rel, value):
    path = os.path.join(root, "config", part + "_fs_config")
    lines = read_text(path).splitlines() if os.path.isfile(path) else []
    key = part + "/" + rel
    idx, _ = find_entry(lines, key)
    if idx is None:
        idx, _ = find_entry(lines, "/" + key)
    if idx is not None:
        return None
    lines.append(key + " " + value)
    write_text(path, "\n".join(lines) + "\n")
    return "fs_config " + key + " = " + value


def ensure_fc_entry(root, part, rel, label):
    path = os.path.join(root, "config", part + "_file_contexts")
    lines = read_text(path).splitlines() if os.path.isfile(path) else []
    key = "/" + part + "/" + rel
    idx, _ = find_entry(lines, key, unescape=True)
    if idx is not None:
        return None
    lines.append(escape(key) + " " + label)
    write_text(path, "\n".join(lines) + "\n")
    return "file_contexts " + key + " = " + label


def update_runtime_fc(root, changed):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_file_contexts")
    if not os.path.isfile(path):
        raise SystemExit("uniperf-fix: vendor/etc/selinux/vendor_file_contexts missing")
    lines = read_text(path).splitlines()
    for pattern, label in RUNTIME_FC:
        found = False
        for line in lines:
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            parts = s.split()
            if len(parts) >= 2 and parts[0] == pattern:
                found = True
                break
        if not found:
            lines.append(pattern + " " + label)
            changed.append("vendor_file_contexts " + pattern + " = " + label)
    write_text(path, "\n".join(lines) + "\n")


def update_service_contexts(root, changed):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_service_contexts")
    if not os.path.isfile(path):
        raise SystemExit("uniperf-fix: vendor/etc/selinux/vendor_service_contexts missing")
    lines = read_text(path).splitlines()
    for name, label in SERVICE_CONTEXTS:
        found = False
        for line in lines:
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            parts = s.split()
            if parts and parts[0] == name:
                found = True
                break
        if not found:
            lines.append(name + " " + label)
            changed.append("vendor_service_contexts " + name + " = " + label)
    write_text(path, "\n".join(lines) + "\n")


def update_policy(root, changed):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_sepolicy.cil")
    if not os.path.isfile(path):
        raise SystemExit("uniperf-fix: vendor/etc/selinux/vendor_sepolicy.cil missing")
    text = read_text(path)
    missing = [line for line in CIL_BLOCK if line not in text]
    if missing:
        if text and not text.endswith("\n"):
            text += "\n"
        text += "\n".join(missing) + "\n"
        write_text(path, text)
        changed.extend("vendor_sepolicy.cil " + line for line in missing)
    for pattern in ("odm/etc/selinux/precompiled_sepolicy",
                    "odm/etc/selinux/precompiled_sepolicy.*",
                    "vendor/etc/selinux/precompiled_sepolicy",
                    "vendor/etc/selinux/precompiled_sepolicy.*"):
        for path2 in sorted(glob.glob(os.path.join(root, pattern))):
            if os.path.isfile(path2):
                os.remove(path2)
                changed.append("removed " + os.path.relpath(path2, root).replace(os.sep, "/"))


# ------------------------------------------------------------------ ELF helpers
def elf_needed(data):
    if len(data) < 64 or data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
        return []
    e_phoff = struct.unpack_from("<Q", data, 32)[0]
    e_phentsize = struct.unpack_from("<H", data, 54)[0]
    e_phnum = struct.unpack_from("<H", data, 56)[0]
    loads = []
    dynamic = None
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        if off + 56 > len(data):
            break
        p_type, _flags = struct.unpack_from("<II", data, off)
        p_offset, p_vaddr, _paddr, p_filesz, _memsz = struct.unpack_from("<QQQQQ", data, off + 8)
        if p_type == 1:
            loads.append((p_vaddr, p_offset, p_filesz))
        elif p_type == 2:
            dynamic = (p_offset, p_filesz)
    if dynamic is None:
        return []
    entries = []
    strtab = None
    off, end = dynamic[0], dynamic[0] + dynamic[1]
    while off + 16 <= end and off + 16 <= len(data):
        tag, val = struct.unpack_from("<QQ", data, off)
        off += 16
        if tag == 0:
            break
        if tag == 1:
            entries.append(val)
        elif tag == 5:
            strtab = val
    if strtab is None:
        return []

    def vaddr_to_off(addr):
        for v, o, sz in loads:
            if v <= addr < v + sz:
                return o + (addr - v)
        return None

    so = vaddr_to_off(strtab)
    if so is None:
        return []
    out = []
    for ne in entries:
        pos = so + ne
        if pos >= len(data):
            continue
        z = data.find(b"\0", pos)
        if z < 0:
            continue
        out.append(data[pos:z].decode("utf-8", "replace"))
    return out


# ------------------------------------------------------------------ donor access
class DonorImage:
    """Read files from a donor partition image (EROFS/ext4) or a directory."""

    def __init__(self, path, dump_erofs="", extract_erofs="", imgextractor="", workdir=None):
        self.path = path
        self.dump_erofs = dump_erofs
        self.extract_erofs = extract_erofs
        self.imgextractor = imgextractor
        self.workdir = workdir
        self._ext4_root = None
        self.kind = "missing"
        if not path:
            return
        if os.path.isdir(path):
            self.kind = "dir"
            return
        if not os.path.isfile(path):
            return
        with open(path, "rb") as f:
            f.seek(1024)
            magic = f.read(4)
            if magic == b"\xe2\xe1\xf5\xe0":
                self.kind = "erofs"
                return
            f.seek(1080)
            if f.read(2) == b"\x53\xef":
                self.kind = "ext4"
                return
        self.kind = "unknown"

    def _resolve_dump_erofs(self):
        if self.dump_erofs and os.path.exists(self.dump_erofs):
            return self.dump_erofs
        if self.extract_erofs:
            cand = os.path.join(os.path.dirname(self.extract_erofs), "dump.erofs")
            if os.path.exists(cand):
                return cand
        for cand in (shutil.which("dump.erofs"), "/usr/bin/dump.erofs"):
            if cand and os.path.exists(cand):
                return cand
        return ""

    def _extract_ext4(self):
        if self._ext4_root is not None:
            return self._ext4_root
        if self.workdir is None:
            raise RuntimeError("no work dir for ext4 donor extraction")
        root = tempfile.mkdtemp(prefix="donor_fs_", dir=self.workdir)
        self._ext4_root = root
        debugfs = shutil.which("debugfs")
        if debugfs:
            return root
        if not self.imgextractor or not os.path.isfile(self.imgextractor):
            raise RuntimeError("ext4 donor image needs debugfs or imgextractor.py")
        r = subprocess.run(["python3", self.imgextractor, self.path, root],
                           capture_output=True, text=True)
        if r.returncode != 0:
            raise RuntimeError("imgextractor failed for %s: %s" % (self.path, r.stderr[-500:]))
        return root

    def get(self, relpath):
        if self.kind == "dir":
            p = os.path.join(self.path, relpath.lstrip("/"))
            if not os.path.isfile(p):
                return None
            with open(p, "rb") as f:
                return f.read()
        if self.kind == "erofs":
            tool = self._resolve_dump_erofs()
            if not tool:
                raise RuntimeError("dump.erofs not found for EROFS donor image")
            r = subprocess.run([tool, "--path=" + relpath, "--cat", self.path],
                               capture_output=True)
            if r.returncode != 0 or not r.stdout:
                return None
            return r.stdout
        if self.kind == "ext4":
            debugfs = shutil.which("debugfs")
            if debugfs:
                fd, tmp = tempfile.mkstemp(dir=self.workdir)
                os.close(fd)
                os.unlink(tmp)
                r = subprocess.run([debugfs, "-R", "dump %s %s" % (relpath, tmp), self.path],
                                   capture_output=True)
                if r.returncode != 0 or not os.path.isfile(tmp):
                    if os.path.exists(tmp):
                        os.unlink(tmp)
                    return None
                with open(tmp, "rb") as f:
                    data = f.read()
                os.unlink(tmp)
                return data
            root = self._extract_ext4()
            # imgextractor may place files under <root>/<partition>/... or directly
            for base in (root, os.path.join(root, os.path.basename(self.path).split(".")[0])):
                p = os.path.join(base, relpath.lstrip("/"))
                if os.path.isfile(p):
                    with open(p, "rb") as f:
                        return f.read()
            return None
        return None

    def cleanup(self):
        if self._ext4_root and os.path.isdir(self._ext4_root):
            shutil.rmtree(self._ext4_root, ignore_errors=True)
            self._ext4_root = None


def system_lib_bytes(system_libs, name):
    if not system_libs:
        return None
    for base in system_libs.split(":"):
        if not base:
            continue
        p = os.path.join(base, name)
        if os.path.isfile(p):
            with open(p, "rb") as f:
                return f.read()
    return None


def resolve_closure(roots, vendor, system_libs):
    """Return {libname: bytes} for DT_NEEDED closure (donor vendor + non-LLNDK system)."""
    closure = {}
    seen = set()
    todo = list(roots)
    missing = []
    while todo:
        data = todo.pop()
        for dep in elf_needed(data):
            if dep in seen:
                continue
            seen.add(dep)
            b = vendor.get("/lib64/" + dep)
            if b is None and dep not in STANDARD_SYSTEM_LIBS:
                b = system_lib_bytes(system_libs, dep)
            if b is not None:
                closure[dep] = b
                todo.append(b)
            elif dep not in STANDARD_SYSTEM_LIBS:
                missing.append(dep)
    if missing:
        raise RuntimeError("unresolved DT_NEEDED for donor closure: " + ", ".join(sorted(set(missing))))
    return closure


# ------------------------------------------------------------------ main steps
def apply_labels(root, changed):
    # directories first
    for d in NEW_VENDOR_DIRS:
        rel = d[len("vendor/"):]
        res = ensure_fs_entry(root, "vendor", rel, "0 0 0755")
        if res:
            changed.append(res)
        res = ensure_fc_entry(root, "vendor", rel, VENDOR_FILE_LABEL)
        if res:
            changed.append(res)
    for rel in PERF_EXEC_REFS:
        inner = rel[len("vendor/"):]
        res = ensure_fs_entry(root, "vendor", inner, "0 2000 0755")
        if res:
            changed.append(res)
        res = ensure_fc_entry(root, "vendor", inner, EXEC_LABEL_PERF)
        if res:
            changed.append(res)
    for rel in QESD_EXEC_REFS:
        inner = rel[len("vendor/"):]
        res = ensure_fs_entry(root, "vendor", inner, "0 2000 0755")
        if res:
            changed.append(res)
        res = ensure_fc_entry(root, "vendor", inner, EXEC_LABEL_QESD)
        if res:
            changed.append(res)
    for rel in CONFIG_REFS:
        inner = rel[len("vendor/"):]
        res = ensure_fs_entry(root, "vendor", inner, "0 0 0644")
        if res:
            changed.append(res)
        res = ensure_fc_entry(root, "vendor", inner, CONFIG_LABEL)
        if res:
            changed.append(res)
    for rel in ODM_CONFIG_REFS:
        inner = rel[len("odm/"):]
        res = ensure_fs_entry(root, "odm", inner, "0 0 0644")
        if res:
            changed.append(res)
        res = ensure_fc_entry(root, "odm", inner, CONFIG_LABEL)
        if res:
            changed.append(res)
    # private libs
    for libdir, _ in PRIVATE_LIB_DIRS:
        inner = libdir[len("vendor/"):]
        full = os.path.join(root, libdir)
        for name in sorted(os.listdir(full)) if os.path.isdir(full) else []:
            if not name.endswith(".so"):
                continue
            rel = inner + "/" + name
            res = ensure_fs_entry(root, "vendor", rel, "0 0 0644")
            if res:
                changed.append(res)
            res = ensure_fc_entry(root, "vendor", rel, VENDOR_FILE_LABEL)
            if res:
                changed.append(res)


def extract_donor(root, args, changed):
    vendor = DonorImage(args.donor_vendor, args.dump_erofs, args.extract_erofs,
                        args.imgextractor, args.workdir)
    odm = DonorImage(args.donor_odm, args.dump_erofs, args.extract_erofs,
                     args.imgextractor, args.workdir)
    try:
        if vendor.kind not in ("erofs", "ext4", "dir") or odm.kind not in ("erofs", "ext4", "dir"):
            return False, "donor vendor/odm image missing (vendor=%s odm=%s)" % (vendor.kind, odm.kind)
        # Require the three AIDL services to be present before touching the tree.
        missing = [p for p in REQUIRED_DONOR_BINS if vendor.get(p) is None]
        if missing:
            return False, "donor vendor has no " + ", ".join(missing)
        missing_odm = [p for p in ODM_COPY if odm.get(p) is None]
        if missing_odm:
            return False, "donor odm has no " + ", ".join(missing_odm)

        for rel in VENDOR_COPY:
            data = vendor.get(rel)
            if data is None:
                raise RuntimeError("donor vendor is missing " + rel)
            mode = 0o755 if rel.startswith("/bin/") else 0o644
            write_bytes(os.path.join(root, vendor_target(rel)), data, mode)
            changed.append("extracted vendor" + rel)
        for rel in ODM_COPY:
            data = odm.get(rel)
            write_bytes(os.path.join(root, "odm", rel.lstrip("/")), data, 0o644)
            changed.append("extracted odm" + rel)

        vendor_cache = {}
        for libdir, roots in PRIVATE_LIB_DIRS:
            root_blobs = []
            for rel in roots + EXTRA_CLOSURE_ROOTS.get(libdir, []):
                b = vendor.get(rel)
                if b is None:
                    raise RuntimeError("donor vendor is missing " + rel)
                root_blobs.append(b)
            closure = resolve_closure(root_blobs, _CachedVendor(vendor, vendor_cache),
                                      args.donor_system_libs)
            for rel in EXTRA_CLOSURE_ROOTS.get(libdir, []):
                b = vendor.get(rel)
                if b is not None:
                    closure.setdefault(os.path.basename(rel), b)
            dst = os.path.join(root, libdir)
            if os.path.isdir(dst):
                for old in glob.glob(os.path.join(dst, "*.so")):
                    os.remove(old)
            os.makedirs(dst, exist_ok=True)
            for name, data in sorted(closure.items()):
                write_bytes(os.path.join(dst, name), data, 0o644)
            changed.append("extracted %d private libs into %s" % (len(closure), libdir))
        return True, ""
    finally:
        vendor.cleanup()
        odm.cleanup()


class _CachedVendor:
    def __init__(self, donor, cache):
        self.donor = donor
        self.cache = cache

    def get(self, path):
        if path not in self.cache:
            self.cache[path] = self.donor.get(path)
        return self.cache[path]


def prepare_tree(root, skip_extract, args, changed):
    # Copy the in-tree launcher to its qesdhal-labelled path.
    launcher = os.path.join(root, "vendor", "bin", "hw", "run-with-libs")
    if not os.path.isfile(launcher):
        raise SystemExit("uniperf-fix: missing vendor/bin/hw/run-with-libs (devices/marble/vendor)")
    qesd_launcher = os.path.join(root, "vendor", "bin", "hw", "run-with-libs-qesd")
    launcher_bytes = open(launcher, "rb").read()
    old_bytes = open(qesd_launcher, "rb").read() if os.path.isfile(qesd_launcher) else None
    if old_bytes != launcher_bytes:
        shutil.copyfile(launcher, qesd_launcher)
        os.chmod(qesd_launcher, 0o755)
        changed.append("created vendor/bin/hw/run-with-libs-qesd")
    # Disable the base qesdk-manager service; qnextgen takes over socket qesd.
    rc = os.path.join(root, "vendor", "etc", "init", "qesdk-manager.rc")
    old_rc = read_text(rc) if os.path.isfile(rc) else None
    if old_rc != QESDK_RC_DISABLED:
        write_text(rc, QESDK_RC_DISABLED)
        changed.append("disabled vendor/etc/init/qesdk-manager.rc")

    if skip_extract:
        # Validate that the files expected from donor extraction are present.
        required = [
            "vendor/bin/hw/vendor.qti.hardware.perf2-hal-service",
            "vendor/bin/hw/vendor.xiaomi.hardware.uniperf-service",
            "vendor/bin/hw/qnextgen-api-fwk-mgr",
            "vendor/etc/init/uniperf-perf2-qnextgen.rc",
        ] + [r for r in CONFIG_REFS if r.startswith("vendor/")] + ODM_CONFIG_REFS
        missing = [r for r in required if not os.path.isfile(os.path.join(root, r))]
        for libdir, _ in PRIVATE_LIB_DIRS:
            if not os.path.isdir(os.path.join(root, libdir)) or \
               not any(n.endswith(".so") for n in os.listdir(os.path.join(root, libdir))):
                missing.append(libdir + "/*.so")
        if missing:
            raise SystemExit("uniperf-fix: missing files: " + ", ".join(missing))


def main(argv):
    p = argparse.ArgumentParser(add_help=True)
    p.add_argument("root")
    p.add_argument("--donor-vendor", default="")
    p.add_argument("--donor-odm", default="")
    p.add_argument("--donor-system-libs", default="")
    p.add_argument("--dump-erofs", default="")
    p.add_argument("--extract-erofs", default="")
    p.add_argument("--imgextractor", default="")
    p.add_argument("--workdir", default="")
    p.add_argument("--skip-extract", action="store_true")
    args = p.parse_args(argv[1:])
    root = args.root
    if not os.path.isdir(os.path.join(root, "vendor")):
        print("uniperf-fix: %s/vendor missing" % root, file=sys.stderr)
        return 2

    changed = []
    if not args.skip_extract:
        try:
            ok, reason = extract_donor(root, args, changed)
        except Exception as e:
            print("uniperf-fix: extraction failed: %s" % e, file=sys.stderr)
            return 1
        if not ok:
            print("uniperf-fix: skipped: " + reason)
            # apply_device_files may already have copied our service rc; remove it
            # so init does not try to start missing services on an unsupported donor.
            rc = os.path.join(root, "vendor", "etc", "init", "uniperf-perf2-qnextgen.rc")
            if os.path.isfile(rc):
                os.remove(rc)
                print("uniperf-fix: removed vendor/etc/init/uniperf-perf2-qnextgen.rc")
            return 0

    try:
        prepare_tree(root, args.skip_extract, args, changed)
    except SystemExit as e:
        print(str(e), file=sys.stderr)
        return 1

    apply_labels(root, changed)
    update_runtime_fc(root, changed)
    update_service_contexts(root, changed)
    update_policy(root, changed)

    for line in changed:
        print("uniperf-fix: " + line)
    if not changed:
        print("uniperf-fix: vendor tree already prepared")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
