# ChargeLimitControl 1.0.3

Universal (`arm64` + `arm64e`) rootless battery charge limiter for iPadOS/iOS 16–17.

## Fixes in 1.0.3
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
