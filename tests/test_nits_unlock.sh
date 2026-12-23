#!/usr/bin/env bash
# Regression test for the 1000NitsUnlock marble panel patch:
# the two panel XMLs are bundled in devices/marble/vendor/etc, carry the modded
# brightness values, and scripts/nits_unlock_fix.py verifies and labels them.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

xml1="$repo/devices/marble/vendor/etc/mdss_dsi_m16t_36_02_0a_dsc_vid_mi.xml"
xml2="$repo/devices/marble/vendor/etc/mdss_dsi_m16t_36_0d_0b_dsc_vid_mi.xml"

check "panel XML 1 is bundled" test -s "$xml1"
check "panel XML 2 is bundled" test -s "$xml2"
check "both panel XMLs are identical" cmp -s "$xml1" "$xml2"

for value in \
    '<maxBrightnessEnable>0</maxBrightnessEnable>' \
    '<typicalBrightness>500</typicalBrightness>' \
    '<startBrightness>408</startBrightness>' \
    '<brightnessStep>1.5</brightnessStep>' \
    '<PanelMaxDbv>4095</PanelMaxDbv>' \
    '<ManualMaxBl>8191</ManualMaxBl>' \
    '<autoMaxBl>8191</autoMaxBl>' \
    '<maxBL>8191</maxBL>'; do
    check "panel XML has $value" grep -qF -- "$value" "$xml1"
done

root="$work/v"
mkdir -p "$root/config" "$root/vendor/etc/selinux"
cp "$xml1" "$xml2" "$root/vendor/etc/"
cat > "$root/config/vendor_fs_config" <<'EOF'
/ 0 0 0755
vendor/etc/mdss_dsi_stock.xml 0 0 0644
EOF
cat > "$root/config/vendor_file_contexts" <<'EOF'
/ u:object_r:vendor_file:s0
/vendor/etc/mdss_dsi_stock\.xml u:object_r:vendor_configs_file:s0
EOF
cat > "$root/vendor/etc/selinux/vendor_file_contexts" <<'EOF'
/(vendor|system/vendor)/etc/mdss_dsi_stock\.xml u:object_r:vendor_configs_file:s0
EOF

python3 "$repo/scripts/nits_unlock_fix.py" "$root" >"$work/first.out" 2>&1
check "helper succeeds and verifies the values" \
    grep -q 'verified maxBrightnessEnable=0, typicalBrightness=500' "$work/first.out"
for name in mdss_dsi_m16t_36_02_0a_dsc_vid_mi.xml mdss_dsi_m16t_36_0d_0b_dsc_vid_mi.xml; do
    check "fs_config labeled $name" \
        grep -qxF "vendor/etc/$name 0 0 0644" "$root/config/vendor_fs_config"
    check "file_contexts labeled $name" \
        grep -qxF "/vendor/etc/${name//./\\.} u:object_r:vendor_configs_file:s0" \
        "$root/config/vendor_file_contexts"
    check "runtime file_contexts labeled $name" \
        grep -qxF "/(vendor|system/vendor)/etc/${name//./\\.} u:object_r:vendor_configs_file:s0" \
        "$root/vendor/etc/selinux/vendor_file_contexts"
done

python3 "$repo/scripts/nits_unlock_fix.py" "$root" >"$work/second.out" 2>&1
check "second run reports already prepared" grep -q 'already prepared' "$work/second.out"
check "fs_config entries not duplicated" \
    test "$(grep -c '^vendor/etc/mdss_dsi_m16t_' "$root/config/vendor_fs_config")" -eq 2
check "runtime file_contexts entries not duplicated" \
    test "$(grep -c '^/(vendor|system/vendor)/etc/mdss_dsi_m16t_' "$root/vendor/etc/selinux/vendor_file_contexts")" -eq 2

bad="$work/bad"
cp -a "$root" "$bad"
python3 - "$bad/vendor/etc/mdss_dsi_m16t_36_02_0a_dsc_vid_mi.xml" <<'PY'
import sys
path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    text = f.read()
text = text.replace("<maxBrightnessEnable>0</maxBrightnessEnable>",
                    "<maxBrightnessEnable>1</maxBrightnessEnable>")
with open(path, "w", encoding="utf-8") as f:
    f.write(text)
PY
if python3 "$repo/scripts/nits_unlock_fix.py" "$bad" >"$work/bad.out" 2>&1; then
    echo "FAIL: stock/wrong XML value fails loudly"; fail=1
else
    echo "ok: stock/wrong XML value fails loudly"
fi
check "failure names the wrong value" \
    grep -q "has maxBrightnessEnable='1', expected '0'" "$work/bad.out"

apply_line=$(grep -n '^    apply_device_files$' "$repo/scripts/port.sh" | cut -d: -f1)
nits_line=$(grep -n '^    nits_unlock_fix' "$repo/scripts/port.sh" | cut -d: -f1)
check "port.sh calls nits_unlock_fix after apply_device_files" \
    test "${nits_line:-0}" -gt "${apply_line:-0}"
check "port.sh defines nits_unlock_fix" \
    grep -q '^nits_unlock_fix()' "$repo/scripts/port.sh"

exit "$fail"
