#!/usr/bin/env bash
# Regression test for HWCodecFix v1.7 build-time integration:
# scripts/hw_codec_fix.py ranks the hardware decoders first, pushes the
# software video decoders last, creates the codec/performance variant XMLs
# the ported ROM's effective runtime properties request (for any HyperOS 4
# donor suffix, not just _canoe_sku3) and copies the fs_config/file_contexts
# entries for the new files.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

# Build a minimal stock marble base tree (android 15 base vendor, _ukee variant).
make_base() {
    local root=$1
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
}

# ---------------------------------------------------------------------------
# 0. Real marble + HyperOS 4 donor: ro.media.xml_variant.codecs still says
#    _ukee, only ro.video.enforce.xml_variant asks for _canoe_sku3 and there is
#    no other donor evidence. Android 17 (sdk 37) must still get the variant XMLs.
root="$work/eb"
port="$work/ep"
make_base "$root"
mkdir -p "$port/product/etc" "$port/system/system"
cat > "$port/system/system/build.prop" <<'EOF'
ro.build.version.sdk=37
EOF
cat > "$port/product/etc/build.prop" <<'EOF'
ro.video.enforce.xml_variant=_canoe_sku3
EOF
check "enforce-only donor succeeds" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' --sku marble '$root' '$port' >'$work/enforce.out' 2>&1"
check "enforce property is reported" grep -q 'ro.video.enforce.xml_variant=_canoe_sku3' "$work/enforce.out"
check "enforced main variant XML created and ranked" \
    grep -qF '<MediaCodec name="c2.qti.avc.decoder" rank="1" type="video/avc" />' \
    "$root/vendor/etc/media_codecs_canoe_sku3.xml"
check "enforced performance variant XML created" test -f "$root/vendor/etc/media_codecs_performance_canoe_sku3.xml"

# ---------------------------------------------------------------------------
# 0b. Several stock SoC variants ship in the base vendor and the platform
#     heuristic prefers _taro, but marble's runtime variant is _ukee:
#     --stock-variant must make the new variants copy _ukee, not _taro.
root="$work/sb"
make_base "$root"
sed 's/c2.qti.avc.decoder/c2.qti.avc.decoder/' "$root/vendor/etc/media_codecs_ukee.xml" \
    | sed 's#<MediaCodecs>#<MediaCodecs><!-- taro marker -->#' > "$root/vendor/etc/media_codecs_taro.xml"
sed -i '/xml_variant/d' "$root/vendor/build.prop"   # runtime-only prop, like the real base vendor
printf 'ro.board.platform=taro\n' >> "$root/vendor/build.prop"
mkdir -p "$work/sdonor/etc"
echo '<MediaCodecs/>' > "$work/sdonor/etc/media_codecs_canoe_sku3.xml"
check "stock-variant run succeeds" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' --sku marble --stock-variant _ukee --donor-vendor '$work/sdonor' '$root' >'$work/stock.out' 2>&1"
check "new variant is copied from the requested _ukee" grep -q 'media_codecs_canoe_sku3.xml created from media_codecs_ukee.xml' "$work/stock.out"
check "new variant does not carry the _taro content" bash -c "! grep -q 'taro marker' '$root/vendor/etc/media_codecs_canoe_sku3.xml'"
check "port.sh passes --stock-variant to hw_codec_fix.py" grep -q -- '--stock-variant "\$stock_variant"' "$repo/scripts/port.sh"
check "port.sh defaults marble to the _ukee stock variant" grep -q 'stock_variant=_ukee' "$repo/scripts/port.sh"

# ---------------------------------------------------------------------------
# 1. Android 17 / HyperOS 4 donor asking for _canoe_sku3 (the original case).
#    The donor props live on the port tree, not only on the base vendor.
root="$work/b"
port="$work/p"
make_base "$root"
mkdir -p "$port/product/etc"
cat > "$port/product/etc/build.prop" <<'EOF'
ro.media.xml_variant.codecs=_canoe_sku3
ro.media.xml_variant.codecs_performance=_canoe_sku3
EOF

check "helper succeeds with base+port trees" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' --sku marble '$root' '$port' >'$work/first.out' 2>&1"
check "helper log names the effective variant" grep -q 'variant _ukee -> _canoe_sku3 ready' "$work/first.out"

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

# requested variant files
check "media_codecs_canoe_sku3.xml created" test -f "$root/vendor/etc/media_codecs_canoe_sku3.xml"
check "requested XML matches the patched variant XML" \
    cmp -s "$root/vendor/etc/media_codecs_canoe_sku3.xml" \
           "$root/vendor/etc/media_codecs_ukee.xml"
check "performance XML copied to the requested name" \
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
check "fs_config entry for requested XML" \
    grep -qx 'vendor/etc/media_codecs_canoe_sku3\.xml 0 0 0644' "$root/config/vendor_fs_config" || \
    grep -qx 'vendor/etc/media_codecs_canoe_sku3.xml 0 0 0644' "$root/config/vendor_fs_config"
check "fs_config entry for requested performance XML" \
    grep -qx 'vendor/etc/media_codecs_performance_canoe_sku3.xml 0 0 0644' \
    "$root/config/vendor_fs_config"
check "file_contexts entry for requested XML" \
    grep -qxF '/vendor/etc/media_codecs_canoe_sku3\.xml u:object_r:vendor_configs_file:s0' \
    "$root/config/vendor_file_contexts"
check "file_contexts entry for requested performance XML" \
    grep -qxF '/vendor/etc/media_codecs_performance_canoe_sku3\.xml u:object_r:vendor_configs_file:s0' \
    "$root/config/vendor_file_contexts"
check "runtime vendor_file_contexts labels the requested XML" \
    grep -qF '/(vendor|system/vendor)/etc/media_codecs_canoe_sku3\.xml u:object_r:vendor_configs_file:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"
check "runtime vendor_file_contexts labels the performance XML" \
    grep -qF '/(vendor|system/vendor)/etc/media_codecs_performance_canoe_sku3\.xml u:object_r:vendor_configs_file:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"

# idempotent: a second run gives byte-identical output and does not duplicate config lines
before=$(sha256sum "$root/vendor/etc/"*.xml "$root/config/vendor_fs_config" "$root/config/vendor_file_contexts" | sha256sum)
check "second run succeeds (idempotent)" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' --sku marble '$root' '$port' >'$work/second.out' 2>&1"
after=$(sha256sum "$root/vendor/etc/"*.xml "$root/config/vendor_fs_config" "$root/config/vendor_file_contexts" | sha256sum)
check "second run leaves the files unchanged" test "$before" = "$after"
check "fs_config entry not duplicated" \
    test "$(grep -cxF 'vendor/etc/media_codecs_canoe_sku3.xml 0 0 0644' "$root/config/vendor_fs_config")" -eq 1

# ---------------------------------------------------------------------------
# 2. Any other donor suffix, distinct performance suffix, donor mi_ext overriding product.
root2="$work/b2"
port2="$work/p2"
make_base "$root2"
mkdir -p "$port2/product/etc" "$port2/mi_ext/etc"
cat > "$port2/product/etc/build.prop" <<'EOF'
ro.media.xml_variant.codecs=_wrong_product
EOF
cat > "$port2/mi_ext/etc/build.prop" <<'EOF'
ro.media.xml_variant.codecs=_anorak
ro.media.xml_variant.codecs_performance=_anorak_perf
EOF
check "arbitrary donor variant succeeds" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' --sku marble '$root2' '$port2' >'$work/arbitrary.out' 2>&1"
check "arbitrary variant log shows donor suffix" \
    grep -q 'variant _ukee -> _anorak ready' "$work/arbitrary.out"
check "arbitrary main XML created" test -f "$root2/vendor/etc/media_codecs_anorak.xml"
check "arbitrary main XML is the patched stock XML" \
    cmp -s "$root2/vendor/etc/media_codecs_anorak.xml" "$root2/vendor/etc/media_codecs_ukee.xml"
check "arbitrary main XML ranked" \
    grep -qF '<MediaCodec name="c2.qti.avc.decoder" rank="1" type="video/avc" />' \
    "$root2/vendor/etc/media_codecs_anorak.xml"
check "separate performance suffix created" \
    test -f "$root2/vendor/etc/media_codecs_performance_anorak_perf.xml"
check "performance XML content matches stock performance XML" \
    cmp -s "$root2/vendor/etc/media_codecs_performance_anorak_perf.xml" \
           "$root2/vendor/etc/media_codecs_performance_ukee.xml"
check "no XML for overridden product variant" test ! -e "$root2/vendor/etc/media_codecs_wrong_product.xml"
check "fs_config entry for arbitrary main XML" \
    grep -qxF 'vendor/etc/media_codecs_anorak.xml 0 0 0644' "$root2/config/vendor_fs_config"
check "fs_config entry for arbitrary performance XML" \
    grep -qxF 'vendor/etc/media_codecs_performance_anorak_perf.xml 0 0 0644' "$root2/config/vendor_fs_config"
check "runtime context for arbitrary main XML" \
    grep -qF '/(vendor|system/vendor)/etc/media_codecs_anorak\.xml u:object_r:vendor_configs_file:s0' \
    "$root2/vendor/etc/selinux/vendor_file_contexts"
check "runtime context for arbitrary performance XML" \
    grep -qF '/(vendor|system/vendor)/etc/media_codecs_performance_anorak_perf\.xml u:object_r:vendor_configs_file:s0' \
    "$root2/vendor/etc/selinux/vendor_file_contexts"

# ---------------------------------------------------------------------------
# 3. Unset performance variant uses the framework's unprefixed default name.
root3="$work/b3"
port3="$work/p3"
make_base "$root3"
mkdir -p "$port3/product/etc"
cat > "$port3/product/etc/build.prop" <<'EOF'
ro.media.xml_variant.codecs=_anorak
ro.media.xml_variant.codecs_performance=
EOF
check "empty performance variant succeeds" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' --sku marble '$root3' '$port3' >'$work/emptyperf.out' 2>&1"
check "default media_codecs_performance.xml created" \
    test -f "$root3/vendor/etc/media_codecs_performance.xml"
check "default performance XML matches stock performance XML" \
    cmp -s "$root3/vendor/etc/media_codecs_performance.xml" \
           "$root3/vendor/etc/media_codecs_performance_ukee.xml"
check "fs_config entry for default performance XML" \
    grep -qxF 'vendor/etc/media_codecs_performance.xml 0 0 0644' "$root3/config/vendor_fs_config"
check "runtime context for default performance XML" \
    grep -qF '/(vendor|system/vendor)/etc/media_codecs_performance\.xml u:object_r:vendor_configs_file:s0' \
    "$root3/vendor/etc/selinux/vendor_file_contexts"

# ---------------------------------------------------------------------------
# 4. A single combined root (no separate port argument) also reads the donor
#    product build.prop after the base vendor/odm props.
root4="$work/b4"
make_base "$root4"
mkdir -p "$root4/product/etc"
cat > "$root4/product/etc/build.prop" <<'EOF'
ro.media.xml_variant.codecs=_lahaina
ro.media.xml_variant.codecs_performance=_lahaina
EOF
check "single-root combined tree succeeds" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' '$root4' >'$work/combined.out' 2>&1"
check "single-root creates donor product variant" \
    test -f "$root4/vendor/etc/media_codecs_lahaina.xml"
check "single-root creates donor product performance variant" \
    test -f "$root4/vendor/etc/media_codecs_performance_lahaina.xml"

# ---------------------------------------------------------------------------
# 5. Base vendor prop is overridden by donor props only when init precedence
#    says so: mi_ext is loaded after product, which is loaded after vendor.
root5="$work/b5"
port5="$work/p5"
make_base "$root5"
mkdir -p "$port5/system_ext/etc" "$port5/product/etc" "$port5/mi_ext/etc"
printf 'ro.media.xml_variant.codecs=_early_system_ext\n' > "$port5/system_ext/etc/build.prop"
printf 'ro.media.xml_variant.codecs=_product_mid\n' > "$port5/product/etc/build.prop"
printf 'ro.media.xml_variant.codecs=_final_mi_ext\n' > "$port5/mi_ext/etc/build.prop"
check "init precedence case succeeds" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' '$root5' '$port5' >'$work/order.out' 2>&1"
check "mi_ext (last) wins over product and vendor" \
    test -f "$root5/vendor/etc/media_codecs_final_mi_ext.xml"
check "shadowed product variant not created" \
    test ! -e "$root5/vendor/etc/media_codecs_product_mid.xml"
check "system_ext variant (loaded before vendor) not effective" \
    test ! -e "$root5/vendor/etc/media_codecs_early_system_ext.xml"

# ---------------------------------------------------------------------------
# 6. ODM sku import at boot is followed when resolving the runtime variant.
root6="$work/b6"
make_base "$root6"
mkdir -p "$root6/odm/etc"
cat > "$root6/odm/etc/build.prop" <<'EOF'
import /odm/etc/${ro.boot.product.hardware.sku}_build.prop
EOF
printf 'ro.media.xml_variant.codecs=_aston\n' > "$root6/odm/etc/marble_build.prop"
check "ODM sku import resolution succeeds" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' --sku marble '$root6' >'$work/import.out' 2>&1"
check "ODM import variant is created from the stock XML" \
    test -f "$root6/vendor/etc/media_codecs_aston.xml"
check "ODM import variant XML is ranked" \
    grep -qF '<MediaCodec name="c2.qti.avc.decoder" rank="1" type="video/avc" />' \
    "$root6/vendor/etc/media_codecs_aston.xml"

# ---------------------------------------------------------------------------
# 7. An earlier search path (/product/etc) shadowing the vendor target is ranked too.
root7="$work/b7"
port7="$work/p7"
make_base "$root7"
mkdir -p "$port7/product/etc"
printf 'ro.media.xml_variant.codecs=_anorak\nro.media.xml_variant.codecs_performance=_anorak\n' \
    > "$port7/product/etc/build.prop"
cat > "$port7/product/etc/media_codecs_anorak.xml" <<'EOF'
<MediaCodecs>
    <Decoders>
        <MediaCodec name="c2.qti.avc.decoder" type="video/avc" />
    </Decoders>
</MediaCodecs>
EOF
check "earlier search path case succeeds" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' '$root7' '$port7' >'$work/shadow.out' 2>&1"
check "shadowing product XML is ranked too" \
    grep -qF '<MediaCodec name="c2.qti.avc.decoder" rank="1" type="video/avc" />' \
    "$port7/product/etc/media_codecs_anorak.xml"
check "vendor XML is still created/patched" \
    test -f "$root7/vendor/etc/media_codecs_anorak.xml"

# ---------------------------------------------------------------------------
# 8. Unsafe variant property fails loudly instead of creating odd filenames.
root8="$work/b8"
port8="$work/p8"
make_base "$root8"
mkdir -p "$port8/product/etc"
printf 'ro.media.xml_variant.codecs=../bad\n' > "$port8/product/etc/build.prop"
check "unsafe variant fails the build" \
    bash -c "! python3 '$repo/scripts/hw_codec_fix.py' '$root8' '$port8' >'$work/bad.out' 2>&1"
check "unsafe variant error names the property" \
    grep -q 'invalid ro.media.xml_variant.codecs' "$work/bad.out"

# ---------------------------------------------------------------------------
# 9. Unset variant falls back to the only stock suffixed variant XML; when
#    there are no hardware entries the build fails loudly.
root9="$work/b9"
make_base "$root9"
rm -f "$root9/vendor/etc/media_codecs.xml"
sed -i '/ro.media.xml_variant.codecs=/d' "$root9/vendor/build.prop"
check "no variant prop falls back to the stock _ukee XML" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' '$root9' >'$work/fallback.out' 2>&1"
check "default unprefixed media_codecs.xml is created" \
    test -f "$root9/vendor/etc/media_codecs.xml"
check "fallback XML contains ranked hardware decoders" \
    grep -qF '<MediaCodec name="c2.qti.avc.decoder" rank="1" type="video/avc" />' \
    "$root9/vendor/etc/media_codecs.xml"

root10="$work/b10"
mkdir -p "$root10/vendor/etc" "$root10/config"
printf '<MediaCodecs><Decoders><MediaCodec name="c2.android.avc.decoder" type="video/avc" /></Decoders></MediaCodecs>\n' \
    > "$root10/vendor/etc/media_codecs_ukee.xml"
printf '/ 0 0 0755\nvendor/etc/media_codecs_ukee.xml 0 0 0644\n' > "$root10/config/vendor_fs_config"
printf '/ u:object_r:vendor_file:s0\n/vendor/etc/media_codecs_ukee\\.xml u:object_r:vendor_configs_file:s0\n' \
    > "$root10/config/vendor_file_contexts"
check "stock XML without hardware decoders fails the build" \
    bash -c "! python3 '$repo/scripts/hw_codec_fix.py' '$root10' >'$work/fail.out' 2>&1"
check "failure message mentions the missing hardware decoders" \
    grep -q 'no hardware decoder entries' "$work/fail.out"

# ---------------------------------------------------------------------------
# 11. Donor original vendor/odm XML variants are a source of variant names,
#     even when the effective runtime prop is still the base _ukee.
root11="$work/b11"
port11="$work/p11"
make_base "$root11"
mkdir -p "$port11/system/system" "$work/donor-vendor/etc" "$work/donor-odm/etc"
printf 'ro.media.xml_variant.codecs=_ukee\nro.media.xml_variant.codecs_performance=_ukee\n' \
    > "$port11/system/system/build.prop"
printf '<MediaCodecs><Decoders><MediaCodec name="c2.qti.avc.decoder" type="video/avc" /></Decoders></MediaCodecs>\n' \
    > "$work/donor-vendor/etc/media_codecs_canoe_sku3.xml"
printf '<MediaCodecs><Decoders><MediaCodec name="c2.qti.avc.decoder" type="video/avc" /></Decoders></MediaCodecs>\n' \
    > "$work/donor-vendor/etc/media_codecs_performance_canoe_sku3.xml"
printf '<MediaCodecs><Decoders><MediaCodec name="c2.qti.avc.decoder" type="video/avc" /></Decoders></MediaCodecs>\n' \
    > "$work/donor-odm/etc/media_codecs_aston_sku2.xml"
check "donor vendor/odm XML suffix discovery succeeds" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' --sku marble \
        --donor-vendor '$work/donor-vendor' --donor-odm '$work/donor-odm' \
        '$root11' '$port11' >'$work/donorimg.out' 2>&1"
check "donor vendor suffix XML created despite _ukee prop" \
    test -f "$root11/vendor/etc/media_codecs_canoe_sku3.xml"
check "donor vendor suffix performance XML created" \
    test -f "$root11/vendor/etc/media_codecs_performance_canoe_sku3.xml"
check "donor odm suffix XML created too" \
    test -f "$root11/vendor/etc/media_codecs_aston_sku2.xml"
check "donor-discovered main XML is the patched stock XML" \
    cmp -s "$root11/vendor/etc/media_codecs_canoe_sku3.xml" \
           "$root11/vendor/etc/media_codecs_ukee.xml"
check "donor-discovered main XML is ranked" \
    grep -qF '<MediaCodec name="c2.qti.avc.decoder" rank="1" type="video/avc" />' \
    "$root11/vendor/etc/media_codecs_canoe_sku3.xml"
check "donor-discovered XML has fs_config entry" \
    grep -qxF 'vendor/etc/media_codecs_canoe_sku3.xml 0 0 0644' "$root11/config/vendor_fs_config"
check "donor-discovered XML has runtime context" \
    grep -qF '/(vendor|system/vendor)/etc/media_codecs_canoe_sku3\.xml u:object_r:vendor_configs_file:s0' \
    "$root11/vendor/etc/selinux/vendor_file_contexts"
check "donor image suffix creation logged" grep -q '_canoe_sku3' "$work/donorimg.out"

# ---------------------------------------------------------------------------
# 12. Binary string fallback: a donor framework/native binary mentioning
#     _xxx_skuN creates the variant even without a prop or donor image.
root12="$work/b12"
port12="$work/p12"
make_base "$root12"
mkdir -p "$port12/system/system/lib64"
printf '\177ELF....Using enforced media codec XML variant: _canoe_sku3...' \
    > "$port12/system/system/lib64/libstagefright.so"
check "binary _xxx_skuN fallback succeeds" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' --sku marble '$root12' '$port12' >'$work/binfb.out' 2>&1"
check "binary fallback creates main variant XML" \
    test -f "$root12/vendor/etc/media_codecs_canoe_sku3.xml"
check "binary fallback creates performance variant XML" \
    test -f "$root12/vendor/etc/media_codecs_performance_canoe_sku3.xml"
check "binary fallback XML is ranked" \
    grep -qF '<MediaCodec name="c2.qti.avc.decoder" rank="1" type="video/avc" />' \
    "$root12/vendor/etc/media_codecs_canoe_sku3.xml"

# ---------------------------------------------------------------------------
# 13. Fail loud when no donor-specific/new variant was created on an
#     Android 17 donor: propagating the base _ukee prop alone is not evidence
#     the donor is fixed.
root13="$work/b13"
port13="$work/p13"
make_base "$root13"
mkdir -p "$port13/system/system"
printf 'ro.build.version.sdk=37\nro.media.xml_variant.codecs=_ukee\nro.media.xml_variant.codecs_performance=_ukee\n' \
    > "$port13/system/system/build.prop"
check "no new variant created from stock prop fails loudly" \
    bash -c "! python3 '$repo/scripts/hw_codec_fix.py' --sku marble '$root13' '$port13' >'$work/novariant.out' 2>&1"
check "no-new-variant error is explicit" \
    grep -qi 'no .*variant.*created\|no new .*variant' "$work/novariant.out"
check "no-new-variant failure does not claim ready" \
    bash -c "! grep -q 'ready' '$work/novariant.out'"

# ---------------------------------------------------------------------------
# 14. Same fail-loud rule when both variant props are absent and the generic
#     media_codecs.xml already exists (nothing new to create).
root14="$work/b14"
make_base "$root14"
sed -i '/ro.media.xml_variant.codecs=/d' "$root14/vendor/build.prop"
printf 'ro.build.version.sdk=37\n' >> "$root14/vendor/build.prop"
check "absent prop + existing generic XML without donor variant fails" \
    bash -c "! python3 '$repo/scripts/hw_codec_fix.py' '$root14' >'$work/absentfail.out' 2>&1"
check "absent-prop failure explains no new variant" \
    grep -qi 'no .*variant.*created\|no new .*variant' "$work/absentfail.out"

# ---------------------------------------------------------------------------
# 15. An older donor (not Android 17) with only the stock _ukee variant keeps
#     building: the enforced donor variant is an A17/HyperOS 4 behavior.
root15="$work/b15"
port15="$work/p15"
make_base "$root15"
mkdir -p "$port15/system/system"
printf 'ro.build.version.sdk=36\nro.media.xml_variant.codecs=_ukee\n' \
    > "$port15/system/system/build.prop"
check "older donor with stock variant succeeds" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' --sku marble '$root15' '$port15' >'$work/old.out' 2>&1"
check "older donor keeps the stock variant" \
    grep -q 'variant _ukee -> _ukee ready' "$work/old.out"

# ---------------------------------------------------------------------------
# 16. Binary fallback inside a donor image: an ext4 vendor image whose
#     framework library mentions _xxx_skuN. The variant must be found without
#     unpacking the whole image.
if command -v mke2fs >/dev/null && command -v debugfs >/dev/null; then
    root16="$work/b16"
    make_base "$root16"
    mkdir -p "$work/donor16/framework"
    printf '\177ELF....Using enforced media codec XML variant: _canoe_sku3...' \
        > "$work/donor16/framework/libstagefright.so"
    truncate -s 8M "$work/donor16.img"
    mke2fs -q -t ext4 -d "$work/donor16" "$work/donor16.img"
    check "donor image binary fallback succeeds" \
        bash -c "python3 '$repo/scripts/hw_codec_fix.py' --sku marble \
            --donor-vendor '$work/donor16.img' '$root16' >'$work/imgbin.out' 2>&1"
    check "donor image binary fallback creates variant" \
        test -f "$root16/vendor/etc/media_codecs_canoe_sku3.xml"
    check "donor image binary fallback is logged" \
        grep -q 'donor vendor image binaries mention.*_canoe_sku3' "$work/imgbin.out"
else
    echo "skip: mke2fs/debugfs not available for the donor image binary test"
fi

# ---------------------------------------------------------------------------
# 17. Multiple stock vendor XML variants (no ro.media.xml_variant.codecs):
#     choose deterministically instead of failing the build. The platform
#     variant wins over other hardware-bearing ones.
root17="$work/b17"
port17="$work/p17"
make_base "$root17"
sed -i '/ro.media.xml_variant.codecs=/d' "$root17/vendor/build.prop"
printf 'ro.board.platform=taro\n' >> "$root17/vendor/build.prop"
cat > "$root17/vendor/etc/media_codecs_taro.xml" <<'EOF'
<MediaCodecs>
    <Decoders>
        <MediaCodec name="c2.qti.avc.decoder" type="video/avc" />
    </Decoders>
</MediaCodecs>
EOF
printf 'vendor/etc/media_codecs_taro.xml 0 0 0644\n' >> "$root17/config/vendor_fs_config"
printf '/vendor/etc/media_codecs_taro\\.xml u:object_r:vendor_configs_file:s0\n' \
    >> "$root17/config/vendor_file_contexts"
mkdir -p "$port17/system/system"
printf 'ro.media.xml_variant.codecs=_canoe_sku3\n' > "$port17/system/system/build.prop"
check "ambiguous stock variants are resolved" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' --sku marble '$root17' '$port17' >'$work/ambiguous.out' 2>&1"
check "platform variant chosen from multiple stock variants" \
    grep -q 'using _taro' "$work/ambiguous.out"
check "ambiguous case no longer aborts" \
    bash -c "! grep -q 'ambiguous stock' '$work/ambiguous.out'"
check "ambiguous case creates the donor variant" \
    test -f "$root17/vendor/etc/media_codecs_canoe_sku3.xml"

# ---------------------------------------------------------------------------
# 18. media_codecs.xml includes a variant: that included XML is the stock
#     source even when another platform variant exists.
root18="$work/b18"
port18="$work/p18"
make_base "$root18"
sed -i '/ro.media.xml_variant.codecs=/d' "$root18/vendor/build.prop"
printf 'ro.board.platform=taro\n' >> "$root18/vendor/build.prop"
cat > "$root18/vendor/etc/media_codecs.xml" <<'EOF'
<MediaCodecs>
    <Include href="media_codecs_included.xml" />
</MediaCodecs>
EOF
cat > "$root18/vendor/etc/media_codecs_included.xml" <<'EOF'
<MediaCodecs>
    <Decoders>
        <MediaCodec name="c2.qti.avc.decoder" type="video/avc" />
    </Decoders>
</MediaCodecs>
EOF
cp "$root17/vendor/etc/media_codecs_taro.xml" "$root18/vendor/etc/"
printf 'vendor/etc/media_codecs_included.xml 0 0 0644\nvendor/etc/media_codecs_taro.xml 0 0 0644\n' \
    >> "$root18/config/vendor_fs_config"
printf '/vendor/etc/media_codecs_included\\.xml u:object_r:vendor_configs_file:s0\n/vendor/etc/media_codecs_taro\\.xml u:object_r:vendor_configs_file:s0\n' \
    >> "$root18/config/vendor_file_contexts"
mkdir -p "$port18/system/system"
printf 'ro.media.xml_variant.codecs=_canoe_sku3\n' > "$port18/system/system/build.prop"
check "included stock variant case succeeds" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' --sku marble '$root18' '$port18' >'$work/included.out' 2>&1"
check "XML included by media_codecs.xml is preferred" \
    grep -q 'using _included' "$work/included.out"

# ---------------------------------------------------------------------------
# 19. A donor-discovered variant that already exists in the base without video
#     hardware entries (an audio XML) must not abort the build.
root19="$work/b19"
port19="$work/p19"
make_base "$root19"
printf '<MediaCodecs><Decoders><MediaCodec name="c2.android.audio.decoder" type="audio/raw" /></Decoders></MediaCodecs>\n' \
    > "$root19/vendor/etc/media_codecs_donor_extra.xml"
printf 'vendor/etc/media_codecs_donor_extra.xml 0 0 0644\n' >> "$root19/config/vendor_fs_config"
printf '/vendor/etc/media_codecs_donor_audio\\.xml u:object_r:vendor_configs_file:s0\n' \
    >> "$root19/config/vendor_file_contexts"
mkdir -p "$work/donor19/etc" "$port19/product/etc"
printf '<MediaCodecs><Decoders><MediaCodec name="c2.qti.avc.decoder" type="video/avc" /></Decoders></MediaCodecs>\n' \
    > "$work/donor19/etc/media_codecs_donor_extra.xml"
printf 'ro.media.xml_variant.codecs=_canoe_sku3\n' > "$port19/product/etc/build.prop"
check "existing non-video donor variant does not abort (non-audio name)" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' --sku marble --donor-vendor '$work/donor19' '$root19' '$port19' >'$work/nonvideo.out' 2>&1"
check "requested variant still created" test -f "$root19/vendor/etc/media_codecs_canoe_sku3.xml"
check "existing non-video XML left unchanged" \
    grep -q 'c2.android.audio.decoder' "$root19/vendor/etc/media_codecs_donor_extra.xml"

# ---------------------------------------------------------------------------
# 20. The requested variant already exists as an include-only XML: allowed
#     (the included variant is ranked separately), never overwritten.
root20="$work/b20"
port20="$work/p20"
make_base "$root20"
printf '<MediaCodecs>\n    <Include href="media_codecs_ukee.xml" />\n</MediaCodecs>\n' \
    > "$root20/vendor/etc/media_codecs_canoe_sku3.xml"
printf 'vendor/etc/media_codecs_canoe_sku3.xml 0 0 0644\n' >> "$root20/config/vendor_fs_config"
printf '/vendor/etc/media_codecs_canoe_sku3\\.xml u:object_r:vendor_configs_file:s0\n' \
    >> "$root20/config/vendor_file_contexts"
mkdir -p "$port20/product/etc"
printf 'ro.media.xml_variant.codecs=_canoe_sku3\n' > "$port20/product/etc/build.prop"
check "include-only requested variant succeeds" \
    bash -c "python3 '$repo/scripts/hw_codec_fix.py' --sku marble '$root20' '$port20' >'$work/includeonly.out' 2>&1"
check "include-only variant is not overwritten" \
    grep -q '<Include href="media_codecs_ukee.xml"' "$root20/vendor/etc/media_codecs_canoe_sku3.xml"

# ---------------------------------------------------------------------------
# 21. Missing donor vendor/odm image paths are reported instead of silently
#     skipped, while the Android 17 fail-loud gate still refuses the build.
root21="$work/b21"
port21="$work/p21"
make_base "$root21"
mkdir -p "$port21/system/system"
printf 'ro.build.version.sdk=37\nro.media.xml_variant.codecs=_ukee\n' \
    > "$port21/system/system/build.prop"
check "missing donor vendor/odm images fail loudly on Android 17" \
    bash -c "! python3 '$repo/scripts/hw_codec_fix.py' --sku marble --donor-vendor '$work/missing-vendor.img' --donor-odm '$work/missing-odm.img' '$root21' '$port21' >'$work/missingimg.out' 2>&1"
check "missing donor vendor image is reported" \
    grep -q 'donor vendor image .*missing-vendor.img not found' "$work/missingimg.out"
check "missing donor odm image is reported" \
    grep -q 'donor odm image .*missing-odm.img not found' "$work/missingimg.out"

# ---------------------------------------------------------------------------
# wiring in port.sh
check "port.sh defaults HW_CODEC_FIX to true" \
    grep -q '^HW_CODEC_FIX=\${HW_CODEC_FIX:-true}' "$repo/scripts/port.sh"
check "port.sh calls hw_codec_fix before repack" \
    grep -q '^    hw_codec_fix ' "$repo/scripts/port.sh"
check "port.sh passes base and port trees plus sku to hw_codec_fix.py" \
    grep -q 'hw_codec_fix.py" --sku "$TARGET_DEVICE" "$B_FS" "$P_FS"' "$repo/scripts/port.sh"
check "port.sh passes donor vendor/odm images to hw_codec_fix.py" \
    grep -q -- '--donor-vendor "$P_IMG/vendor.img"' "$repo/scripts/port.sh"
check "port.sh keeps donor images until hw_codec_fix has run" \
    bash -c "grep -n 'hw_codec_fix  #' '$repo/scripts/port.sh' | head -n1 | cut -d: -f1 | \
             { read -r a; grep -n 'rm -f \"\$P_IMG/vendor.img\"' '$repo/scripts/port.sh' | head -n1 | cut -d: -f1 | \
               { read -r b; test \"\$a\" -lt \"\$b\"; }; }"
check "donor images are cleaned up after hw_codec_fix" \
    grep -q 'rm -f "$P_IMG/vendor.img"' "$repo/scripts/port.sh"
eval "$(sed -n '/^is_true()/p;/^in_list()/p;/^donor_unpack_partitions()/,/^}/p' "$repo/scripts/port.sh")"
parts_scan=$(PORT_PARTITIONS="system system_ext product mi_ext" HW_CODEC_FIX=true donor_unpack_partitions)
parts_nofix=$(PORT_PARTITIONS="system system_ext product mi_ext" HW_CODEC_FIX=false donor_unpack_partitions)
parts_listed=$(PORT_PARTITIONS="system vendor odm" HW_CODEC_FIX=true donor_unpack_partitions)
check "port.sh unpacks donor vendor/odm images for hw_codec_fix even when not ported" \
    bash -c "[[ ',$parts_scan,' == *,vendor,* && ',$parts_scan,' == *,odm,* ]]"
check "port.sh keeps the configured donor partitions in the unpack list" \
    bash -c "[[ ',$parts_scan,' == *,system,* && ',$parts_scan,' == *,mi_ext,* ]]"
check "port.sh does not unpack extra donor images when HW_CODEC_FIX is off" \
    bash -c "[[ ',$parts_nofix,' != *,vendor,* && ',$parts_nofix,' != *,odm,* ]]"
check "port.sh does not duplicate donor vendor/odm already in PORT_PARTITIONS" \
    test "$parts_listed" = "system,vendor,odm"
check "port.sh uses donor_unpack_partitions for the donor unpack" \
    grep -q 'unpack_rom "$port_file" "$P_IMG" port "$port_unpack"' "$repo/scripts/port.sh"
check "validate workflow runs this test" \
    grep -q 'tests/test_hw_codec_fix.sh' "$repo/.github/workflows/validate.yml"

exit "$fail"
