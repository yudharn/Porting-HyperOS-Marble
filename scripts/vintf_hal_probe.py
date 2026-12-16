#!/usr/bin/env python3
"""vintf_hal_probe.py DIR [DIR ...]

Prints every HAL instance declared in the VINTF manifests under DIR, in the form the
framework uses for ServiceManager.isDeclared(), one per line:

  android.hardware.vibrator.IVibrator/default      (AIDL)
  android.hardware.ir@1.0::IConsumerIr/default     (HIDL)

Both fqname styles are handled:
  <hal format="aidl"><name>android.hardware.vibrator</name><fqname>IVibrator/default</fqname></hal>
  <hal format="hidl"><name>android.hardware.ir</name><version>1.0</version>
       <interface><name>IConsumerIr</name><instance>default</instance></interface></hal>

Compatibility matrices (*matrix*, *compatibility*) are skipped: they list what the
image requires, not what it declares. Unreadable or non-manifest XML is skipped
silently, because a vendor image carries many other files under vintf/.
"""
import glob
import os
import sys
import xml.etree.ElementTree as ET


def manifests(dirs):
    for d in dirs:
        if not os.path.isdir(d):
            continue
        for p in glob.glob(os.path.join(d, "**", "*.xml"), recursive=True):
            b = os.path.basename(p).lower()
            if "matrix" in b or "compatibility" in b:
                continue
            yield p


def emit(path, out):
    try:
        root = ET.parse(path).getroot()
    except (ET.ParseError, OSError):
        return
    if not root.tag.endswith("manifest"):
        return
    for hal in root.iter("hal"):
        fmt = (hal.get("format") or "hidl").strip().lower()
        name = (hal.findtext("name") or "").strip()
        if not name:
            continue
        for fq in hal.findall("fqname"):
            v = (fq.text or "").strip()
            if not v:
                continue
            if fmt == "aidl":
                out.append("%s.%s" % (name, v))
            elif v.startswith("@"):
                out.append("%s%s" % (name, v))
            else:
                out.append("%s.%s" % (name, v))
        ver = (hal.findtext("version") or "").strip()
        for itf in hal.findall("interface"):
            iname = (itf.findtext("name") or "").strip()
            if not iname:
                continue
            for inst in itf.findall("instance"):
                iv = (inst.text or "").strip()
                if iv:
                    out.append("%s@%s::%s/%s" % (name, ver or "1.0", iname, iv))


def main():
    if len(sys.argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    out = []
    for p in manifests(sys.argv[1:]):
        emit(p, out)
    for line in sorted(set(out)):
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
