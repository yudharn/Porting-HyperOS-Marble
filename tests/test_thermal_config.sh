#!/usr/bin/env bash
# Regression test for the ThermalFix67W 67W charging thermal config set.
# The 25 profiles under devices/marble/vendor/etc are the exact contents of
# the Builder ThermalFix67W.zip release; apply_device_files() copies them over
# the base vendor image at build time.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
therm="$repo/devices/marble/vendor/etc"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

manifest="$work/thermal.sha256"
cat > "$manifest" <<'EOF'
bb63cd286b187c7a7acd28c0c4b1cc1ecbdd98eaa87e57f3d3b7894c74a0c027  thermal-4k.conf
34012a6f2af22e57c5889b78530c8003ee1263086e402ea0f826b1a6cbd7d5e7  thermal-camera.conf
a47f5120462f4988c21675b8fb9223373c2eef05889b93546735a5e388a078c5  thermal-cclassvideo.conf
f9f629d9c46acb5ccac6e0e359acefd045452d783c46b8682ec56dc32d2dbfa4  thermal-cgame.conf
cf19e9b7f3c5d5c9a2f9de243714023bb684517d11c184869b5e1244fb2a35b1  thermal-chg-only.conf
588cb3ecf45972ea4f9aa0d7e1a3a4844864b200af4d1de0f832f72279b87735  thermal-class0.conf
52b3761c5da724f2eb63150a21dbc3be6656d47483e1590737ee7861ea566975  thermal-dolbyvision.conf
ebb9c67b2768d558ce47631099a8c415d244fc7af5383f7b16a7bb4f149fc9fa  thermal-hp-mgame.conf
365e01a2f43d2a67a438cb0c4e255771394e9b1d848d7ced0e542dd55d3e73a3  thermal-hp-normal.conf
38b598b4dfc15798ceb53e5e2981bf74d1ecc11aedc5fb9618fc17402946eba7  thermal-huanji.conf
140f527efb4f15764698c2bd1e56d917bd9b8abfca9ad0442e737319535c14a2  thermal-mgame.conf
8076b119f3d2555090a61bb8abf2943591a41fd9594aa80700e7807553356319  thermal-navigation.conf
ad17c980015273f8c3aac89630ad9d67149b19f8500a1599a8e065ddd423b7b6  thermal-nolimits.conf
18fe643895514a3de9fa79a1013908cf18056a442923ff547dc75e3fe820a761  thermal-normal.conf
63169f62a7e20d597e575fd587c9944ced4798ca8d527eade4593af10392b8c7  thermal-per-cclassvideo.conf
f7999a2bd59b4ebb574a080098971ae6908602e76471372dfe8e7419f84b5ccc  thermal-per-cgame.conf
49c973fa9bec403fa3f0cf1c94b8bcc18021d57236abd468a62e122435cfb5f5  thermal-per-class0.conf
d009ade5e47f5748add447f93cbfe55fd22b054739b26d6aaa33c726cf97705c  thermal-per-navigation.conf
4c79551427195a760971582f363d3046c7f7b753d7b94337a867a07aabe3ce63  thermal-per-normal.conf
cecc2c5b61212aa1b0d6a01dd72e2bbcfd86ec74cfa450da4d27fc01841c269b  thermal-per-video.conf
ec1b78343fae2b211f640c14081c19a69b5c96260637bcf6e6dfdc3c42bd9252  thermal-phone.conf
8283e8a1b75d8f4378d952bd05fc5dc0bb337835aba5e2e2ced230353b1f5c21  thermal-tgame.conf
f68f17b79fbe6c7dd273673488843e518aa0c3dc3eda22e5a20722f4b5ad6c8a  thermal-video.conf
89109bc4a131d2128824a7a6d9d5f347df53b508a891d20126a8b24fe928e3ad  thermal-videochat.conf
40f5e84191d8df429c4d717446d64a3cdce9ac298e0a0fcae5dbb39d5a1316ea  thermal-yuanshen.conf
EOF

if (cd "$therm" && sha256sum -c "$manifest") >"$work/sums.out" 2>&1; then
    echo "ok: all 25 thermal profiles match ThermalFix67W.zip"
else
    echo "FAIL: thermal profiles do not match ThermalFix67W.zip"
    cat "$work/sums.out"
    fail=1
fi

chg="$therm/thermal-chg-only.conf"
check "thermal-chg-only.conf uses the 67W CPU step thresholds" \
    grep -qF $'trig\t47000\t49000\t51000\t53000\t55000' "$chg"
check "thermal-chg-only.conf uses the raised battery monitor thresholds" \
    grep -qF $'trig\t44000\t46000\t47500\t49000\t50500\t52000' "$chg"

for f in thermal-engine.conf thermal-map.conf thermal-powersave.conf thermald-devices.conf; do
    check "non-zip thermal file kept: $f" test -s "$therm/$f"
done

check "README documents the ThermalFix67W config set" \
    grep -q 'ThermalFix67W' "$repo/README.md"
check "validate workflow runs this test" \
    grep -q 'tests/test_thermal_config.sh' "$repo/.github/workflows/validate.yml"

exit "$fail"
