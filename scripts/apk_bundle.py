#!/usr/bin/env python3
"""apk_bundle.py <src> <outdir> <name>

plain APK          -> <outdir>/<name>.apk
bundle (.apkm/.apks/.xapk) -> the base becomes <outdir>/<name>.apk, splits (split_*.apk / config.*.apk) are
copied as-is. Splits must be installed together with the base: e.g. Chrome has requiredSplitTypes
(split_chrome + split_on_demand), without them PackageManager rejects the package.
Prints: "apk" | "bundle <split count>" | "invalid"
"""
import os
import shutil
import sys
import zipfile


def main():
    src, out, name = sys.argv[1:4]
    try:
        z = zipfile.ZipFile(src)
    except Exception:
        print("invalid")
        return
    os.makedirs(out, exist_ok=True)
    names = z.namelist()
    if "AndroidManifest.xml" in names:
        shutil.copyfile(src, os.path.join(out, name + ".apk"))
        print("apk")
        return
    apks = [n for n in names if "/" not in n and n.endswith(".apk")]
    base = "base.apk" if "base.apk" in apks else next(
        (n for n in apks if not n.startswith(("split_", "config."))), None)
    if not base:
        print("invalid")
        return
    for n in apks:
        with open(os.path.join(out, name + ".apk" if n == base else n), "wb") as f:
            f.write(z.read(n))
    print("bundle %d" % (len(apks) - 1))


if __name__ == "__main__":
    main()
