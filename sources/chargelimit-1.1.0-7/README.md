# ChargeLimitControl 1.1.0-7

Universal (`arm64` + `arm64e`) rootless battery charge limiter for iPadOS/iOS 16–17.

## Early stop when the gauge jumps to full

On iPhone10,6 with the 2701 mAh design battery in automatic mode, a charging session can enter a protective hold below the configured ceiling. At 55% or higher this requires at least three continuous minutes of positive battery current up to 90 mA, requested current up to 180 mA and voltage within 15 mV of the reported 4300–4450 mV target. Gaps over 30 seconds reset the observation. These thresholds come from two recorded charging sessions and are an experimental heuristic. They do not measure true state of charge. No target voltage or current is written.

For example, a hold starting at 69% with five points of hysteresis temporarily moves the resume point to 64% for this connection. Settings and the status command show the temporary threshold. Unplugging, restarting the daemon, changing policy or using the full-charge override clears the in-memory hold. No stored preference changes.

## Charge ceiling and verification

The stop, verification and restart checks use the higher of the displayed percentage and a validated estimate from the same battery sample. The estimate divides the raw remaining mAh by the smaller usable raw or nominal full capacity. A missing or invalid pair falls back to the displayed value. The 10% recovery floor takes priority. ChargeLimitControl leaves the system Optimized Battery Charging preference alone. Zero current alone no longer triggers a restart below the resume threshold.

With an 80% ceiling and 5% hysteresis, the daemon checks every two seconds while charging near the ceiling (starting at 78%). It requests a stop at 79% on an active charge, or at 80% even if charging has already stopped. The one-point margin accounts for delayed readings and can leave the device at 79%. The configured resume threshold remains 75%.

Two seconds after an inhibit request, verification requires a successful write, a current reading at or below zero, and a cleared charging flag. Automatic mode tries predictive inhibit, then direct stop. Continued current after that prompts another policy check after three seconds. A missing reading cannot confirm a stop. The one-time full-charge override and low-battery recovery still take precedence.

Automatic mode preserves the accessory connection even above the ceiling or after repeated write failures. The command-line probe follows the same rule. Only manual input cut requests disconnection, which may interrupt accessory detection. An already high reading may remain above the ceiling on adapter power. The package does not change the displayed percentage.

For a device test, start at or below the resume threshold. Use `chargelimitctl status` and `/var/mobile/Library/Logs/chargelimitd.log` to check for the stop command, the follow-up current reading and the highest percentage after the stop. An installation on an already stopped battery cannot validate a rising charge.

## Fixes in 1.0.4
- Fixed UTF-8 log mojibake in `chargelimitd.m` (`NSString stringWithFormat:` now passes UTF-8 `NSString *` via `%@` instead of `%s`).
- Verified live on both `iPad7,2` (`AppleARMPMUCharger`, iPadOS 17.7.11) and `iPad14,6` (`AppleSmartBattery`, iPadOS 16.1).

## Fixes in 1.0.2
- Removed `ExternalConnected=@YES` pollution from Tier 1 (`PredictiveChargingInhibit`) and Tier 2 (`IsCharging`) IOKit property writes so the charger state is not reset during inhibit.
- Separated Tier 3 (`ExternalConnected=@NO`) into two sequential IOKit calls matching `ChargeLimiter`, and fixed the self-reset loop where `ExternalConnected=0` caused `CLEvaluateChargePolicy` to misread the device as unplugged and immediately re-enable charging.
- Added `dlopen` + singular `IORegistryEntrySetCFProperty` fallback, real-battery `CurrentCapacity` service filtering, positive-amperage (`> 150 mA`) verification, and verify-window throttling.
- Added dual-path preference reading (`/var/mobile/Library/Preferences` and `/var/jb/var/mobile/Library/Preferences`), `no-container` / `container-required=false` entitlements, and live daemon PID + log tail in `chargelimitctl status`.

## Build & Verify
```sh
python3 package.py
clang -std=c11 -Wall -Wextra -Werror -fsanitize=address,undefined test_policy.c -o build/test_policy && ./build/test_policy
python3 test_package.py
```
