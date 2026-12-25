# ChargeLimitControl 1.0.1

Fixes five root causes that prevented `1.0.0-1` from stopping charging on iPadOS 16–17:

1. **Targets `IOPMPowerSource` first + multi-service write**: matches `IOPMPowerSource` before `AppleSmartBattery` (matching ChargeLimiter's default) and writes to all built-in power-source services.
2. **Adds `com.apple.private.iopmps.property-override` & `com.apple.private.iokit.batterydata` entitlements** so IOKit accepts `IORegistryEntrySetCFProperties` on iOS/iPadOS 16–17.
3. **Full 3-tier auto-escalation + PowerUI suppression**: `PredictiveChargingInhibit` (Tier 1 bypass) → `IsCharging = NO` (Tier 2) → `ExternalConnected = NO` (Tier 3 hardware inflow cut), with an 8-second verification window, 15-second heartbeat, and automatic `PowerUISmartChargeClient` suppression.
4. **Dopamine LaunchDaemon compatibility & install diagnostics**: uses `Program` + `ExecuteAllowed` without `UserName`, adds `launchctl load -w` fallback in `postinst`, and prints live `chargelimitctl status` (including last IOKit `kr` code) directly during installation.
5. **PreferenceLoader `isController=true`**: ensures Settings → Charge Limit opens cleanly on iPadOS 16–17.
