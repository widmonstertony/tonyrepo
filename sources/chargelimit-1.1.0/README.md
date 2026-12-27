# ChargeLimitControl 1.1.0-5

Universal (`arm64` + `arm64e`) rootless battery charge limiter for iPadOS/iOS 16–17.

## Charge ceiling and verification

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
