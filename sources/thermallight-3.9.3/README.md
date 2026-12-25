# ThermalLightControl 3.9.3

Universal (`arm64` + `arm64e`) build for iPadOS 16–17 rootless jailbreaks.

## What's New in 3.9.3
- **Live Max Full-Blood Nit in Settings (`ThermalLightSettings.bundle`)**: Native `PSListController` Settings pane showing real-time hardware max nit (`BLNitsCap` / panel SDR & HDR ceiling), current actual nit (`IOMFBBrightnessLevel` / `NitsPhysical`), CoreBrightness caps, hook status, interception counts, enable switch, and one-tap Refresh / Reset Caps actions.
- **Fixed iPadOS 17 (`iPad7,2`) Legacy Circuit-Breaker Lockout**: `preinst` and `thermallight-autoload` now clear stale failed-attempt barriers from older versions (e.g. `version=3.7.1`) while preserving same-version crash protection.
- **Enhanced `thermallightctl status`**: Prints a dedicated top-level max full-blood nit headline (`最高满血亮度`) alongside SDR/HDR panel ceilings and real-time brightness.
