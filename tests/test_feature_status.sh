#!/usr/bin/env bash
# Documentation coverage check for the requested HyperOS 4 marble feature list.
# Every requested item must be documented honestly in README.md, including the
# known gaps, instead of silently overclaiming features that are not bundled.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
readme="$repo/README.md"

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

check "README has the requested feature status section" \
    grep -q 'Requested features and current status' "$readme"

for phrase in \
    'Fully decrypted' \
    'Debloated' \
    'Accessibility' \
    'Disabled Flag Secure' \
    'Revived Installer' \
    'XAPK' \
    'Joyose Peace' \
    'Google Play Store' \
    'Global Calendar' \
    'delayed notifications' \
    'Mi Share' \
    'IR Remote' \
    'Theme' \
    'fingerprint' \
    'Screenshot' \
    'App Vault' \
    'VoLTE' \
    'Extra Dim' \
    'corner-radius' \
    'Enhanced Keyboard' \
    'Gboard'; do
    check "README documents: $phrase" grep -qi -- "$phrase" "$readme"
done

# The unavailable modules must be described as gaps/not bundled, not claimed as shipped.
check "README marks Disabled Flag Secure as not bundled" \
    grep -qiE 'Disabled Flag Secure.*(not bundled|not implemented|not included)' "$readme"
check "README marks Revived Installer as not bundled" \
    grep -qiE 'Revived Installer.*(not bundled|not installed|not included)' "$readme"
check "README marks Joyose Peace as not bundled" \
    grep -qiE 'Joyose Peace.*(not bundled|not applied|not implemented|not included)' "$readme"
check "README marks Kashi Screenshot as implemented" \
    grep -qiE 'Screenshot.*(Implement|bundled|MiuiScreenshot\.apk|MIUIScreenshot\.apk)' "$readme"
check "README documents the 1000NitsUnlock marble panel fix" \
    grep -qiE '1000NitsUnlock' "$readme"

exit "$fail"
