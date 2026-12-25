#!/var/jb/bin/sh
set -eu
. /var/jb/usr/share/thermallight/profile.sh
select_thermal_profile || exit 0
selected=$(/var/jb/usr/bin/readlink /var/jb/usr/share/thermallight/current) || exit 0
[ "$selected" = "$profile" ] || exit 0

if [ "$profile" = native ]; then
    exec /var/jb/usr/libexec/thermallight-loader-lock
fi
exec /var/jb/bin/sh /var/jb/usr/libexec/thermallight-autoload
