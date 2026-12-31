// Pure C11 3-tier charge-limiting state machine with hysteresis, inflow-cut latch safety,
// amperage verification, one-time Charge-to-100% override, battery health telemetry,
// and hard battery safety floors.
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
    CL_FLOW_UNKNOWN = 4,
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
    bool has_amperage;
    int voltage_mv;
    int target_mv;              // ChargerData.ChargingVoltage, read only
    int requested_ma;           // ChargerData.ChargingCurrent, read only
    int taper_resume;           // Per-session guard; zero outside a taper hold
    double temperature_c;
    int cycle_count;
    int design_capacity_mah;    // DesignCapacity (mAh)
    int nominal_capacity_mah;   // NominalChargeCapacity or AppleRawMaxCapacity (mAh)
    int raw_max_capacity_mah;  // AppleRawMaxCapacity; never MaxCapacity (often 100%)
    int raw_current_capacity_mah; // AppleRawCurrentCapacity (mAh)
    double health_percent;      // 100.0 * nominal / design when both > 100 mAh, else 0.0
    int adapter_watts;
    char adapter_desc[32];
    bool adapter_details_ac;    // AdapterDetails indicates non-battery AC/USB power source
    bool adapter_present;       // ExternalConnected || ExternalChargeCapable || adapter_details_ac
} CLBatterySnapshot;

typedef struct {
    bool inhibited;             // Daemon currently intends to block charging
    CLControlMethod active_method;
    bool charge_to_full_once;   // Temporary one-time override to allow charging to 100%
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
    // Do not inherit an input cut from a previous manual selection.
    if (current_active == CL_METHOD_PREDICTIVE ||
        current_active == CL_METHOD_ISCHARGING) {
        return current_active;
    }
    return CL_METHOD_PREDICTIVE;
}

static inline bool CLSnapshotIsActivelyCharging(const CLBatterySnapshot *snap) {
    if (!snap || !snap->valid) return false;
    return snap->is_charging ||
           (snap->external_connected && snap->instant_amperage_ma > CL_ACTIVE_CHARGE_AMP_MA);
}

static inline double CLComputeHealthPercent(int design_mah, int nominal_mah) {
    if (design_mah <= 100 || nominal_mah <= 100) return 0.0;
    double pct = ((double)nominal_mah * 100.0) / (double)design_mah;
    if (pct < 1.0 || pct > 120.0) return 0.0;
    return pct;
}

// Some batteries report a heavily smoothed CurrentCapacity. Use only
// plausible mAh pairs from the SAME sample. Never treat a percent as mAh.
// Raw and nominal full capacities can differ; err toward the earlier stop.
static inline bool CLUsableFullCapacity(const CLBatterySnapshot *s, int full) {
    if (full < 500 || full > 30000 || s->raw_current_capacity_mah <= 100 ||
        (int64_t)s->raw_current_capacity_mah * 10 > (int64_t)full * 11) return false;
    int design = s->design_capacity_mah;
    return design <= 100 || ((int64_t)full * 4 >= design &&
                             (int64_t)full * 5 <= (int64_t)design * 6);
}

// Hundredths of a percent. Round up so 75.01% cannot start a new cycle.
static inline int CLGuardLevel(const CLBatterySnapshot *s) {
    if (!s || !s->valid) return 0;
    int displayed = s->capacity <= 0 ? 0 : s->capacity >= 100 ? 10000 : s->capacity * 100;
    if (displayed <= CL_EMERGENCY_MIN_PERCENT * 100) return displayed;
    int full = s->raw_max_capacity_mah;
    if (!CLUsableFullCapacity(s, full)) full = 0;
    if (CLUsableFullCapacity(s, s->nominal_capacity_mah) &&
        (!full || s->nominal_capacity_mah < full)) full = s->nominal_capacity_mah;
    if (!full) return displayed;
    int raw = (int)(((int64_t)s->raw_current_capacity_mah * 10000 + full - 1) / full);
    return raw >= 10000 ? 10000 : raw > displayed ? raw : displayed;
}

static inline bool CLCanResume(CLChargeConfig cfg, const CLBatterySnapshot *s) {
    return s && s->valid && (s->capacity <= CL_EMERGENCY_MIN_PERCENT ||
        (!s->taper_resume && CLGuardLevel(s) <= CLResumePercent(cfg) * 100));
}

// Leave one percentage point for delayed adapter/PMU updates.
// Only preempt an actual charging session. A stopped battery already
// below the configured ceiling does not need a new hardware command.
static inline bool CLAtStopThreshold(CLChargeConfig cfg, const CLBatterySnapshot *s) {
    cfg = CLNormalizeConfig(cfg);
    if (!s || !s->valid || !s->adapter_present) return false;
    if (s->taper_resume && s->capacity > CL_EMERGENCY_MIN_PERCENT) return true;
    int threshold = cfg.limit_percent;
    if (s->is_charging || s->instant_amperage_ma > 0) --threshold;
    return CLGuardLevel(s) >= threshold * 100;
}

// The iPhone10,6 trace shows a discontinuous jump to full during taper.
// Measure elapsed monotonic time, not callback count. Only request an
// earlier inhibit; never program voltage, current or a reported percentage.
typedef struct {
    uint64_t since_ms, last_ms;
    int resume;
} CLTaperState;

static inline void CLObserveTaper(CLTaperState *t, CLBatterySnapshot *s, CLChargeConfig cfg,
                                  const CLPolicyState *st, bool supported, uint64_t now_ms) {
    cfg = CLNormalizeConfig(cfg);
    s->taper_resume = 0;
    if (!supported || !cfg.enabled || cfg.method != CL_METHOD_AUTO || st->charge_to_full_once ||
        !s->valid || !s->adapter_present || s->capacity <= CL_EMERGENCY_MIN_PERCENT) {
        *t = (CLTaperState){0};
        return;
    }
    if (t->resume) {
        // Current and voltage will fall immediately after inhibit. Never
        // use that fall alone as evidence that the battery has discharged.
        if (CLGuardLevel(s) <= t->resume * 100 && CLCanResume(cfg, s)) {
            *t = (CLTaperState){0};
        } else {
            s->taper_resume = t->resume;
        }
        return;
    }
    const bool nearFull = !st->inhibited && s->external_connected && s->is_charging &&
        s->design_capacity_mah == 2701 && s->capacity >= 55 &&
        s->capacity < cfg.limit_percent && !CLAtStopThreshold(cfg, s) &&
        s->target_mv >= 4300 && s->target_mv <= 4450 &&
        s->voltage_mv >= s->target_mv - 15 && s->voltage_mv <= s->target_mv + 15 &&
        s->requested_ma > 0 && s->requested_ma <= 180 && s->has_amperage &&
        s->instant_amperage_ma > 0 && s->instant_amperage_ma <= 90;
    if (!nearFull) {
        *t = (CLTaperState){0};
        return;
    }
    if (!t->last_ms || now_ms < t->last_ms || now_ms - t->last_ms > 30000)
        t->since_ms = now_ms;
    t->last_ms = now_ms;
    if (now_ms - t->since_ms >= 180000) {
        t->resume = s->capacity - cfg.hysteresis;
        s->taper_resume = t->resume;
    }
}

static inline bool CLChargeStillFlowing(const CLBatterySnapshot *s) {
    return s && s->valid && (s->is_charging || s->instant_amperage_ma > 0);
}

static inline bool CLShouldPollSoon(CLChargeConfig cfg, const CLBatterySnapshot *s,
                                    const CLPolicyState *state) {
    return cfg.enabled && state && !state->charge_to_full_once && s && s->valid &&
        (s->adapter_present || (state->inhibited && state->active_method == CL_METHOD_INFLOW)) &&
        (state->inhibited ? CLChargeStillFlowing(s) :
         CLGuardLevel(s) >= (CLNormalizeConfig(cfg).limit_percent-2) * 100);
}

static inline bool CLStopConfirmed(const CLBatterySnapshot *s, const CLPolicyState *state) {
    return state && state->inhibited && !state->charge_to_full_once && s && s->valid &&
        s->has_amperage && !CLChargeStillFlowing(s) && (s->adapter_present || state->active_method==CL_METHOD_INFLOW);
}

// Automatic fallback keeps the accessory attached. Only a manual selection
// can ever request an input cut, including on failed writes and retries.
// Returns true if active_method escalated and caller should re-apply inhibit.
static inline bool CLHandleVerifyResult(CLChargeConfig cfg,
                                        const CLBatterySnapshot *snap,
                                        CLPolicyState *state) {
    cfg = CLNormalizeConfig(cfg);
    if (!snap || !snap->valid || !state || !state->inhibited || state->charge_to_full_once)
        return false;
    if (!cfg.enabled || CLCanResume(cfg, snap) ||
        !snap->adapter_present || !CLChargeStillFlowing(snap)) return false;
    if (cfg.method != CL_METHOD_AUTO) return false;

    if (state->active_method == CL_METHOD_PREDICTIVE) {
        state->active_method = CL_METHOD_ISCHARGING;
        return true;
    }
    return false;
}

static inline CLPowerFlowKind CLClassifyPowerFlow(const CLBatterySnapshot *snap) {
    if (!snap || !snap->valid) return CL_FLOW_UNKNOWN;
    if (CLChargeStillFlowing(snap)) return CL_FLOW_CHARGING;
    if (!snap->has_amperage) return CL_FLOW_UNKNOWN;
    if (!snap->external_connected && !snap->adapter_details_ac)
        return CL_FLOW_ON_BATTERY;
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

    // 2. Disabled switch: always restore normal charging and clear temporary override.
    if (!cfg.enabled) {
        bool need_reset = state->inhibited || snap->predictive_inhibit ||
                          (snap->adapter_details_ac && !snap->external_connected);
        state->inhibited = false;
        state->charge_to_full_once = false;
        return need_reset ? CL_ACTION_ALLOW_CHARGE : CL_ACTION_NONE;
    }

    // 3. One-time "Charge to 100% Once" override (mirrors iPadOS 18+ "Allow Charging to 100% Today").
    if (state->charge_to_full_once) {
        if (!snap->adapter_present) {
            // Unplugged: end one-time override cleanly.
            state->charge_to_full_once = false;
            bool need_reset = state->inhibited || snap->predictive_inhibit;
            state->inhibited = false;
            return need_reset ? CL_ACTION_ALLOW_CHARGE : CL_ACTION_NONE;
        }
        if (snap->capacity >= 100 && !CLSnapshotIsActivelyCharging(snap)) {
            // Reached true 100% and charging current tapered off: end one-time override
            // and fall through to normal policy so bypass engages instead of trickle-cooking.
            state->charge_to_full_once = false;
        } else {
            bool need_allow = state->inhibited || snap->predictive_inhibit ||
                              !snap->external_connected ||
                              (snap->capacity < 100 && !snap->is_charging);
            state->inhibited = false;
            return need_allow ? CL_ACTION_ALLOW_CHARGE : CL_ACTION_NONE;
        }
    }

    // 4. At or below resume threshold: always allow charging again (even if Tier 3 hid
    //    ExternalConnected / AdapterDetails while inhibited!).
    if (CLCanResume(cfg, snap)) {
        // Start the next automatic cycle with native bypass.
        if (state->inhibited && cfg.method==CL_METHOD_AUTO)
            state->active_method=CL_METHOD_PREDICTIVE;
        // Zero current by itself can be a system pause, not our latch.
        // Do not repeatedly request a restart while iOS has paused charging.
        bool need_allow = state->inhibited || snap->predictive_inhibit ||
                          (snap->adapter_present && !snap->external_connected);
        state->inhibited = false;
        return need_allow ? CL_ACTION_ALLOW_CHARGE : CL_ACTION_NONE;
    }

    // 5. Cable unplugged (with Tier 3 inflow-cut self-reset guard).
    if (!snap->adapter_present) {
        if (state->inhibited && state->active_method == CL_METHOD_INFLOW) {
            return CLChargeStillFlowing(snap) ? CL_ACTION_INHIBIT_CHARGE : CL_ACTION_NONE;
        }
        bool need_reset = state->inhibited || snap->predictive_inhibit;
        state->inhibited = false;
        return need_reset ? CL_ACTION_ALLOW_CHARGE : CL_ACTION_NONE;
    }

    // 6. Leave external power connected even if the gauge drifts above the cap.
    if (CLAtStopThreshold(cfg, snap)) {
        bool was_inhibited = state->inhibited;
        state->inhibited = true;
        if (!was_inhibited || CLChargeStillFlowing(snap) ||
            (state->active_method == CL_METHOD_INFLOW && snap->external_connected)) {
            return CL_ACTION_INHIBIT_CHARGE;
        }
        return CL_ACTION_NONE;
    }

    // 7. Hysteresis deadband (resume < capacity < limit):
    if (state->inhibited) {
        if (CLChargeStillFlowing(snap) ||
            (state->active_method == CL_METHOD_INFLOW && snap->external_connected)) {
            return CL_ACTION_INHIBIT_CHARGE;
        }
    }
    return CL_ACTION_NONE;
}

#endif
