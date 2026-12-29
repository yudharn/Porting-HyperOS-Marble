#!/usr/bin/env bash
# Regression test for the marble runtime tweaks:
# devices/marble/vendor/etc/marble-tweaks.sh (thermal sconfig + mq-deadline),
# marble-tweaks-pm.sh (pm disable-user), the init rc services/seclabels, and
# scripts/marble_tweaks_fix.py (labels, marble_tweaks SELinux domain/CIL rules,
# stale precompiled policy removal). The scripts are only ever run on device by
# init; this test runs them against a fake sysfs root and a fake pm.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

dev="$repo/devices/marble/vendor"

# --- device artifacts
check "tweaks rc starts the sysfs script" \
    grep -qx 'service marble-tweaks /vendor/etc/marble-tweaks.sh' "$dev/etc/init/marble-tweaks.rc"
check "tweaks rc runs the sysfs service as marble_tweaks" \
    grep -qx '    seclabel u:r:marble_tweaks:s0' "$dev/etc/init/marble-tweaks.rc"
check "tweaks rc starts the pm script through sh" \
    grep -qx 'service marble-tweaks-pm /system/bin/sh /vendor/etc/marble-tweaks-pm.sh' "$dev/etc/init/marble-tweaks.rc"
check "tweaks rc runs the pm service as shell" \
    grep -qx '    seclabel u:r:shell:s0' "$dev/etc/init/marble-tweaks.rc"
check "tweaks rc starts both after boot completed" \
    grep -qx 'on property:sys.boot_completed=1' "$dev/etc/init/marble-tweaks.rc"
check "tweaks rc starts marble-tweaks-pm" \
    grep -qx '    start marble-tweaks-pm' "$dev/etc/init/marble-tweaks.rc"
check "tweaks script chmods the thermal sconfig" \
    grep -q 'chmod 0666 "$sconfig"' "$dev/etc/marble-tweaks.sh"
check "tweaks script writes profile 0" \
    grep -q 'echo 0 > "$sconfig"' "$dev/etc/marble-tweaks.sh"
check "tweaks script sets mq-deadline" \
    grep -q 'echo mq-deadline > "$queue"' "$dev/etc/marble-tweaks.sh"
check "tweaks script only sets offered schedulers" \
    grep -q 'grep -q mq-deadline "$queue"' "$dev/etc/marble-tweaks.sh"
check "tweaks script verifies the thermal write" \
    grep -q '\[ "$(cat "$sconfig"' "$dev/etc/marble-tweaks.sh"
check "tweaks script reports failures" grep -q 'exit $rc' "$dev/etc/marble-tweaks.sh"
check "tweaks script tolerates missing entries" \
    grep -q '\[ -f "$queue" \] || continue' "$dev/etc/marble-tweaks.sh"
check "pm script uses disable-user" \
    grep -q 'disable-user --user 0 "$pkg"' "$dev/etc/marble-tweaks-pm.sh"
check "pm script tolerates a missing pm" \
    grep -q '\[ -x "$pm_bin" \] || exit 0' "$dev/etc/marble-tweaks-pm.sh"

# --- port.sh wiring
check "port.sh defines marble_tweaks_fix" grep -q '^marble_tweaks_fix()' "$repo/scripts/port.sh"
check "port.sh calls marble_tweaks_fix in main" grep -q '^    marble_tweaks_fix' "$repo/scripts/port.sh"

# --- functional check: the sysfs script against a fake root
mkdir -p "$work/sys/class/thermal/thermal_message" "$work/sys/block/sda/queue" \
         "$work/sys/block/dm-0/queue"
printf '9\n' > "$work/sys/class/thermal/thermal_message/sconfig"
chmod 0644 "$work/sys/class/thermal/thermal_message/sconfig"
printf '[none] mq-deadline kyber bfq\n' > "$work/sys/block/sda/queue/scheduler"
printf 'none\n' > "$work/sys/block/dm-0/queue/scheduler"
sh "$dev/etc/marble-tweaks.sh" "$work/sys"
check "thermal sconfig is world writable" test "$(stat -c %a "$work/sys/class/thermal/thermal_message/sconfig")" = 666
check "thermal sconfig set to profile 0" \
    test "$(cat "$work/sys/class/thermal/thermal_message/sconfig")" = 0
check "sda scheduler is mq-deadline" \
    test "$(cat "$work/sys/block/sda/queue/scheduler")" = mq-deadline
check "dm-0 without mq-deadline is left alone" \
    test "$(cat "$work/sys/block/dm-0/queue/scheduler")" = none
mkdir -p "$work/empty"
check "missing sysfs nodes are a no-op" sh "$dev/etc/marble-tweaks.sh" "$work/empty"

# --- functional check: the pm script against a fake pm
cat > "$work/pm" <<EOF
#!/bin/sh
printf '%s\\n' "\$*" >> "$work/pm.log"
exit 1
EOF
chmod +x "$work/pm"
check "pm failures do not fail the script" sh "$dev/etc/marble-tweaks-pm.sh" "$work/pm"
check "pm disable-user called for analytics" grep -qx 'disable-user --user 0 com.miui.analytics' "$work/pm.log"
check "pm disable-user called for msa" grep -qx 'disable-user --user 0 com.miui.msa.global' "$work/pm.log"
check "pm disable-user called for bugreport" grep -qx 'disable-user --user 0 com.miui.bugreport' "$work/pm.log"
check "all three packages attempted after a failure" test "$(wc -l < "$work/pm.log")" -eq 3
check "missing pm is a no-op" sh "$dev/etc/marble-tweaks-pm.sh" "$work/no-pm"

# --- helper: labels, CIL domain/rules and stale policy removal
root="$work/b"
mkdir -p "$root/config" "$root/vendor/etc/init" "$root/vendor/etc/selinux" "$root/odm/etc/selinux"
cp "$dev/etc/init/marble-tweaks.rc" "$root/vendor/etc/init/"
cp "$dev/etc/marble-tweaks.sh" "$dev/etc/marble-tweaks-pm.sh" "$root/vendor/etc/"
printf '/ 0 0 0755\n' > "$root/config/vendor_fs_config"
printf '/ u:object_r:vendor_file:s0\n' > "$root/config/vendor_file_contexts"
printf '/vendor/etc/init/foo\\.rc u:object_r:vendor_configs_file:s0\n' \
    > "$root/vendor/etc/selinux/vendor_file_contexts"
printf '(type shell)\n' > "$root/vendor/etc/selinux/vendor_sepolicy.cil"
touch "$root/odm/etc/selinux/precompiled_sepolicy" \
      "$root/odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"

python3 "$repo/scripts/marble_tweaks_fix.py" "$root" > "$work/first.out" 2>&1
check "helper succeeds" test -s "$work/first.out"
check "rc fs_config entry" grep -qx 'vendor/etc/init/marble-tweaks\.rc 0 0 0644' "$root/config/vendor_fs_config"
check "script fs_config entry is executable" grep -qx 'vendor/etc/marble-tweaks\.sh 0 0 0755' "$root/config/vendor_fs_config"
check "pm script fs_config entry" grep -qx 'vendor/etc/marble-tweaks-pm\.sh 0 0 0644' "$root/config/vendor_fs_config"
check "script gets marble_tweaks_exec" \
    grep -qxF '/vendor/etc/marble-tweaks\.sh u:object_r:marble_tweaks_exec:s0' "$root/config/vendor_file_contexts"
check "rc gets vendor_configs_file" \
    grep -qxF '/vendor/etc/init/marble-tweaks\.rc u:object_r:vendor_configs_file:s0' "$root/config/vendor_file_contexts"
check "pm script gets vendor_configs_file" \
    grep -qxF '/vendor/etc/marble-tweaks-pm\.sh u:object_r:vendor_configs_file:s0' "$root/config/vendor_file_contexts"
check "runtime file_contexts labels the script" \
    grep -qF '/(vendor|system/vendor)/etc/marble-tweaks\.sh u:object_r:marble_tweaks_exec:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"
check "runtime file_contexts labels the rc" \
    grep -qF '/(vendor|system/vendor)/etc/init/marble-tweaks\.rc u:object_r:vendor_configs_file:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"
cil="$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "CIL declares the marble_tweaks domain" grep -qx '(type marble_tweaks)' "$cil"
check "CIL puts marble_tweaks in domain" grep -qx '(typeattributeset domain (marble_tweaks))' "$cil"
check "CIL declares the exec type" grep -qx '(type marble_tweaks_exec)' "$cil"
check "CIL marks the exec type vendor_file_type" \
    grep -qx '(typeattributeset vendor_file_type (marble_tweaks_exec))' "$cil"
check "CIL allows init to exec the script" \
    grep -qx '(allow init marble_tweaks_exec (file (read open getattr map execute)))' "$cil"
check "CIL allows the init transition" grep -qx '(allow init marble_tweaks (process (transition)))' "$cil"
check "CIL allows the script as entrypoint" \
    grep -qx '(allow marble_tweaks marble_tweaks_exec (file (entrypoint read open getattr map execute)))' "$cil"
check "CIL allows the sysfs write" \
    grep -qx '(allow marble_tweaks sysfs (file (open read getattr setattr write)))' "$cil"
check "CIL allows the block sysfs write" \
    grep -qx '(allow marble_tweaks sysfs_devices_block (file (open read getattr setattr write)))' "$cil"
check "no thermal rule when sysfs_thermal is undeclared" \
    bash -c "! grep -q sysfs_thermal '$cil'"
port="$work/port"; th="$work/th"
mkdir -p "$port/system/system/etc/selinux"
printf '(type sysfs_thermal)\n' > "$port/system/system/etc/selinux/plat_sepolicy.cil"
cp -a "$root" "$th"
python3 "$repo/scripts/marble_tweaks_fix.py" "$th" "$port" > "$work/th.out" 2>&1
for rule in '(file (open read getattr setattr write))' '(dir (search open read getattr))' \
            '(lnk_file (read getattr open))'; do
    check "thermal rule $rule" \
        grep -qxF "(allow marble_tweaks sysfs_thermal $rule)" "$th/vendor/etc/selinux/vendor_sepolicy.cil"
done
check "port.sh does not invoke the runtime tweak helper" \
    bash -c "! grep -q 'marble_tweaks_fix\\.py' '$repo/scripts/port.sh'"
check "CIL allows chmod through toybox" \
    grep -qx '(allow marble_tweaks toolbox_exec (file (read open getattr map execute execute_no_trans)))' "$cil"
check "precompiled policy removed so init compiles CIL" \
    test ! -e "$root/odm/etc/selinux/precompiled_sepolicy"
check "precompiled sha marker removed" \
    test ! -e "$root/odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"

# idempotent: a second run does not duplicate entries
python3 "$repo/scripts/marble_tweaks_fix.py" "$root" > "$work/second.out" 2>&1
check "second run reports prepared" grep -q 'already prepared' "$work/second.out"
check "fs_config entry not duplicated" \
    test "$(grep -c '^vendor/etc/marble-tweaks\.sh ' "$root/config/vendor_fs_config")" -eq 1
check "CIL rules not duplicated" \
    test "$(grep -c '^(type marble_tweaks)$' "$cil")" -eq 1

# a missing device file fails loudly
rm -rf "$work/broken"
mkdir -p "$work/broken/config" "$work/broken/vendor/etc/selinux"
printf '/ 0 0 0755\n' > "$work/broken/config/vendor_fs_config"
printf '/ u:object_r:vendor_file:s0\n' > "$work/broken/config/vendor_file_contexts"
printf '\n' > "$work/broken/vendor/etc/selinux/vendor_file_contexts"
printf '\n' > "$work/broken/vendor/etc/selinux/vendor_sepolicy.cil"
if python3 "$repo/scripts/marble_tweaks_fix.py" "$work/broken" > "$work/broken.out" 2>&1; then
    echo "FAIL: missing device files should fail the helper"; fail=1
else
    echo "ok: missing device files fail the helper"
fi
check "missing device file named in the error" grep -q 'missing vendor/etc/init/marble-tweaks.rc' "$work/broken.out"

# a missing vendor CIL fails loudly
mkdir -p "$work/nocil/vendor/etc/init" "$work/nocil/config"
cp "$dev/etc/init/marble-tweaks.rc" "$work/nocil/vendor/etc/init/"
cp "$dev/etc/marble-tweaks.sh" "$dev/etc/marble-tweaks-pm.sh" "$work/nocil/vendor/etc/"
printf '/ 0 0 0755\n' > "$work/nocil/config/vendor_fs_config"
printf '/ u:object_r:vendor_file:s0\n' > "$work/nocil/config/vendor_file_contexts"
mkdir -p "$work/nocil/vendor/etc/selinux"
printf '\n' > "$work/nocil/vendor/etc/selinux/vendor_file_contexts"
if python3 "$repo/scripts/marble_tweaks_fix.py" "$work/nocil" > "$work/nocil.out" 2>&1; then
    echo "FAIL: missing vendor CIL should fail the helper"; fail=1
else
    echo "ok: missing vendor CIL fails the helper"
fi
check "missing vendor CIL named in the error" grep -q 'vendor_sepolicy.cil missing' "$work/nocil.out"

# --- runtime tweaks stay disabled even when extra_props is enabled
eval "$(sed -n '/^marble_tweaks_fix()/,/^}/p' "$repo/scripts/port.sh")"
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die()  { printf 'DIE %s\n' "$*"; exit 1; }
# shellcheck disable=SC2034
SCRIPT_DIR="$repo/scripts"
# shellcheck disable=SC2034
DEVICE_FILES_DIR="$repo/devices/marble"
# shellcheck disable=SC2034
WORK="$work/work"; mkdir -p "$WORK"
# shellcheck disable=SC2034
P_FS="$work/port"

make_gate() { # dir
    local gate=$1
    mkdir -p "$gate/config" "$gate/vendor/etc/init" "$gate/vendor/etc/selinux" "$gate/odm/etc/selinux"
    cp "$dev/etc/init/marble-tweaks.rc" "$gate/vendor/etc/init/"
    cp "$dev/etc/marble-tweaks.sh" "$dev/etc/marble-tweaks-pm.sh" "$gate/vendor/etc/"
    printf '/ 0 0 0755\n' > "$gate/config/vendor_fs_config"
    printf '/ u:object_r:vendor_file:s0\n' > "$gate/config/vendor_file_contexts"
    printf '\n' > "$gate/vendor/etc/selinux/vendor_file_contexts"
    printf '\n' > "$gate/vendor/etc/selinux/vendor_sepolicy.cil"
    touch "$gate/odm/etc/selinux/precompiled_sepolicy"
}

gate="$work/gate-off"
make_gate "$gate"
B_FS="$gate" EXTRA_PROPS=off marble_tweaks_fix > "$work/gate-off.out" 2>&1
check "off: rc removed" test ! -e "$gate/vendor/etc/init/marble-tweaks.rc"
check "off: sysfs script removed" test ! -e "$gate/vendor/etc/marble-tweaks.sh"
check "off: pm script removed" test ! -e "$gate/vendor/etc/marble-tweaks-pm.sh"
check "off: logged as skipped" grep -q 'marble-tweaks: skipped (runtime device tweaks are disabled' "$work/gate-off.out"
check "off: EXTRA_PROPS logged" grep -q 'EXTRA_PROPS=off' "$work/gate-off.out"
check "off: no marble_tweaks SELinux domain" bash -c "! grep -q '(type marble_tweaks)' '$gate/vendor/etc/selinux/vendor_sepolicy.cil'"

gate="$work/gate-on"
make_gate "$gate"
B_FS="$gate" EXTRA_PROPS=true marble_tweaks_fix > "$work/gate-on.out" 2>&1
check "true: rc removed" test ! -e "$gate/vendor/etc/init/marble-tweaks.rc"
check "true: sysfs script removed" test ! -e "$gate/vendor/etc/marble-tweaks.sh"
check "true: pm script removed" test ! -e "$gate/vendor/etc/marble-tweaks-pm.sh"
check "true: logged as disabled" grep -q 'marble-tweaks: skipped (runtime device tweaks are disabled' "$work/gate-on.out"
check "true: EXTRA_PROPS logged" grep -q 'EXTRA_PROPS=true' "$work/gate-on.out"
check "true: no marble_tweaks SELinux domain" bash -c "! grep -q '(type marble_tweaks)' '$gate/vendor/etc/selinux/vendor_sepolicy.cil'"
check "true: precompiled policy untouched" test -f "$gate/odm/etc/selinux/precompiled_sepolicy"

gate="$work/gate-all"
make_gate "$gate"
B_FS="$gate" EXTRA_PROPS=all marble_tweaks_fix > "$work/gate-all.out" 2>&1
check "all: rc removed" test ! -e "$gate/vendor/etc/init/marble-tweaks.rc"
check "all: scripts removed" test ! -e "$gate/vendor/etc/marble-tweaks.sh"
check "all: pm script removed" test ! -e "$gate/vendor/etc/marble-tweaks-pm.sh"
check "all: logged as disabled" grep -q 'marble-tweaks: skipped (runtime device tweaks are disabled' "$work/gate-all.out"
check "all: no marble_tweaks SELinux domain" bash -c "! grep -q '(type marble_tweaks)' '$gate/vendor/etc/selinux/vendor_sepolicy.cil'"

exit "$fail"
