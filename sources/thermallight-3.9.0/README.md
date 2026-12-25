# ThermalLightControl 3.9.0

Fixes all four remaining dimming and loader issues observed on iPad14,6 (M2 iPad Pro 12.9", iPadOS 16.1 / 20B82):

1. **Indoor `DynSliderCap` / `BrightnessRestrictions` (600 -> 499.8 nit)**:
   Neutralizes `BrightnessRestrictions` (`max_Factor = 0.833`) and `DynamicSliderEnable`, lifts `DynSliderCap` / `NitsCap` to the calibrated 600-nit SDR maximum, and restores `NitsPhysical` / `NitsSDR` up to `min(Nits, 600)` without ever fighting lower slider positions or screen-off transitions. Also lifts `CBBrightnessProxyCA setBrightnessLimit:` (`BLNitsCap`) and thread-scoped clamped `setSDRBrightness:` (`IOMFBBrightnessLevel`).
2. **`BrightnessWeakCap` (soft cap) and multi-path `min(...)` caps**:
   Retains the verified 20B82 native `cltm` entry (`CoreBrightness + 0xFDF10`) while restoring sender-side (`BackLightCC` `setMaxLICeiling:` / `setMaxLICeilingSoft:` and `BrightnessSystemClient`) and receiver-side (`BrightnessSystemInternal`, `BLControl`, `CBDisplayContaineriOS`, `CBDisplayModuleiOS`) coverage for `MaxBrightness`, `BrightnessWeakCap`, and `BackLight_maxLI`, plus RTPLC / EDR / SBIM neutralization.
3. **CPMS power budget pipeline**:
   Covers both `CPMSAgent` (wrapping already-registered `CPMSClientDescription` callbacks at injection time as well as future registrations and synchronous `copyPowerBudgetForRequest:` / `requestPowerBudget:` queries) and CoreBrightness `CPMS.CLTM.Cap` / `CPMS.UPO.Cap` / `CPMS.HDR.Cap` notifications.
4. **Fast activation, pre-load cap reset, and bounded logging**:
   Reduces settle delay from 20s + 7s to 3s + fast 1s `hookcheck` polling, resets caps that took effect before injection (both inside `backboardd` and via `thermallightctl reset`), logs only on state transitions with automatic 64 KB rotation, and cleans up oversized legacy logs on upgrade.

## Build and test

```sh
python3 sources/thermallight-3.9.0/package.py
python3 -m unittest discover -s sources/thermallight-3.9.0 -p 'test_*.py' -v
```
