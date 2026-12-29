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
check "README marks Revived Installer as implemented" \
    grep -qiE 'Revived Installer.*(Implement|bundled|InstallerX)' "$readme"
check "README marks Joyose Peace as not bundled" \
    grep -qiE 'Joyose Peace.*(not bundled|not applied|not implemented|not included)' "$readme"
check "README marks Kashi Screenshot as implemented" \
    grep -qiE 'Screenshot.*(Implement|bundled|MiuiScreenshot\.apk|MIUIScreenshot\.apk)' "$readme"
check "README documents the 1000NitsUnlock marble panel fix" \
    grep -qiE '1000NitsUnlock' "$readme"
check "README marks IR Remote with the included ir-bridge" \
    python3 - "$readme" <<'PY'
import sys
text = open(sys.argv[1], encoding="utf-8").read()
rows = [line for line in text.splitlines() if line.startswith("| Fixed IR Remote |")]
assert len(rows) == 1, rows
assert "**Implemented:**" in rows[0] and "ir-bridge" in rows[0], rows[0]
assert "no IR bridge" not in rows[0], rows[0]
PY
check "README no longer says only the vibrator has a vendor bridge fix" \
    bash -c "! grep -q 'Only the vibrator had a proven framework fix' '$readme'"
check "README documents both bundled IR and micharge bridges" \
    bash -c "grep -q 'ir-bridge' '$readme' && grep -q 'micharge-bridge' '$readme'"
check "README explains fit_fallback_erofs workflow default" \
    python3 - "$readme" <<'PY'
import sys
text = open(sys.argv[1], encoding="utf-8").read()
rows = [line for line in text.splitlines() if line.startswith("| `ext4_partitions` |")]
assert len(rows) == 1, rows
assert "fit_fallback_erofs" in rows[0] and "defaults to `true`" in rows[0], rows[0]
assert "build fails with a message instead of silently switching to EROFS" not in rows[0], rows[0]
PY
check "README distinguishes extra_props script and workflow defaults" \
    python3 - "$readme" <<'PY'
import sys
text = open(sys.argv[1], encoding="utf-8").read()
assert "The default build is unchanged (`off`)" not in text
assert "The workflow default is `true`; the `port.sh` script default is `off`." in text
PY

exit "$fail"
