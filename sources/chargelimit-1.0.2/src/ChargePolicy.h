// Pure C11 3-tier charge-limiting state machine with hysteresis, inflow-cut latch safety,
// amperage verification, and hard battery safety floors.
#ifndef CL_CHARGE_POLICY_H
#define CL_CHARGE_POLICY_H

#include <stdbool.h>
#include <stdint.h>

typedef enum {
    CL_METHOD_AUTO = 0,
    CL_METHOD_PREDICTIVE = 1, // Tier 1: PredictiveChargingInhibit=@YES, IsCharging=@YES (native bypass)
    CL_METHOD_ISCHARGING = 2, // Tier 2: IsCharging=@NO, PredictiveChargingInhibit=@NO (PMU stop-charge)
    CL_METHOD_INFLOW     = 3, // Tier 3: IsCharging=@NO + separate ExternalConnected=@NO (hardware inflow cut)
} CLControlMethod;

typedef enum {
    CL_ACTION_NONE = 0,
    CL_ACTION_INHIBIT_CHARGE = 1,
    CL_ACTION_ALLOW_CHARGE = 2,
} CLChargeAction;

typedef enum {
    CL_FLOW_ON_BATTERY = 0,
    CL_FLOW_CHARGING = 1,
    CL_FLOW_BYPASS = 2,
    CL_FLOW_DISCHARGING_ON_AC = 3,
} CLPowerFlowKind;

typedef struct {
    bool enabled;
    int limit_percent;      // Clamped to [50, 95], default 80
    int hysteresis;         // Clamped to [2, 20], default 5
    CLControlMethod method; // AUTO, PREDICTIVE, ISCHARGING, or INFLOW
} CLChargeConfig;

typedef struct {
    bool valid;
    int capacity;               // 0..100
    bool is_charging;
    bool external_connected;
    bool external_charge_capable;
    bool predictive_inhibit;
    bool has_predictive_key;
    int instant_amperage_ma;    // mA (negative = discharging, ~0 = bypass, positive = charging)
    int voltage_mv;
    double temperature_c;
    int cycle_count;
    int adapter_watts;
    char adapter_desc[32];
    bool adapter_details_ac;    // AdapterDetails indicates non-battery AC/USB power source
    bool adapter_present;       // ExternalConnected || ExternalChargeCapable || adapter_details_ac
} CLBatterySnapshot;

typedef struct {
    bool inhibited;             // Daemon currently intends to block charging
    CLControlMethod active_method;
} CLPolicyState;

#define CL_EMERGENCY_MIN_PERCENT 10
#define CL_ACTIVE_CHARGE_AMP_MA  150

static inline CLChargeConfig CLNormalizeConfig(CLChargeConfig cfg) {
    if (cfg.limit_percent < 50) cfg.limit_percent = 50;
    if (cfg.limit_percent > 95) cfg.limit_percent = 95;
    if (cfg.hysteresis < 2) cfg.hysteresis = 2;
    if (cfg.hysteresis > 20) cfg.hysteresis = 20;
    if (cfg.method != CL_METHOD_AUTO &&
        cfg.method != CL_METHOD_PREDICTIVE &&
        cfg.method != CL_METHOD_ISCHARGING &&
        cfg.method != CL_METHOD_INFLOW) {
        cfg.method = CL_METHOD_AUTO;
    }
    return cfg;
}

static inline int CLResumePercent(CLChargeConfig cfg) {
    cfg = CLNormalizeConfig(cfg);
    int resume = cfg.limit_percent - cfg.hysteresis;
    return resume < 20 ? 20 : resume;
}

static inline CLControlMethod CLInitialMethodForConfig(CLChargeConfig cfg,
                                                       CLControlMethod current_active) {
    cfg = CLNormalizeConfig(cfg);
    if (cfg.method == CL_METHOD_PREDICTIVE ||
        cfg.method == CL_METHOD_ISCHARGING ||
        cfg.method == CL_METHOD_INFLOW) {
        return cfg.method;
    }
    if (current_active == CL_METHOD_PREDICTIVE ||
        current_active == CL_METHOD_ISCHARGING ||
        current_active == CL_METHOD_INFLOW) {
        return current_active;
    }
    return CL_METHOD_PREDICTIVE;
}

static inline bool CLSnapshotIsActivelyCharging(const CLBatterySnapshot *snap) {
    if (!snap || !snap->valid) return false;
    return snap->is_charging ||
           (snap->external_connected && snap->instant_amperage_ma > CL_ACTIVE_CHARGE_AMP_MA);
}

// 3-tier automatic escalation in AUTO mode if charging did not stop after verify delay:
//   PREDICTIVE -> ISCHARGING -> INFLOW
// Returns true if active_method escalated and caller should re-apply inhibit.
static inline bool CLHandleVerifyResult(CLChargeConfig cfg,
                                        const CLBatterySnapshot *snap,
                                        CLPolicyState *state) {
    cfg = CLNormalizeConfig(cfg);
    if (!snap || !snap->valid || !state || !state->inhibited) return false;
    if (!snap->adapter_present || !CLSnapshotIsActivelyCharging(snap)) return false;
    if (cfg.method != CL_METHOD_AUTO) return false;

    if (state->active_method == CL_METHOD_PREDICTIVE) {
        state->active_method = CL_METHOD_ISCHARGING;
        return true;
    }
    if (state->active_method == CL_METHOD_ISCHARGING) {
        state->active_method = CL_METHOD_INFLOW;
        return true;
    }
    return false;
}

static inline CLPowerFlowKind CLClassifyPowerFlow(const CLBatterySnapshot *snap) {
    if (!snap || !snap->valid)
        return CL_FLOW_ON_BATTERY;
    if (!snap->external_connected && !snap->adapter_details_ac)
        return CL_FLOW_ON_BATTERY;
    if (CLSnapshotIsActivelyCharging(snap))
        return CL_FLOW_CHARGING;
    if (snap->external_connected && snap->instant_amperage_ma >= -150)
        return CL_FLOW_BYPASS;
    return CL_FLOW_DISCHARGING_ON_AC;
}

static inline CLChargeAction CLEvaluateChargePolicy(CLChargeConfig cfg,
                                                    const CLBatterySnapshot *snap,
                                                    CLPolicyState *state) {
    cfg = CLNormalizeConfig(cfg);
    if (!snap || !snap->valid || !state) return CL_ACTION_NONE;

    state->active_method = CLInitialMethodForConfig(cfg, state->active_method);

    // 1. Hard safety floor: never inhibit charging at or below 10% battery.
    if (snap->capacity <= CL_EMERGENCY_MIN_PERCENT) {
        bool need_reset = state->inhibited || snap->predictive_inhibit ||
                          !snap->external_connected ||
                          (snap->adapter_present && !snap->is_charging);
        state->inhibited = false;
        return need_reset ? CL_ACTION_ALLOW_CHARGE : CL_ACTION_NONE;
    }

    // 2. Disabled switch: always restore normal charging if inhibited or inflow cut.
    if (!cfg.enabled) {
        bool need_reset = state->inhibited || snap->predictive_inhibit ||
                          (snap->adapter_details_ac && !snap->external_connected);
        state->inhibited = false;
        return need_reset ? CL_ACTION_ALLOW_CHARGE : CL_ACTION_NONE;
    }

    int resume = CLResumePercent(cfg);

    // 3. At or below resume threshold: always allow charging again (even if Tier 3 hid
    //    ExternalConnected / AdapterDetails while inhibited!).
    if (snap->capacity <= resume) {
        bool need_allow = state->inhibited || snap->predictive_inhibit ||
                          (snap->adapter_present && (!snap->is_charging || !snap->external_connected));
        state->inhibited = false;
        return need_allow ? CL_ACTION_ALLOW_CHARGE : CL_ACTION_NONE;
    }

    // 4. Cable unplugged:
    //    CRITICAL: In Tier 3 (CL_METHOD_INFLOW), we ourselves set ExternalConnected=NO, which
    //    sets ExternalConnected=0 & ExternalChargeCapable=0 (and may clear AdapterDetails).
    //    Never treat that as an unplug reset while inhibited above resume, or Tier 3 will
    //    immediately undo itself in an infinite loop!
    if (!snap->adapter_present) {
        if (state->inhibited && state->active_method == CL_METHOD_INFLOW) {
            return CL_ACTION_NONE;
        }
        bool need_reset = state->inhibited || snap->predictive_inhibit;
        state->inhibited = false;
        return need_reset ? CL_ACTION_ALLOW_CHARGE : CL_ACTION_NONE;
    }

    // 5. At or above limit: assert inhibit (and re-assert if powerd cleared it).
    if (snap->capacity >= cfg.limit_percent) {
        bool was_inhibited = state->inhibited;
        state->inhibited = true;
        if (!was_inhibited || CLSnapshotIsActivelyCharging(snap) ||
            (state->active_method == CL_METHOD_INFLOW && snap->external_connected)) {
            return CL_ACTION_INHIBIT_CHARGE;
        }
        return CL_ACTION_NONE;
    }

    // 6. Hysteresis deadband (resume < capacity < limit):
    //    Keep inhibited if already inhibited (and re-assert if powerd re-enabled charging).
    if (state->inhibited) {
        if (CLSnapshotIsActivelyCharging(snap) ||
            (state->active_method == CL_METHOD_INFLOW && snap->external_connected)) {
            return CL_ACTION_INHIBIT_CHARGE;
        }
    }
    return CL_ACTION_NONE;
}

#endif
