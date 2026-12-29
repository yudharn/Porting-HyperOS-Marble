#!/system/bin/sh
# Disable the telemetry packages after boot, started by init as shell from
# devices/marble/vendor/etc/init/marble-tweaks.rc (the shell domain can reach
# the package manager; the marble_tweaks domain cannot).
#
# Optional argument: pm binary to use, for the regression test.
pm_bin=${1:-/system/bin/pm}

# No package manager (or a build without it): nothing to do.
[ -x "$pm_bin" ] || exit 0

# disable-user must not fail the boot when a package is already gone.
for pkg in com.miui.analytics com.miui.msa.global com.miui.bugreport; do
    "$pm_bin" disable-user --user 0 "$pkg" >/dev/null 2>&1
done

exit 0
