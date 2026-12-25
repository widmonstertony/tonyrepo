// Pure C11 charge-limiting state machine with hysteresis and hard safety floors.
#ifndef CL_CHARGE_POLICY_H
#define CL_CHARGE_POLICY_H

#include <stdbool.h>
#include <stdint.h>

typedef enum {
    CL_METHOD_AUTO = 0,
    CL_METHOD_PREDICTIVE = 1, // PredictiveChargingInhibit=@YES, IsCharging=@YES (preferred bypass)
    CL_METHOD_ISCHARGING = 2, // IsCharging=@NO, PredictiveChargingInhibit=@NO (legacy PMU fallback)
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
    CLControlMethod method; // AUTO, PREDICTIVE, or ISCHARGING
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
    bool adapter_present;       // ExternalConnected or AdapterDetails present (not "batt")
} CLBatterySnapshot;

typedef struct {
    bool inhibited;             // Daemon currently intends to block charging
    CLControlMethod active_method;
} CLPolicyState;

#define CL_EMERGENCY_MIN_PERCENT 10

static inline CLChargeConfig CLNormalizeConfig(CLChargeConfig cfg) {
    if (cfg.limit_percent < 50) cfg.limit_percent = 50;
    if (cfg.limit_percent > 95) cfg.limit_percent = 95;
    if (cfg.hysteresis < 2) cfg.hysteresis = 2;
    if (cfg.hysteresis > 20) cfg.hysteresis = 20;
    if (cfg.method != CL_METHOD_AUTO &&
        cfg.method != CL_METHOD_PREDICTIVE &&
        cfg.method != CL_METHOD_ISCHARGING) {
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
    if (cfg.method == CL_METHOD_PREDICTIVE) return CL_METHOD_PREDICTIVE;
    if (cfg.method == CL_METHOD_ISCHARGING) return CL_METHOD_ISCHARGING;
    if (current_active == CL_METHOD_PREDICTIVE || current_active == CL_METHOD_ISCHARGING)
        return current_active;
    return CL_METHOD_PREDICTIVE;
}

// If verification after writing PredictiveChargingInhibit still sees IsCharging==true,
// fall back to IsCharging=@NO in AUTO mode. Returns true if method switched.
static inline bool CLHandleVerifyResult(CLChargeConfig cfg,
                                        const CLBatterySnapshot *snap,
                                        CLPolicyState *state) {
    cfg = CLNormalizeConfig(cfg);
    if (!snap || !snap->valid || !state || !state->inhibited) return false;
    if (!snap->adapter_present || !snap->is_charging) return false;
    if (cfg.method == CL_METHOD_AUTO && state->active_method == CL_METHOD_PREDICTIVE) {
        state->active_method = CL_METHOD_ISCHARGING;
        return true;
    }
    return false;
}

static inline CLPowerFlowKind CLClassifyPowerFlow(const CLBatterySnapshot *snap) {
    if (!snap || !snap->valid || !snap->external_connected)
        return CL_FLOW_ON_BATTERY;
    if (snap->is_charging)
        return CL_FLOW_CHARGING;
    // Small negative jitter (e.g. -150..+50 mA) while plugged in is normal bypass regulation.
    if (snap->instant_amperage_ma >= -150)
        return CL_FLOW_BYPASS;
    return CL_FLOW_DISCHARGING_ON_AC;
}

static inline CLChargeAction CLEvaluateChargePolicy(CLChargeConfig cfg,
                                                    const CLBatterySnapshot *snap,
                                                    CLPolicyState *state) {
    cfg = CLNormalizeConfig(cfg);
    if (!snap || !snap->valid || !state) return CL_ACTION_NONE;

    state->active_method = CLInitialMethodForConfig(cfg, state->active_method);

    // Hard safety floor: never inhibit charging at or below 10% battery.
    if (snap->capacity <= CL_EMERGENCY_MIN_PERCENT) {
        bool need_reset = state->inhibited || snap->predictive_inhibit ||
                          (snap->adapter_present && !snap->is_charging);
        state->inhibited = false;
        return need_reset ? CL_ACTION_ALLOW_CHARGE : CL_ACTION_NONE;
    }

    // Disabled switch: restore normal charging if inhibited.
    if (!cfg.enabled) {
        bool need_reset = state->inhibited || snap->predictive_inhibit;
        state->inhibited = false;
        return need_reset ? CL_ACTION_ALLOW_CHARGE : CL_ACTION_NONE;
    }

    // Cable unplugged: clear latch and wait for next plug-in.
    if (!snap->adapter_present) {
        bool need_reset = state->inhibited || snap->predictive_inhibit;
        state->inhibited = false;
        return need_reset ? CL_ACTION_ALLOW_CHARGE : CL_ACTION_NONE;
    }

    int resume = CLResumePercent(cfg);

    // At or above limit: assert inhibit (and re-assert if powerd cleared it).
    if (snap->capacity >= cfg.limit_percent) {
        bool was_inhibited = state->inhibited;
        state->inhibited = true;
        if (!was_inhibited || snap->is_charging ||
            (state->active_method == CL_METHOD_PREDICTIVE && !snap->predictive_inhibit)) {
            return CL_ACTION_INHIBIT_CHARGE;
        }
        return CL_ACTION_NONE;
    }

    // At or below resume threshold: allow charging again.
    if (snap->capacity <= resume) {
        bool need_allow = state->inhibited || snap->predictive_inhibit || !snap->is_charging;
        state->inhibited = false;
        return need_allow ? CL_ACTION_ALLOW_CHARGE : CL_ACTION_NONE;
    }

    // Hysteresis deadband (resume < capacity < limit):
    // Keep inhibited if already inhibited (and re-assert if powerd re-enabled charging).
    if (state->inhibited) {
        if (snap->is_charging ||
            (state->active_method == CL_METHOD_PREDICTIVE && !snap->predictive_inhibit)) {
            return CL_ACTION_INHIBIT_CHARGE;
        }
    }
    return CL_ACTION_NONE;
}

#endif
