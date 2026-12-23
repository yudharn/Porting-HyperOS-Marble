#!/system/bin/sh
# Marble runtime tweaks, started by init as marble_tweaks from
# devices/marble/vendor/etc/init/marble-tweaks.rc.
#
# Optional argument: alternate sysfs root, used by the regression test.
# init passes no argument, so the real run uses /sys.
root=${1:-/sys}

# Thermal profile: let the framework change it and start from profile 0.
sconfig=$root/class/thermal/thermal_message/sconfig
if [ -f "$sconfig" ]; then
    chmod 0666 "$sconfig" 2>/dev/null
    echo 0 > "$sconfig" 2>/dev/null
fi

# I/O scheduler: mq-deadline on every block device that accepts it.
for queue in "$root"/block/*/queue/scheduler; do
    [ -f "$queue" ] || continue
    echo mq-deadline > "$queue" 2>/dev/null
done

exit 0
