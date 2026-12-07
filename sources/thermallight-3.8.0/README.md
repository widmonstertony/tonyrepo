# ThermalLightControl 3.8.0 package

Update ThermalLightControl from the existing [Tony Repo source](https://widmonstertony.github.io/tonyrepo/).
After installing, save and shut down VirtualMac if it is running, then manually reboot userspace in Dopamine.

The package checks the model and build before staging. iPad14,6 with build 20B82 selects the original VirtualMac-tested native cap binaries. Other iPads in the existing iPadOS 16–17 range select the original 3.7.1 binaries. The launcher checks the device again and runs only the selected profile. The installed package ID, Settings switch, CLI path and existing user preferences are preserved.

`python3 sources/thermallight-3.8.0/package.py` checks both historical package digests, assembles the two payloads, and updates only this package's APT stanza. The [native code source and device-test record](../../depictions/thermallight-rc2.html) describe the underlying iPad14,6 build.
