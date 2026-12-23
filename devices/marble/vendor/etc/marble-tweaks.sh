#!/system/bin/sh
# Marble runtime tweaks, started by init as marble_tweaks from
# devices/marble/vendor/etc/init/marble-tweaks.rc.
#
# Optional argument: alternate sysfs root, used by the regression test.
# init passes no argument, so the real run uses /sys.
#
# A node that does not exist is a no-op. A node that exists but cannot be
# written is a failure: the script exits non-zero so the init log shows it
# instead of hiding the SELinux denial.
root=${1:-/sys}
rc=0

# Thermal profile: let the framework change it and start from profile 0.
# On marble /sys/class/thermal/thermal_message/sconfig is sysfs_thermal.
sconfig=$root/class/thermal/thermal_message/sconfig
if [ -f "$sconfig" ]; then
    chmod 0666 "$sconfig" 2>/dev/null || rc=1
    echo 0 > "$sconfig" 2>/dev/null || rc=1
    [ "$(cat "$sconfig" 2>/dev/null)" = 0 ] || rc=1
fi

# I/O scheduler: mq-deadline on every block device that offers it.
for queue in "$root"/block/*/queue/scheduler; do
    [ -f "$queue" ] || continue
    grep -q mq-deadline "$queue" 2>/dev/null || continue
    echo mq-deadline > "$queue" 2>/dev/null || rc=1
done

exit $rc
