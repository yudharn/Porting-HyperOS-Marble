#!/usr/bin/env bash
# Regression test for HWCodecFix v1.7 build-time integration:
# scripts/hw_codec_fix.py ranks the hardware decoders first, pushes the
# software video decoders last, creates the _canoe_sku3 variant XMLs the
# Android 17 donor framework looks for and copies the fs_config/file_contexts
# entries for the new files.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

root="$work/b"
mkdir -p "$root/vendor/etc/selinux" "$root/config"

cat > "$root/vendor/build.prop" <<'EOF'
ro.product.vendor.device=marble
ro.media.xml_variant.codecs=_ukee
EOF

cat > "$root/vendor/etc/media_codecs_ukee.xml" <<'EOF'
<MediaCodecs>
    <Decoders>
        <MediaCodec name="c2.qti.avc.decoder" type="video/avc" rank="0" />
        <MediaCodec name="c2.qti.hevc.decoder" type="video/hevc" />
        <MediaCodec name="c2.qti.vp9.decoder.low_latency" type="video/x-vnd.on2.vp9" rank="5" />
        <MediaCodec name="c2.qti.av1.decoder" type="video/av01" rank="7" />
    </Decoders>
</MediaCodecs>
EOF
cat > "$root/vendor/etc/media_codecs_ukee_vendor.xml" <<'EOF'
<MediaCodecs>
    <Decoders>
        <MediaCodec name="c2.qti.vp9.decoder" type="video/x-vnd.on2.vp9" />
    </Decoders>
</MediaCodecs>
EOF
cat > "$root/vendor/etc/media_codecs.xml" <<'EOF'
<MediaCodecs>
    <Decoders>
        <MediaCodec name="c2.qti.hevc.decoder" type="video/hevc" rank="9" />
    </Decoders>
</MediaCodecs>
EOF
cat > "$root/vendor/etc/media_codecs_performance_ukee.xml" <<'EOF'
<MediaCodecs>
    <Decoders>
        <MediaCodec name="c2.qti.avc.decoder" type="video/avc" />
    </Decoders>
</MediaCodecs>
EOF
cat > "$root/vendor/etc/media_codecs_google_c2_video.xml" <<'EOF'
<MediaCodecs>
    <Decoders>
        <MediaCodec name="c2.android.vp9.decoder" type="video/x-vnd.on2.vp9" rank="3" />
        <MediaCodec name="c2.android.avc.decoder" type="video/avc" />
        <MediaCodec name="c2.android.hevc.decoder" type="video/hevc" rank="5120" />
    </Decoders>
</MediaCodecs>
EOF
cat > "$root/vendor/etc/selinux/vendor_file_contexts" <<'EOF'
/vendor/etc/media_codecs_ukee\.xml u:object_r:vendor_configs_file:s0
EOF

cat > "$root/config/vendor_fs_config" <<'EOF'
/ 0 0 0755
vendor/etc/media_codecs.xml 0 0 0644
vendor/etc/media_codecs_ukee.xml 0 0 0644
vendor/etc/media_codecs_ukee_vendor.xml 0 0 0644
vendor/etc/media_codecs_performance_ukee.xml 0 0 0644
vendor/etc/media_codecs_google_c2_video.xml 0 0 0644
vendor/etc/selinux/vendor_file_contexts 0 0 0644
EOF
cat > "$root/config/vendor_file_contexts" <<'EOF'
/ u:object_r:vendor_file:s0
/vendor/etc/media_codecs\.xml u:object_r:vendor_configs_file:s0
/vendor/etc/media_codecs_ukee\.xml u:object_r:vendor_configs_file:s0
/vendor/etc/media_codecs_ukee_vendor\.xml u:object_r:vendor_configs_file:s0
/vendor/etc/media_codecs_performance_ukee\.xml u:object_r:vendor_configs_file:s0
/vendor/etc/media_codecs_google_c2_video\.xml u:object_r:vendor_configs_file:s0
/vendor/etc/selinux/vendor_file_contexts u:object_r:vendor_configs_file:s0
EOF

check "helper succeeds on the stock marble vendor layout" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' '$root' >'$work/first.out' 2>&1"
check "helper log names the enforced variant" grep -q 'variant _ukee -> _canoe_sku3 ready' "$work/first.out"

# hardware decoders ranked 1, existing rank replaced (not duplicated)
check "stock avc heuristic decoder ranked 1" \
    grep -qF '<MediaCodec name="c2.qti.avc.decoder" rank="1" type="video/avc" />' \
    "$root/vendor/etc/media_codecs_ukee.xml"
check "stock hevc decoder ranked 1" \
    grep -qF '<MediaCodec name="c2.qti.hevc.decoder" rank="1" type="video/hevc" />' \
    "$root/vendor/etc/media_codecs_ukee.xml"
check "low_latency vp9 decoder ranked 1" \
    grep -qF '<MediaCodec name="c2.qti.vp9.decoder.low_latency" rank="1" type="video/x-vnd.on2.vp9" />' \
    "$root/vendor/etc/media_codecs_ukee.xml"
check "unrelated av1 decoder keeps its rank" \
    grep -qF '<MediaCodec name="c2.qti.av1.decoder" type="video/av01" rank="7" />' \
    "$root/vendor/etc/media_codecs_ukee.xml"
check "variant vendor XML ranked 1" \
    grep -qF '<MediaCodec name="c2.qti.vp9.decoder" rank="1" type="video/x-vnd.on2.vp9" />' \
    "$root/vendor/etc/media_codecs_ukee_vendor.xml"
check "generic media_codecs.xml ranked 1" \
    grep -qF '<MediaCodec name="c2.qti.hevc.decoder" rank="1" type="video/hevc" />' \
    "$root/vendor/etc/media_codecs.xml"

# software decoders ranked 512
check "android vp9 software decoder ranked 512" \
    grep -qF '<MediaCodec name="c2.android.vp9.decoder" type="video/x-vnd.on2.vp9" rank="512" />' \
    "$root/vendor/etc/media_codecs_google_c2_video.xml"
check "android avc software decoder ranked 512" \
    grep -qF '<MediaCodec name="c2.android.avc.decoder" type="video/avc" rank="512" />' \
    "$root/vendor/etc/media_codecs_google_c2_video.xml"
check "android hevc software decoder rank replaced with 512" \
    grep -qF '<MediaCodec name="c2.android.hevc.decoder" type="video/hevc" rank="512" />' \
    "$root/vendor/etc/media_codecs_google_c2_video.xml"

# enforced variant files
check "media_codecs_canoe_sku3.xml created" test -f "$root/vendor/etc/media_codecs_canoe_sku3.xml"
check "enforced XML matches the patched variant XML" \
    cmp -s "$root/vendor/etc/media_codecs_canoe_sku3.xml" \
           "$root/vendor/etc/media_codecs_ukee.xml"
check "performance XML copied to the enforced name" \
    cmp -s "$root/vendor/etc/media_codecs_performance_canoe_sku3.xml" \
           "$root/vendor/etc/media_codecs_performance_ukee.xml"

# no duplicate rank attribute in any tag
check "no duplicate rank attributes" python3 - "$root/vendor/etc" <<'PY'
import glob, re, sys
dup = re.compile(r'rank="[0-9]+"[^>]*rank="')
for path in sorted(glob.glob(sys.argv[1] + "/*.xml")):
    text = open(path, encoding="utf-8").read()
    assert not dup.search(text), path
PY

# labels for the new files copied from the stock siblings
check "fs_config entry for enforced XML" \
    grep -qx 'vendor/etc/media_codecs_canoe_sku3\.xml 0 0 0644' "$root/config/vendor_fs_config" || \
    grep -qx 'vendor/etc/media_codecs_canoe_sku3.xml 0 0 0644' "$root/config/vendor_fs_config"
check "fs_config entry for enforced performance XML" \
    grep -qx 'vendor/etc/media_codecs_performance_canoe_sku3.xml 0 0 0644' \
    "$root/config/vendor_fs_config"
check "file_contexts entry for enforced XML" \
    grep -qxF '/vendor/etc/media_codecs_canoe_sku3\.xml u:object_r:vendor_configs_file:s0' \
    "$root/config/vendor_file_contexts"
check "file_contexts entry for enforced performance XML" \
    grep -qxF '/vendor/etc/media_codecs_performance_canoe_sku3\.xml u:object_r:vendor_configs_file:s0' \
    "$root/config/vendor_file_contexts"
check "runtime vendor_file_contexts labels the enforced XML" \
    grep -qF '/(vendor|system/vendor)/etc/media_codecs_canoe_sku3\.xml u:object_r:vendor_configs_file:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"
check "runtime vendor_file_contexts labels the performance XML" \
    grep -qF '/(vendor|system/vendor)/etc/media_codecs_performance_canoe_sku3\.xml u:object_r:vendor_configs_file:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"

# idempotent: a second run gives byte-identical output and does not duplicate config lines
before=$(sha256sum "$root/vendor/etc/"*.xml "$root/config/vendor_fs_config" "$root/config/vendor_file_contexts" | sha256sum)
check "second run succeeds (idempotent)" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' '$root' >'$work/second.out' 2>&1"
after=$(sha256sum "$root/vendor/etc/"*.xml "$root/config/vendor_fs_config" "$root/config/vendor_file_contexts" | sha256sum)
check "second run leaves the files unchanged" test "$before" = "$after"
check "fs_config entry not duplicated" \
    test "$(grep -cxF 'vendor/etc/media_codecs_canoe_sku3.xml 0 0 0644' "$root/config/vendor_fs_config")" -eq 1

# fallback when the variant property is absent
root2="$work/b2"
mkdir -p "$root2/vendor/etc/selinux" "$root2/config"
printf '<MediaCodecs><Decoders><MediaCodec name="c2.qti.avc.decoder" type="video/avc" /></Decoders></MediaCodecs>\n' \
    > "$root2/vendor/etc/media_codecs_ukee.xml"
printf '/ 0 0 0755\nvendor/etc/media_codecs_ukee.xml 0 0 0644\n' > "$root2/config/vendor_fs_config"
printf '/ u:object_r:vendor_file:s0\n/vendor/etc/media_codecs_ukee\\.xml u:object_r:vendor_configs_file:s0\n' \
    > "$root2/config/vendor_file_contexts"
printf '/vendor/etc/media_codecs_ukee\\.xml u:object_r:vendor_configs_file:s0\n' \
    > "$root2/vendor/etc/selinux/vendor_file_contexts"
check "no variant prop falls back to _ukee" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' '$root2' >'$work/fallback.out' 2>&1"
check "fallback created _canoe_sku3" test -f "$root2/vendor/etc/media_codecs_canoe_sku3.xml"

# fails loudly when the variant cannot be built
root3="$work/b3"
mkdir -p "$root3/vendor/etc" "$root3/config"
printf '<MediaCodecs><Decoders><MediaCodec name="c2.android.avc.decoder" type="video/avc" /></Decoders></MediaCodecs>\n' \
    > "$root3/vendor/etc/media_codecs_ukee.xml"
printf '/ 0 0 0755\nvendor/etc/media_codecs_ukee.xml 0 0 0644\n' > "$root3/config/vendor_fs_config"
printf '/ u:object_r:vendor_file:s0\n/vendor/etc/media_codecs_ukee\\.xml u:object_r:vendor_configs_file:s0\n' \
    > "$root3/config/vendor_file_contexts"
check "unknown/missing variant fails the build" \
    bash -c "! python3 '$repo/scripts/hw_codec_fix.py' '$root3' >'$work/fail.out' 2>&1"
check "failure message mentions the missing hardware decoders" \
    grep -q 'no hardware decoder entries' "$work/fail.out"

# wiring in port.sh
check "port.sh defaults HW_CODEC_FIX to true" \
    grep -q '^HW_CODEC_FIX=\${HW_CODEC_FIX:-true}' "$repo/scripts/port.sh"
check "port.sh calls hw_codec_fix before repack" \
    grep -q '^    hw_codec_fix ' "$repo/scripts/port.sh"
check "validate workflow runs this test" \
    grep -q 'tests/test_hw_codec_fix.sh' "$repo/.github/workflows/validate.yml"

exit "$fail"
