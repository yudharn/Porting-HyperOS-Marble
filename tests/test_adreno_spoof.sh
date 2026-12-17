#!/usr/bin/env bash
# Regression test for the Melt-Rebase "Disguised the GPU model as Adreno830v2"
# option: scripts/dtb_patch.py edits qcom,gpu-model in a DTB and port.sh applies
# it to the base vendor_boot dtb (patch_vendor_boot).
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

# Build a small valid FDT with a real /soc/qcom,kgsl-3d0@3d00000/qcom,gpu-model
# property, matching the marble vendor_boot dtb shape.
mkdtb() { # output value
    python3 - "$1" "$2" <<'PY'
import struct, sys

out, value = sys.argv[1], sys.argv[2]

def align4(b):
    return b + b"\0" * ((-len(b)) % 4)

def prop(strings, name, data):
    if name not in strings:
        strings[name] = sum(len(k.encode()) + 1 for k in strings)
    return struct.pack(">III", 3, len(data), strings[name]) + align4(data)

def node(name):
    return struct.pack(">I", 1) + align4(name.encode() + b"\0")

def endnode():
    return struct.pack(">I", 2)

strings = {}
s = b""
s += node("")
s += prop(strings, "model", b"Qualcomm Technologies, Inc. Ukee SoC\0")
s += node("soc")
s += node("qcom,kgsl-3d0@3d00000")
s += prop(strings, "qcom,gpu-model", value.encode() + b"\0")
s += prop(strings, "qcom,chipid", struct.pack(">I", 0x07030002))
s += endnode()
s += endnode()
s += endnode()
s += struct.pack(">I", 9)  # FDT_END

strtab = b"".join(k.encode() + b"\0" for k in strings)
off_struct = 40 + 16
off_strings = off_struct + len(s)
total = off_strings + len(strtab)
hdr = struct.pack(">10I", 0xD00DFEED, total, off_struct, off_strings, 40,
                  17, 16, 0, len(strtab), len(s))
open(out, "wb").write(hdr + b"\0" * 16 + s + strtab)
PY
}

node="/soc/qcom,kgsl-3d0@3d00000"
mkdtb "$work/dtb" "Adreno725v1"
orig_size=$(stat -c%s "$work/dtb")

python3 "$repo/scripts/dtb_patch.py" --file "$work/dtb" --node "$node" \
    --prop qcom,gpu-model --value Adreno830v2 > "$work/out1" 2>&1
check "dtb_patch replaces the GPU model" grep -q 'Adreno830v2 (was Adreno725v1)' "$work/out1"
check "same-length edit keeps the DTB size" test "$(stat -c%s "$work/dtb")" -eq "$orig_size"
check "new value is in the file" grep -aq 'Adreno830v2' "$work/dtb"
check "old value is gone" bash -c "! grep -aq 'Adreno725v1' '$work/dtb'"

python3 "$repo/scripts/dtb_patch.py" --file "$work/dtb" --node "$node" \
    --prop qcom,gpu-model --value Adreno830v2 > "$work/out2" 2>&1
check "second run is idempotent" grep -q 'already qcom,gpu-model = Adreno830v2' "$work/out2"

# A different value length rebuilds the structure block and keeps the rest.
python3 "$repo/scripts/dtb_patch.py" --file "$work/dtb" --node "$node" \
    --prop qcom,gpu-model --value Adreno830v2-longer > "$work/out3" 2>&1
check "longer value rewrites the DTB" grep -q 'Adreno830v2-longer' "$work/out3"
check "rewritten DTB still parses" bash -c "python3 '$repo/scripts/dtb_patch.py' --file '$work/dtb' --node '$node' --prop qcom,gpu-model --value Adreno830v2-longer | grep -q 'already'"
check "other properties survive the rewrite" bash -c "python3 - <<'PY'
import sys
sys.path.insert(0, '$repo/scripts')
import dtb_patch
raw = open('$work/dtb', 'rb').read()
assert dtb_patch.find_prop(raw, '/', 'model')[0][2].startswith(b'Qualcomm')
assert dtb_patch.find_prop(raw, '$node', 'qcom,chipid')[0][2] == b'\x07\x03\x00\x02'
PY"

mkdtb "$work/bad" "Adreno725v1"
check "missing node fails loudly" bash -c "! python3 '$repo/scripts/dtb_patch.py' --file '$work/bad' --node /soc/nope --prop qcom,gpu-model --value X"
check "missing property fails loudly" bash -c "! python3 '$repo/scripts/dtb_patch.py' --file '$work/bad' --node '$node' --prop qcom,nope --value X"

# port.sh wiring + a mocked vendor_boot run
check "port.sh defaults ADRENO_SPOOF off" grep -q '^ADRENO_SPOOF=${ADRENO_SPOOF:-false}' "$repo/scripts/port.sh"
check "workflow exposes adreno_spoof (default false) within 25 inputs" python3 - "$repo/.github/workflows/port-hyperos.yml" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
block = t.split("  workflow_dispatch:", 1)[1].split("\npermissions:", 1)[0]
names = re.findall(r"^      ([a-zA-Z0-9_]+):", block, re.M)
assert len(names) <= 25, "workflow inputs = %d: %s" % (len(names), names)
assert "adreno_spoof" in names
m = re.search(r"^      adreno_spoof:\n(.*?)(?=^      \S|\Z)", block, re.M | re.S)
assert m, "no adreno_spoof input block"
assert "default: false" in m.group(1) and "type: boolean" in m.group(1)
assert "ADRENO_SPOOF: ${{ inputs.adreno_spoof && 'true' || 'false' }}" in t
assert 'ADRENO_SPOOF: "true"' not in t
PY
check "patch_vendor_boot runs dtb_patch.py on the dtb" \
    grep -q 'dtb_patch.py" --file dtb' "$repo/scripts/port.sh"

mkdir -p "$work/bin" "$work/vb"
cat > "$work/bin/magiskboot" <<'SH'
#!/usr/bin/env bash
set -e
cmd=$1; shift
case $cmd in
  unpack)
    cp "$FAKE_DTB" dtb
    : > ramdisk.cpio
    ;;
  decompress) exit 0 ;;
  cpio)
    if [[ ${2:-} == extract ]]; then printf '#!/system/bin\n' > fstab.qcom; fi
    ;;
  repack)
    cp dtb "$2"
    ;;
esac
SH
chmod +x "$work/bin/magiskboot"
export PATH="$work/bin:$PATH"

is_true() { [[ ${1,,} == true || $1 == 1 || ${1,,} == yes ]]; }
die() { echo "DIE $*" >&2; exit 1; }
log() { printf 'LOG %s\n' "$*"; }
ok()  { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
patch_fstab_file() { :; }
eval "$(sed -n '/^patch_vendor_boot()/,/^}/p' "$repo/scripts/port.sh")"
export SCRIPT_DIR="$repo/scripts"

mkdtb "$work/orig.dtb" "Adreno725v1"
mkdir -p "$work/case1"
B_IMG="$work/case1" WORK="$work/case1/work"
mkdir -p "$WORK"
printf 'fake-vendor-boot' > "$B_IMG/vendor_boot.img"
FAKE_DTB="$work/orig.dtb" ADRENO_SPOOF=true patch_vendor_boot > "$work/case1.out" 2>&1
check "vendor_boot is repacked with Adreno830v2" grep -aq 'Adreno830v2' "$B_IMG/vendor_boot.img"
check "vendor_boot log mentions both patches" grep -q 'first-stage fstab patched, Adreno830v2 spoof applied' "$work/case1.out"

mkdir -p "$work/case2"
B_IMG="$work/case2" WORK="$work/case2/work"
mkdir -p "$WORK"
printf 'fake-vendor-boot' > "$B_IMG/vendor_boot.img"
FAKE_DTB="$work/orig.dtb" ADRENO_SPOOF=false patch_vendor_boot > "$work/case2.out" 2>&1
check "ADRENO_SPOOF=false keeps the base GPU model" grep -aq 'Adreno725v1' "$B_IMG/vendor_boot.img"
check "ADRENO_SPOOF=false does not spoof" bash -c "! grep -aq 'Adreno830v2' '$B_IMG/vendor_boot.img'"

exit "$fail"
