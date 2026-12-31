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
    CLPolicyState st = {false, CL_METHOD_PREDICTIVE, false};
    CLBatterySnapshot snap = {
        .valid = true, .has_amperage = true, .capacity = 79, .is_charging = true,
        .external_connected = true, .external_charge_capable = true,
        .predictive_inhibit = false, .has_predictive_key = false,
        .instant_amperage_ma = 1500, .adapter_details_ac = true, .adapter_present = true,
    };
    snap.capacity = 78;
    assert(CLShouldPollSoon(cfg,&snap,&st));
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_NONE && !st.inhibited);
    snap.capacity = 79;
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_INHIBIT_CHARGE && st.inhibited);
    assert(!CLStopConfirmed(&snap,&st));
    snap.capacity = 80;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_INHIBIT_CHARGE && st.inhibited);

    // Write-only PredictiveChargingInhibit not echoed back, but IsCharging=0 & bypass amp ~0 -> steady!
    snap.is_charging = false;
    snap.instant_amperage_ma = -10;
    assert(CLClassifyPowerFlow(&snap) == CL_FLOW_BYPASS);
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_NONE && st.inhibited);

    // Positive charging current > 150 mA even with IsCharging=0 still counts as charging!
    snap.instant_amperage_ma = 800;
    assert(CLSnapshotIsActivelyCharging(&snap) == true);
    assert(CLClassifyPowerFlow(&snap) == CL_FLOW_CHARGING);
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_INHIBIT_CHARGE && st.inhibited);
    snap.instant_amperage_ma = -10;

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
    cases += 8;

    // 3. Automatic fallback: PREDICTIVE -> ISCHARGING only (including high-amp trigger)
    st.inhibited = true;
    st.active_method = CL_METHOD_PREDICTIVE;
    snap.capacity = 85;
    snap.is_charging = false;
    snap.external_connected = true;
    snap.instant_amperage_ma = 1200; // IsCharging=0 but still charging at +1200 mA!
    assert(CLHandleVerifyResult(cfg, &snap, &st) == true);
    assert(st.active_method == CL_METHOD_ISCHARGING);
    snap.is_charging = true;
    assert(!CLHandleVerifyResult(cfg, &snap, &st));
    assert(st.active_method == CL_METHOD_ISCHARGING);
    assert(CLHandleVerifyResult(cfg, &snap, &st) == false);
    cases += 3;

    cfg.method = CL_METHOD_INFLOW;
    // 4. CRITICAL regression test (1.0.2 fix): Tier 3 INFLOW sets ExternalConnected=0 AND may clear
    //    AdapterDetails so adapter_present becomes false. Must NOT self-reset while above resume,
    //    AND must still resume cleanly when capacity drops to <= resume!
    st.inhibited = true;
    st.active_method = CL_METHOD_INFLOW;
    snap.capacity = 85;
    snap.external_connected = false;
    snap.external_charge_capable = false;
    snap.is_charging = false;
    snap.instant_amperage_ma = -400;
    snap.adapter_details_ac = false;
    snap.adapter_present = false;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_NONE && st.inhibited);

    // Still above resume (78%) in deadband -> stays inhibited even with adapter_present=false
    snap.capacity = 78;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_NONE && st.inhibited);

    // Drops to resume threshold (75%) -> MUST restore charging even when adapter_present=false!
    snap.capacity = 75;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_ALLOW_CHARGE && !st.inhibited);
    cases += 3;

    // 5. Tier 3 INFLOW with AdapterDetails still showing AC
    st.inhibited = true;
    st.active_method = CL_METHOD_INFLOW;
    snap.capacity = 85;
    snap.adapter_details_ac = true;
    snap.adapter_present = true;
    assert(CLClassifyPowerFlow(&snap) == CL_FLOW_DISCHARGING_ON_AC);
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_NONE && st.inhibited);
    cases += 2;

    // 6. Emergency low-battery safety floor (<= 10%) ALWAYS restores charging even in Tier 3
    st.inhibited = true;
    st.active_method = CL_METHOD_INFLOW;
    snap.capacity = 10;
    snap.adapter_details_ac = false;
    snap.adapter_present = false;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_ALLOW_CHARGE && !st.inhibited);
    cases++;

    // 7. Disabled switch ALWAYS restores charging even if ExternalConnected was cut in Tier 3
    st.inhibited = true;
    st.active_method = CL_METHOD_INFLOW;
    cfg.enabled = false;
    snap.capacity = 85;
    snap.external_connected = false;
    snap.adapter_details_ac = false;
    snap.adapter_present = false;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_ALLOW_CHARGE && !st.inhibited);
    cases++;

    cfg.method = CL_METHOD_AUTO;
    // 8. Unplugged in Tier 1 clears inhibit state cleanly
    cfg.enabled = true;
    st.inhibited = true;
    st.active_method = CL_METHOD_PREDICTIVE;
    snap.capacity = 85;
    snap.adapter_details_ac = false;
    snap.adapter_present = false;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_ALLOW_CHARGE && !st.inhibited);
    assert(CLClassifyPowerFlow(&snap) == CL_FLOW_ON_BATTERY);
    cases += 2;

    // 9. Battery health calculation & Charge-to-100%-Once override
    assert(CLComputeHealthPercent(10700, 9630) > 89.9 && CLComputeHealthPercent(10700, 9630) < 90.1);
    assert(CLComputeHealthPercent(0, 9630) == 0.0);
    assert(CLComputeHealthPercent(100, 90) == 0.0); // reject percent-scaled non-mAh drivers

    cfg.enabled = true;
    st.inhibited = true;
    st.active_method = CL_METHOD_PREDICTIVE;
    st.charge_to_full_once = true;
    snap.capacity = 85;
    snap.is_charging = false;
    snap.external_connected = true;
    snap.adapter_present = true;
    snap.instant_amperage_ma = 0;
    // Above 80% with full_once -> MUST allow charging!
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_ALLOW_CHARGE && !st.inhibited && st.charge_to_full_once);

    // At 100% still topping off (+400 mA) -> stays allowed until current tapers!
    snap.capacity = 100;
    snap.is_charging = true;
    snap.instant_amperage_ma = 400;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_NONE && st.charge_to_full_once);

    // At 100% and current tapered (0 mA, is_charging=0) -> auto-clears full_once & engages bypass!
    snap.is_charging = false;
    snap.instant_amperage_ma = 0;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_INHIBIT_CHARGE && !st.charge_to_full_once && st.inhibited);

    // Unplugging while full_once active -> auto-clears cleanly
    st.charge_to_full_once = true;
    st.inhibited = false;
    snap.capacity = 88;
    snap.adapter_present = false;
    snap.external_connected = false;
    snap.adapter_details_ac = false;
    assert(CLEvaluateChargePolicy(cfg, &snap, &st) == CL_ACTION_NONE && !st.charge_to_full_once);
    cases += 7;

    cfg.method = CL_METHOD_INFLOW;
    // Replay of the phone at the final tier. "Cannot escalate" is not success.
    st = (CLPolicyState){true,CL_METHOD_INFLOW,false};
    snap = (CLBatterySnapshot){.valid=true,.has_amperage=true,.capacity=80,.is_charging=true,
        .instant_amperage_ma=223,.external_connected=true,.adapter_present=true};
    assert(!CLHandleVerifyResult(cfg,&snap,&st) && !CLStopConfirmed(&snap,&st));
    snap.is_charging=false;snap.instant_amperage_ma=12;
    assert(!CLStopConfirmed(&snap,&st));
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_INHIBIT_CHARGE);
    assert(CLClassifyPowerFlow(&snap)==CL_FLOW_CHARGING);
    snap.adapter_present=false;snap.external_connected=false;
    assert(CLShouldPollSoon(cfg,&snap,&st));
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_INHIBIT_CHARGE);
    snap.instant_amperage_ma=0;
    snap.has_amperage=false;
    assert(!CLStopConfirmed(&snap,&st) && CLClassifyPowerFlow(&snap)==CL_FLOW_UNKNOWN);
    snap.has_amperage=true;
    assert(CLStopConfirmed(&snap,&st));
    snap.adapter_present=true;snap.external_connected=true;
    cases+=3;
    // An over-limit reading, a manual-to-auto change and repeated positive
    // current must never cause an automatic write of ExternalConnected=NO.
    cfg.method=CL_METHOD_AUTO;
    for(int pct=76;pct<=100;++pct) for(int prev=0;prev<=3;++prev)
    for(int held=0;held<=1;++held) for(int amp=0;amp<=1;++amp){
        st=(CLPolicyState){held,(CLControlMethod)prev,false};
        snap.capacity=pct;
        snap.instant_amperage_ma=amp?223:0;
        CLChargeAction action=CLEvaluateChargePolicy(cfg,&snap,&st);
        assert(st.active_method!=CL_METHOD_INFLOW);
        if (pct>=80 || (pct==79 && amp)) {
            assert(st.inhibited);
            if (!held || amp) assert(action==CL_ACTION_INHIBIT_CHARGE);
        }
        for(int tries=0;tries<3;++tries){
            CLHandleVerifyResult(cfg,&snap,&st);
            assert(st.active_method!=CL_METHOD_INFLOW);
        }
        ++cases;
    }
    snap.instant_amperage_ma=0;
    for(int limit=50;limit<=95;limit++)for(int h=2;h<=20;h++){
        cfg=(CLChargeConfig){true,limit,h,CL_METHOD_AUTO};
        st=(CLPolicyState){false,CL_METHOD_PREDICTIVE,false};
        snap.capacity=limit-1;
        snap.is_charging=false;
        assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_NONE);
        snap.is_charging=true;
        assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_INHIBIT_CHARGE);
        snap.is_charging=false;
        assert(CLStopConfirmed(&snap,&st));
        snap.capacity=limit-h;
        assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_ALLOW_CHARGE);
        cfg.method=CL_METHOD_PREDICTIVE;
        snap.capacity=limit+1;
        assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_INHIBIT_CHARGE);
        assert(st.active_method==CL_METHOD_PREDICTIVE);
        ++cases;
    }
    // Replay a complete 75 -> 79 -> 80 cycle with delayed PMU updates.
    cfg = (CLChargeConfig){true, 80, 5, CL_METHOD_AUTO};
    st = (CLPolicyState){true, CL_METHOD_INFLOW, false};
    snap = (CLBatterySnapshot){.valid=true, .has_amperage=true, .capacity=75};
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_ALLOW_CHARGE);
    snap.adapter_present=true;
    snap.external_connected=true;
    snap.is_charging=true;
    snap.instant_amperage_ma=237;
    for(int pct=76;pct<=78;++pct){
        snap.capacity=pct;
        assert(CLShouldPollSoon(cfg,&snap,&st)==(pct==78));
        assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_NONE);
    }
    snap.capacity=79;
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_INHIBIT_CHARGE);
    assert(CLHandleVerifyResult(cfg,&snap,&st) && st.active_method==CL_METHOD_ISCHARGING);
    snap.capacity=80;
    snap.instant_amperage_ma=223;
    assert(!CLHandleVerifyResult(cfg,&snap,&st) && st.active_method==CL_METHOD_ISCHARGING);
    assert(!CLHandleVerifyResult(cfg,&snap,&st) && !CLStopConfirmed(&snap,&st));
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_INHIBIT_CHARGE);
    snap.external_connected=true;
    snap.is_charging=false;
    snap.instant_amperage_ma=0;
    assert(CLStopConfirmed(&snap,&st));
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_NONE);
    snap.instant_amperage_ma=1;
    assert(!CLStopConfirmed(&snap,&st));
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_INHIBIT_CHARGE);
    ++cases;
    // iPhone X: the display can still be below resume when the gauge
    // reaches the limit. Synthetic lead-in followed by the observed 2549 mAh.
    cfg = (CLChargeConfig){true,80,5,CL_METHOD_AUTO};
    st = (CLPolicyState){0};
    snap = (CLBatterySnapshot){.valid=true, .capacity=70, .external_connected=true,
        .adapter_present=true, .is_charging=true, .instant_amperage_ma=500, .has_amperage=true,
        .raw_current_capacity_mah=1904, .raw_max_capacity_mah=2557,
        .nominal_capacity_mah=2440, .design_capacity_mah=2701};
    assert(CLShouldPollSoon(cfg,&snap,&st));
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_NONE);
    snap.raw_current_capacity_mah=1928;
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_INHIBIT_CHARGE);
    assert(CLHandleVerifyResult(cfg,&snap,&st) && st.active_method==CL_METHOD_ISCHARGING);
    ++cases;
    snap.is_charging=false;
    snap.instant_amperage_ma=0;
    snap.raw_current_capacity_mah=1952;
    st=(CLPolicyState){0};
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_INHIBIT_CHARGE);
    assert(CLStopConfirmed(&snap,&st) && !CLShouldPollSoon(cfg,&snap,&st));
    snap.capacity=80;
    snap.raw_current_capacity_mah=2549;
    assert(CLGuardLevel(&snap)==10000);
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_NONE && st.inhibited);
    snap.capacity=96;
    snap.raw_current_capacity_mah=2322;
    assert(CLGuardLevel(&snap)==9600 && !CLCanResume(cfg,&snap));
    ++cases;
    snap.capacity=74;
    snap.raw_current_capacity_mah=1831;
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_NONE && st.inhibited);
    snap.raw_current_capacity_mah=1830;
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_ALLOW_CHARGE && !st.inhibited);
    ++cases;
    // The system may independently suspend charging at 70%.
    snap.capacity=70;
    snap.raw_current_capacity_mah=1708;
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_NONE && !st.inhibited);
    snap.capacity=74;
    ++cases;
    snap.raw_current_capacity_mah=2100;
    snap.nominal_capacity_mah=0;
    assert(CLGuardLevel(&snap)>8000);
    snap.raw_max_capacity_mah=100;
    assert(CLGuardLevel(&snap)==7400);
    snap.raw_max_capacity_mah=2557;
    snap.raw_current_capacity_mah=INT32_MAX;
    assert(CLGuardLevel(&snap)==7400);
    snap.raw_current_capacity_mah=88;
    assert(CLGuardLevel(&snap)==7400);
    ++cases;
    snap.raw_current_capacity_mah=2100;
    st.charge_to_full_once=true;
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)!=CL_ACTION_INHIBIT_CHARGE && st.charge_to_full_once);
    snap.adapter_present=false;
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)!=CL_ACTION_INHIBIT_CHARGE && !st.charge_to_full_once);
    snap.adapter_present=true;
    cfg.enabled=false;
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)!=CL_ACTION_INHIBIT_CHARGE);
    cfg.enabled=true;
    snap.capacity=10;
    st.inhibited=true;
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_ALLOW_CHARGE && !st.inhibited);
    ++cases;
    snap.capacity=72;
    snap.design_capacity_mah=10800;
    snap.nominal_capacity_mah=9800;
    snap.raw_max_capacity_mah=10000;
    snap.raw_current_capacity_mah=8000;
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_INHIBIT_CHARGE);
    ++cases;
    // Replay the end-of-charge pattern seen before the discontinuity.
    cfg = (CLChargeConfig){true,80,5,CL_METHOD_AUTO};
    st = (CLPolicyState){0};
    CLTaperState guard = {0};
    CLBatterySnapshot tail = {
        .valid=true, .capacity=69, .external_connected=true, .adapter_present=true,
        .is_charging=true, .instant_amperage_ma=80, .has_amperage=true,
        .voltage_mv=4350, .target_mv=4354, .requested_ma=135, .design_capacity_mah=2701,
        .raw_current_capacity_mah=1750, .raw_max_capacity_mah=2555, .nominal_capacity_mah=2440
    };
    for (int i=0;i<12;++i) {
        snap=tail;
        CLObserveTaper(&guard,&snap,cfg,&st,true,1000+15000*i);
        assert(!snap.taper_resume && CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_NONE);
    }
    CLObserveTaper(&guard,&snap,cfg,&st,true,181000);
    assert(snap.taper_resume==64 && !CLCanResume(cfg,&snap));
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_INHIBIT_CHARGE);
    assert(CLHandleVerifyResult(cfg,&snap,&st));
    assert(st.active_method==CL_METHOD_ISCHARGING);
    ++cases;
    snap.is_charging=false;
    snap.instant_amperage_ma=0;
    snap.voltage_mv=4250;
    snap.requested_ma=0;
    CLObserveTaper(&guard,&snap,cfg,&st,true,183000);
    assert(CLStopConfirmed(&snap,&st) && snap.taper_resume==64);
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_NONE && st.inhibited);
    snap.capacity=64;
    CLObserveTaper(&guard,&snap,cfg,&st,true,240000);
    assert(snap.taper_resume==64 && !CLCanResume(cfg,&snap)); // high raw
    snap.raw_current_capacity_mah=1550;
    CLObserveTaper(&guard,&snap,cfg,&st,true,280000);
    assert(CLCanResume(cfg,&snap) && !snap.taper_resume);
    assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_ALLOW_CHARGE);
    ++cases;
    for (int test=0;test<13;test++) {
        snap=tail;
        cfg=(CLChargeConfig){true,80,5,CL_METHOD_AUTO};
        st=(CLPolicyState){0};
        guard=(CLTaperState){0};
        if (test==0) snap.target_mv=0;
        if (test==1) snap.voltage_mv=4110;
        if (test==2) snap.requested_ma=0;
        if (test==3) snap.instant_amperage_ma=0;
        if (test==4) snap.has_amperage=false;
        if (test==5) snap.design_capacity_mah=10800;
        if (test==6) st.charge_to_full_once=true;
        if (test==7) cfg.enabled=false;
        if (test==8) cfg.method=CL_METHOD_INFLOW;
        if (test==9) snap.capacity=10;
        if (test==10) snap.instant_amperage_ma=300;
        for(int i=0;i<=16;++i)
            CLObserveTaper(&guard,&snap,cfg,&st,test!=11,1000+(test==12 ? 31000 : 15000)*i);
        assert(!guard.resume && !snap.taper_resume);
        ++cases;
    }
    for (int test=0;test<4;++test) {
        guard=(CLTaperState){.resume=64};
        snap=tail;
        st=(CLPolicyState){.inhibited=true};
        if (test==0) snap.adapter_present=false;
        if (test==1) st.charge_to_full_once=true;
        if (test==2) snap.capacity=10;
        if (test==3) cfg.enabled=false;
        CLObserveTaper(&guard,&snap,cfg,&st,true,500000);
        assert(!guard.resume && !snap.taper_resume);
        assert(CLEvaluateChargePolicy(cfg,&snap,&st)==CL_ACTION_ALLOW_CHARGE);
        ++cases;
    }
    printf("PASS %u ChargeLimitControl 1.1.0 auto, manual and full-once policy cases.\n", cases);
    return 0;
}
