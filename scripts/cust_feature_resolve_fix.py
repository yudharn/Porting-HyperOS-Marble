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
system_ext/etc/selinux/system_ext_sepolicy.cil, but only for domains that are
actually declared in a policy CIL file from the base vendor/odm or port
system/system_ext/product trees. A domain from the original donor logcat list
can be absent on another donor; an allow rule for an undeclared type makes
secilc fail and bootloops the port. Then drop stale precompiled policies from
both trees so init compiles the updated CIL.

Usage: cust_feature_resolve_fix.py <base_fs_root> <port_fs_root>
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
TYPE_DECL_RE = re.compile(r"\(\s*(?:type|typealias|typeattribute)\s+([A-Za-z0-9_.]+)")
PRECOMPILED_GLOBS = (
    "vendor/etc/selinux/precompiled_sepolicy",
    "vendor/etc/selinux/precompiled_sepolicy.*",
    "odm/etc/selinux/precompiled_sepolicy",
    "odm/etc/selinux/precompiled_sepolicy.*",
    "system/etc/selinux/precompiled_sepolicy",
    "system/etc/selinux/precompiled_sepolicy.*",
    "system/system/etc/selinux/precompiled_sepolicy",
    "system/system/etc/selinux/precompiled_sepolicy.*",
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


def cil_files(base_root, port_root):
    out = []
    for root, subdirs in (
        (base_root, ("vendor/etc/selinux", "odm/etc/selinux")),
        (port_root, (
            "system_ext/etc/selinux",
            "system/system/etc/selinux",
            "product/etc/selinux",
            "vendor/etc/selinux",
            "odm/etc/selinux",
        )),
    ):
        for sub in subdirs:
            out.extend(sorted(glob.glob(os.path.join(root, sub, "*.cil"))))
    return out


def declared_names(paths):
    names = set()
    for path in paths:
        for match in TYPE_DECL_RE.finditer(read_text(path)):
            names.add(match.group(1))
    return names


def update_policy(base_root, port_root):
    path = os.path.join(port_root, "system_ext", "etc", "selinux",
                        "system_ext_sepolicy.cil")
    if not os.path.isfile(path):
        print("cust-feature-fix: system_ext/etc/selinux/system_ext_sepolicy.cil missing, skipped")
        return []
    text = read_text(path)
    if not TYPE_RE.search(text):
        print("cust-feature-fix: %s type not in system_ext policy, skipped" % SERVICE_TYPE)
        return []

    declared = declared_names(cil_files(base_root, port_root))
    missing = []
    missing_domains = []
    omitted = []
    for domain in DOMAINS:
        if rule_re(domain).search(text):
            continue
        if domain not in declared:
            omitted.append(domain)
            continue
        missing_domains.append(domain)
        missing.append("(allow %s %s (service_manager (find)))" % (domain, SERVICE_TYPE))
    if omitted:
        print("cust-feature-fix: omitted %d domain(s) not declared in the policy: %s"
              % (len(omitted), ", ".join(omitted)))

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
    # Base vendor/odm and port system/system_ext live in different trees.
    roots = [base_root] if base_root == port_root else [base_root, port_root]
    for root in roots:
        for pattern in PRECOMPILED_GLOBS:
            for path2 in sorted(glob.glob(os.path.join(root, pattern))):
                if os.path.isfile(path2):
                    os.remove(path2)
                    changed.append("removed " + os.path.relpath(path2, root).replace(os.sep, "/"))
    if not changed:
        print("cust-feature-fix: system_ext sepolicy already prepared")
    return changed


def main(argv):
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    changed = update_policy(argv[1], argv[2])
    for line in changed:
        print("cust-feature-fix: " + line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
