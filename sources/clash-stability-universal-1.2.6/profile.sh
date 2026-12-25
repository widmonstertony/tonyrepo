# Sourced into both maintainer scripts at build time. No user settings changed.
# Exact OS/device plus jailbreak file fingerprints; never guess a profile.
select_profile() {
    model=$(/var/jb/usr/sbin/sysctl -n hw.machine) || return 1
    build=$(/var/jb/usr/sbin/sysctl -n kern.osversion) || return 1
    hook_sha=$(/var/jb/usr/bin/sha256sum /var/jb/basebin/systemhook.dylib | /var/jb/usr/bin/cut -d' ' -f1) || return 1
    dyld_sha=$(/var/jb/usr/bin/sha256sum /var/jb/basebin/gen/dyld | /var/jb/usr/bin/cut -d' ' -f1) || return 1
    case "$model:$build:$hook_sha:$dyld_sha" in
        iPad14,6:20B82:6f16c545abda8b0eabfdf8b03542f90587956b825d9500df67889c98c50df432:486620f0c5ce26e602f0155412375d9c9d564f10b014fee2c369cd58e55751ba)
            profile=ios16_3013
            payload_sha=50284a7727f453197310af41080bd3e818d3b03d65d112d7ccb94d335b0bb969
            ;;
        iPad14,6:20B82:b4e9e7d352e53bf7e91ce8c56f985612f2606b993e1ef3a02a3b4e4f765285c5:4c5df2d35feb85398d71dbdc62a8ccb5dc479af1993cac8bb555998677317f25)
            profile=ios16_3011
            payload_sha=d9dbc5299c92274bc6160ef1666678843d06ee24bf783a6344d97e4ec01a634f
            ;;
        iPad7,2:21H461:6f16c545abda8b0eabfdf8b03542f90587956b825d9500df67889c98c50df432:ad582e595cc4e0fe53a8633c297521d80bca70525a5928c1fc543f5b013191c3)
            profile=ios17_3013
            payload_sha=93e638024885a22e91e2586f4e6128c63443c3dcae4d4686001f50b9be49e052
            ;;
        iPad7,2:21H461:d9eea18e2e1f8d038f65753f8300331052a7a558f50ba81987bfd84a157b66f5:7376f20cffb173ac297f030a4c6cce168b3215d00fbc8bb6d031a2b21ac2d5ad)
            profile=ios17_3010
            payload_sha=af5aa166f22195bcc362375cdd3bed3803c16c216c22db3c017557665d47a44e
            ;;
        *)
            echo "Unsupported device/build/jailbreak combination ($model / $build); refusing installation. 不支持此设备/构建/越狱文件组合，拒绝安装。" >&2
            return 1
            ;;
    esac
}
