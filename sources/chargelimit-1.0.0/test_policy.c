#include "src/ChargePolicy.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    unsigned cases = 0;

    // 1. Config normalization & resume threshold
    CLChargeConfig c = CLNormalizeConfig((CLChargeConfig){true, 80, 5, CL_METHOD_AUTO});
    assert(c.limit_percent == 80 && c.hysteresis == 5 && CLResumePercent(c) == 75);
    c = CLNormalizeConfig((CLChargeConfig){true, 30, 1, (CLControlMethod)99});
    assert(c.limit_percent == 50 && c.hysteresis == 2 && c.method == CL_METHOD_AUTO);
    c = CLNormalizeConfig((CLChargeConfig){true, 100, 30, CL_METHOD_PREDICTIVE});
    assert(c.limit_percent == 95 && c.hysteresis == 20 && CLResumePercent(c) == 75);
    cases += 3;

    // 2. Normal stop at 80%, hold in deadband (76..79%), resume at 75%
    CLChargeConfig cfg = {true, 80, 5, CL_METHOD_AUTO};
    CLPolicyState st = {false, CL_METHOD_PREDICTIVE};
    CLBatterySnapshot snap = {
        .valid = true, .capacity = 79, .is_charging = true,
        .external_connected = true, .external_charge_capable = true,
        .predictive_inhibit = false, .has_predictive_key = true,
        .instant_amperage_ma = 1500, .adapter_present = true,
    };
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_NONE && !st.inhibited);

    snap.capacity = 80;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_INHIBIT_CHARGE && st.inhibited);

    // Hardware now inhibited in bypass mode
    snap.is_charging = false;
    snap.predictive_inhibit = true;
    snap.instant_amperage_ma = -10;
    assert(CLClassifyPowerFlow(&snap) == CL_FLOW_BYPASS);
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_NONE && st.inhibited);

    // Deadband 77%: stay inhibited
    snap.capacity = 77;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_NONE && st.inhibited);

    // Simulate powerd clearing PredictiveChargingInhibit in deadband -> re-assert inhibit!
    snap.is_charging = true;
    snap.predictive_inhibit = false;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_INHIBIT_CHARGE && st.inhibited);

    // Drop to 75% -> allow charging again!
    snap.capacity = 75;
    snap.is_charging = false;
    snap.predictive_inhibit = true;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_ALLOW_CHARGE && !st.inhibited);
    cases += 6;

    // 3. Auto-fallback from PredictiveChargingInhibit -> IsCharging when hardware ignores method 1
    st.inhibited = true;
    st.active_method = CL_METHOD_PREDICTIVE;
    snap.capacity = 82;
    snap.is_charging = true;
    snap.predictive_inhibit = false;
    assert(CLHandleVerifyResult(cfg, &snap, &st) == true);
    assert(st.active_method == CL_METHOD_ISCHARGING);
    // Does not flip again if already on ISCHARGING
    assert(CLHandleVerifyResult(cfg, &snap, &st) == false);
    cases += 2;

    // 4. Emergency low-battery safety floor (<= 10%) ALWAYS forces allow charging
    st.inhibited = true;
    snap.capacity = 10;
    snap.is_charging = false;
    snap.predictive_inhibit = true;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_ALLOW_CHARGE && !st.inhibited);
    cases++;

    // 5. Disabled switch ALWAYS restores charging
    st.inhibited = true;
    cfg.enabled = false;
    snap.capacity = 85;
    snap.is_charging = false;
    snap.predictive_inhibit = true;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_ALLOW_CHARGE && !st.inhibited);
    cases++;

    // 6. Unplugged clears inhibit state
    cfg.enabled = true;
    st.inhibited = true;
    snap.capacity = 85;
    snap.external_connected = false;
    snap.external_charge_capable = false;
    snap.adapter_present = false;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_ALLOW_CHARGE && !st.inhibited);
    assert(CLClassifyPowerFlow(&snap) == CL_FLOW_ON_BATTERY);
    cases += 2;

    // 7. Discharging on AC detection
    snap.external_connected = true;
    snap.is_charging = false;
    snap.instant_amperage_ma = -450;
    assert(CLClassifyPowerFlow(&snap) == CL_FLOW_DISCHARGING_ON_AC);
    cases++;

    printf("PASS %u ChargeLimitControl policy cases.\n", cases);
    return 0;
}
