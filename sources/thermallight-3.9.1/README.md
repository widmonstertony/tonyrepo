# ThermalLightControl 3.9.1 (Universal iPadOS 16–17)

Unified `arm64 + arm64e` universal build bringing all four `3.9.0` fixes to **both iPadOS 16 and iPadOS 17** iPads (including `arm64` devices like `iPad7,2` / iPadOS 17.7.11 and `arm64e` devices like `iPad14,6` / iPadOS 16.1):

1. **Indoor `DynSliderCap` / `BrightnessRestrictions` fix** with dynamic per-panel `_maxNits` calibration (500 nit Air / 600 nit Pro / 1600 nit XDR) that never fights lower slider positions or screen-off transitions.
2. **Full `BrightnessWeakCap` (soft cap) + `MaxBrightness` + multi-path coverage** across `thermalmonitord` (`BackLightCC`, `BrightnessSystemClient`) and `backboardd` (`BrightnessSystemInternal`, `BLControl`, `CBDisplayContaineriOS`, `CBDisplayModuleiOS`, `CBBrightnessProxyCA`, `CBCAManager`, `CBEDRModule`, `CBSBIM`), plus the optional verified `20B82` native `CoreBrightness + 0xFDF10` entry strictly gated on `iPad14,6 / 20B82` + UUID + 384-byte SHA-256.
3. **CPMS power-budget pipeline** (`CPMSAgent` callback wrapping for already-registered and future clients + synchronous power-budget queries + `CPMS.CLTM.Cap` / `CPMS.UPO.Cap` / `CPMS.HDR.Cap` notifications).
4. **Fast 3-second activation, post-load cap reset, and state-change-only 64 KB rotating logs** (with automatic cleanup of oversized legacy logs on both iPadOS 16 and 17).
