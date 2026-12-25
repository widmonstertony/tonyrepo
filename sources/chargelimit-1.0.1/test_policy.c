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
    c = CLNormalizeConfig((CLChargeConfig){true, 100, 30, CL_METHOD_INFLOW});
    assert(c.limit_percent == 95 && c.hysteresis == 20 && c.method == CL_METHOD_INFLOW);
    cases += 3;

    // 2. Normal stop at 80%, deadband hold, powerd override re-assert, resume at 75%
    CLChargeConfig cfg = {true, 80, 5, CL_METHOD_AUTO};
    CLPolicyState st = {false, CL_METHOD_PREDICTIVE};
    CLBatterySnapshot snap = {
        .valid = true, .capacity = 79, .is_charging = true,
        .external_connected = true, .external_charge_capable = true,
        .predictive_inhibit = false, .has_predictive_key = false,
        .instant_amperage_ma = 1500, .adapter_details_ac = true, .adapter_present = true,
    };
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_NONE && !st.inhibited);

    snap.capacity = 80;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_INHIBIT_CHARGE && st.inhibited);

    // Write-only PredictiveChargingInhibit not echoed back, but IsCharging=0 & bypass amp ~0 -> steady!
    snap.is_charging = false;
    snap.instant_amperage_ma = -10;
    assert(CLClassifyPowerFlow(&snap) == CL_FLOW_BYPASS);
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_NONE && st.inhibited);

    // Deadband 77%: stay inhibited
    snap.capacity = 77;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_NONE && st.inhibited);

    // powerd re-enables charging in deadband -> re-assert inhibit!
    snap.is_charging = true;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_INHIBIT_CHARGE && st.inhibited);

    // Drop to 75% -> resume charging
    snap.capacity = 75;
    snap.is_charging = false;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_ALLOW_CHARGE && !st.inhibited);
    cases += 6;

    // 3. Full 3-tier auto-escalation: PREDICTIVE -> ISCHARGING -> INFLOW
    st.inhibited = true;
    st.active_method = CL_METHOD_PREDICTIVE;
    snap.capacity = 85;
    snap.is_charging = true;
    assert(CLHandleVerifyResult(cfg, &snap, &st) == true);
    assert(st.active_method == CL_METHOD_ISCHARGING);
    assert(CLHandleVerifyResult(cfg, &snap, &st) == true);
    assert(st.active_method == CL_METHOD_INFLOW);
    assert(CLHandleVerifyResult(cfg, &snap, &st) == false);
    cases += 3;

    // 4. Tier 3 INFLOW mode: ExternalConnected=0 but adapter_details_ac=1 -> stays inhibited, then resumes at 75%
    snap.external_connected = false;
    snap.external_charge_capable = false;
    snap.is_charging = false;
    snap.instant_amperage_ma = -400;
    snap.adapter_details_ac = true;
    snap.adapter_present = true;
    assert(CLClassifyPowerFlow(&snap) == CL_FLOW_DISCHARGING_ON_AC);
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_NONE && st.inhibited);
    snap.capacity = 75;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_ALLOW_CHARGE && !st.inhibited);
    cases += 3;

    // 5. Emergency low-battery safety floor (<= 10%) ALWAYS restores charging even in Tier 3
    st.inhibited = true;
    st.active_method = CL_METHOD_INFLOW;
    snap.capacity = 10;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_ALLOW_CHARGE && !st.inhibited);
    cases++;

    // 6. Disabled switch ALWAYS restores charging even if ExternalConnected was cut in Tier 3
    st.inhibited = false;
    cfg.enabled = false;
    snap.capacity = 85;
    snap.external_connected = false;
    snap.adapter_details_ac = true;
    snap.adapter_present = true;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_ALLOW_CHARGE);
    cases++;

    // 7. Unplugged clears inhibit state
    cfg.enabled = true;
    st.inhibited = true;
    snap.adapter_details_ac = false;
    snap.adapter_present = false;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_ALLOW_CHARGE && !st.inhibited);
    assert(CLClassifyPowerFlow(&snap) == CL_FLOW_ON_BATTERY);
    cases += 2;

    printf("PASS %u ChargeLimitControl 1.0.1 3-tier policy cases.\n", cases);
    return 0;
}
