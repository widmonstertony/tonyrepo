# ChargeLimitControl 1.0.0

Universal `arm64 + arm64e` rootless battery charge limiter for iPadOS / iOS 16–17 (supports both AppleSMC `AppleSmartBattery` devices like M2 `iPad14,6` and legacy PMU `IOPMPowerSource` / `AppleARMPMUCharger` devices like A10X `iPad7,2`).

- **Hardware bypass power**: prioritizes Apple's native `PredictiveChargingInhibit` (`IsCharging=YES, PredictiveChargingInhibit=YES`) and automatically falls back to `IsCharging=NO` if a legacy PMU ignores `PredictiveChargingInhibit`.
- **Hysteresis & safety floors**: default 80% limit / 75% resume (configurable in Settings → Charge Limit / 充电上限 or via `chargelimitctl`); hard safety floor forces charging at `<= 10%`; always restores default charging on disable, `SIGTERM`, or uninstall.
- **Zero reboot / respring needed**: standalone event-driven root LaunchDaemon (`IONotificationPort` + 60s safety heartbeat) with 64 KB state-change-only log rotation.
- **Built-in hardware probe**: run `sudo /var/jb/usr/bin/chargelimitctl probe` while plugged in for a 4-second live verification that automatically restores normal charging.
