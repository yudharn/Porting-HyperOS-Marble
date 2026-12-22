#!/usr/bin/env python3
"""Allow platform and vendor app domains to find HyperOSCustFeatureResolve.

The A17 donor framework registers the HyperOSCustFeatureResolve Binder
service from system_server and labels it hyperos_cust_feature_resolve_service
in system_ext.  system_ext_sepolicy.cil only grants find to
untrusted_app_all, so the remaining platform/vendor processes get
"avc: denied { find }", ServiceManager.getService() returns null and every
HyperOSCustFeatureResolve.get* call logs an NPE before falling back to its
default value.

Append the missing narrow service_manager find rules to
system_ext/etc/selinux/system_ext_sepolicy.cil and drop stale precompiled
policies so init compiles the updated CIL.

Usage: cust_feature_resolve_fix.py <port_root>
"""
import glob
import os
import re
import sys

SERVICE_TYPE = "hyperos_cust_feature_resolve_service"
DOMAINS = (
    "mediaprovider",
    "mediaprovider_app",
    "network_stack",
    "secure_element",
    "cameramind_app",
    "mosey_app",
    "rkpdapp",
    "vendor_qti_embmssl_app",
    "vendor_wlc_app",
    "vendor_qtidataservices_app",
    "vendor_qcc_app",
    "vendor_qti_poweroffalarm_app",
    "vendor_timeservice_app",
    "vendor_location_app",
    "vendor_powermodule_app",
    "vendor_xpanprovider_app",
)
TYPE_RE = re.compile(r"^\(type\s+%s(?:\s|\))" % re.escape(SERVICE_TYPE), re.MULTILINE)
PRECOMPILED_GLOBS = (
    "vendor/etc/selinux/precompiled_sepolicy",
    "vendor/etc/selinux/precompiled_sepolicy.*",
    "odm/etc/selinux/precompiled_sepolicy",
    "odm/etc/selinux/precompiled_sepolicy.*",
    "system/etc/selinux/precompiled_sepolicy",
    "system/etc/selinux/precompiled_sepolicy.*",
    "system_ext/etc/selinux/precompiled_sepolicy",
    "system_ext/etc/selinux/precompiled_sepolicy.*",
)


def read_text(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def write_text(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def rule_re(domain):
    return re.compile(
        r"^\(\s*allow\s+%s\s+%s\s+\(service_manager\s+\(find\)\)\)\s*$"
        % (re.escape(domain), re.escape(SERVICE_TYPE)),
        re.MULTILINE,
    )


def update_policy(root):
    path = os.path.join(root, "system_ext", "etc", "selinux", "system_ext_sepolicy.cil")
    if not os.path.isfile(path):
        print("cust-feature-fix: system_ext/etc/selinux/system_ext_sepolicy.cil missing, skipped")
        return []
    text = read_text(path)
    if not TYPE_RE.search(text):
        print("cust-feature-fix: %s type not in system_ext policy, skipped" % SERVICE_TYPE)
        return []

    missing = []
    missing_domains = []
    for domain in DOMAINS:
        if not rule_re(domain).search(text):
            missing_domains.append(domain)
            missing.append("(allow %s %s (service_manager (find)))" % (domain, SERVICE_TYPE))

    changed = []
    if missing:
        if not text.endswith("\n"):
            text += "\n"
        text += "\n".join(missing) + "\n"
        write_text(path, text)
        changed.append("system_ext_sepolicy.cil += %d allow find rule(s): %s"
                       % (len(missing_domains), ", ".join(missing_domains)))

    # A stale precompiled policy (built before the rules were added) would be
    # loaded when its SHA check matches; drop it so init compiles the CIL.
    for pattern in PRECOMPILED_GLOBS:
        for path2 in sorted(glob.glob(os.path.join(root, pattern))):
            if os.path.isfile(path2):
                os.remove(path2)
                changed.append("removed " + os.path.relpath(path2, root).replace(os.sep, "/"))
    if not changed:
        print("cust-feature-fix: system_ext sepolicy already prepared")
    return changed


def main(argv):
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    changed = update_policy(argv[1])
    for line in changed:
        print("cust-feature-fix: " + line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
