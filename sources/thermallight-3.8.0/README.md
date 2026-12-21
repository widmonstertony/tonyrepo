# ThermalLightControl 3.8.0 package

Revision 3.8.0-2 includes parent directories before their contents so dpkg can create the profile tree on a fresh install or an upgrade from RC2. The two runtime profiles remain unchanged.

3.8.0-2 补齐了安装包中的父目录，修复首次安装或从 RC2 更新时因目录缺失导致的解包失败。两套运行程序保持不变。

Update ThermalLightControl from the existing [Tony Repo source](https://widmonstertony.github.io/tonyrepo/).
After installing, save and shut down VirtualMac if it is running, then manually reboot userspace in Dopamine.

The package checks the model and build before staging. iPad14,6 with build 20B82 selects the original VirtualMac-tested native cap binaries. Other iPads in the existing iPadOS 16–17 range select the original 3.7.1 binaries. The launcher checks the device again and runs only the selected profile. The installed package ID, Settings switch, CLI path and existing user preferences are preserved.

`python3 sources/thermallight-3.8.0/package.py` checks both historical package digests, assembles the two payloads, and updates only this package's APT stanza. The [native code source and device-test record](../../depictions/thermallight-rc2.html) describe the underlying iPad14,6 build.
