# Select only from real device data. A failed query must never choose a payload.
select_thermal_profile() {
    model=$(/var/jb/usr/sbin/sysctl -n hw.machine) || return 1
    build=$(/var/jb/usr/sbin/sysctl -n kern.osversion) || return 1
    case "$model:$build" in
        iPad14,6:20B82) profile=native ;;
        iPad[0-9]*:20[[:upper:]][0-9]*|iPad[0-9]*:21[[:upper:]][0-9]*) profile=universal ;;
        *)
            echo 'ThermalLightControl supports iPadOS 16–17 on iPad. 不支持此机型或系统构建。' >&2
            return 1 ;;
    esac
}
