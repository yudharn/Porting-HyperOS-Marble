#!/usr/bin/env python3
"""Allow the A17 GMS core domain to use the stock HIDL QSPM HAL.

The base (marble) vendor policy lists the QSPM HIDL clients in the
vendor_hal_qspmhal_client attribute, but only for the domains known to the
base vendor policy: gmscore_app_32_0 is absent and only has dontaudit rules.
On an A17 donor GMS runs in gmscore_app and libadreno_app_profiles.so (which
talks to vendor.qti.qspmhal@1.0::IQspmhal over HIDL, already running on the
base vendor) is denied hwservicemanager find, so it logs:

    Adreno-AppProfiles: Could not find QSPM HAL service.
    Skipping adreno profile processing.

Add gmscore_app_32_0 to vendor_hal_qspmhal_client so the existing hal_client
allow rules (hwservice_manager find, binder call/transfer, fd use) apply and
the neverallow excludes the new client. The stale precompiled policy is
removed so init compiles the updated CIL instead of loading a policy that
predates the rule.

Usage: qspm_fix.py <base_fs_root>
"""
import glob
import os
import re
import sys

ATTR_RE = re.compile(
    r"^\(typeattributeset\s+vendor_hal_qspmhal_client\s+\(([^()]*)\)\)\s*$",
    re.MULTILINE,
)


def read_text(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def write_text(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def update_policy(root):
    path = os.path.join(root, "vendor", "etc", "selinux", "vendor_sepolicy.cil")
    if not os.path.isfile(path):
        raise SystemExit("qspm-fix: vendor/etc/selinux/vendor_sepolicy.cil missing")
    text = read_text(path)
    match = ATTR_RE.search(text)
    if match is None:
        print("qspm-fix: vendor_hal_qspmhal_client not found, skipped")
        return []

    clients = match.group(1).split()
    if "gmscore_app_32_0" in clients:
        print("qspm-fix: vendor tree already prepared")
        return []

    clients.append("gmscore_app_32_0")
    line = "(typeattributeset vendor_hal_qspmhal_client (" + " ".join(clients) + "))"
    text = text[:match.start()] + line + text[match.end():]
    if not text.endswith("\n"):
        text += "\n"
    write_text(path, text)
    changed = ["vendor_sepolicy.cil vendor_hal_qspmhal_client += gmscore_app_32_0"]

    # A stale precompiled policy (built before the rule was added) would be
    # loaded when its SHA check matches; drop it so init compiles the CIL.
    for pattern in ("odm/etc/selinux/precompiled_sepolicy",
                    "odm/etc/selinux/precompiled_sepolicy.*",
                    "vendor/etc/selinux/precompiled_sepolicy",
                    "vendor/etc/selinux/precompiled_sepolicy.*"):
        for path2 in sorted(glob.glob(os.path.join(root, pattern))):
            if os.path.isfile(path2):
                os.remove(path2)
                changed.append("removed " + os.path.relpath(path2, root).replace(os.sep, "/"))
    return changed


def main(argv):
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    changed = update_policy(argv[1])
    for line in changed:
        print("qspm-fix: " + line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
