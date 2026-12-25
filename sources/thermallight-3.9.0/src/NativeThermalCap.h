// Pure C brightness-cap policies shared by runtime hooks and host unit tests.
// Covers:
//  1. Verified 20B82 native CLTM cap (X0 controller, S0 cap_nits, S1 fade_seconds).
//  2. DynSliderCap / BrightnessRestrictions & DisplayBrightness unclamping without
//     fighting user slider adjustments or screen-off transitions.
//  3. MaxBrightness / BrightnessWeakCap / BackLight_maxLI percent & nit caps.
//  4. CPMS.CLTM.Cap / CPMS.UPO.Cap / CPMS.HDR.Cap and CPMS power budget uplift.
#ifndef TL_NATIVE_CAP_H
#define TL_NATIVE_CAP_H

#include <stdbool.h>
#include <math.h>
#include <string.h>

typedef void (*TLNativeThermalCapIMP)(void *, float, float);

typedef struct {
    bool enabled;
    bool exact_layout_verified;
    bool display_on;
    float verified_panel_max_nits;
} TLNativeCapPolicy;

typedef struct {
    bool enabled;
    bool display_on;
    float sdr_max_nits;
    float hdr_max_nits;
} TLCapContext;

typedef struct {
    bool has_nits;
    double nits;
    bool has_dyn_slider_cap;
    double dyn_slider_cap;
    bool has_nits_cap;
    double nits_cap;
    bool has_nits_physical;
    double nits_physical;
    bool has_nits_sdr;
    double nits_sdr;
} TLDisplayBrightnessSample;

typedef struct {
    bool modified;
    bool dyn_slider_lifted;
    double dyn_slider_cap;
    double nits_cap;
    double nits_physical;
    double nits_sdr;
    double desired_nits;
} TLDisplayBrightnessResult;

static inline bool TLValidNitsCeiling(float nits) {
    return isfinite(nits) && nits >= 100.0f && nits <= 2500.0f;
}

static inline float TLNativeCapNits(float cap, TLNativeCapPolicy p) {
    float panel = p.verified_panel_max_nits;
    if (!p.enabled || !p.exact_layout_verified || !p.display_on ||
        !isfinite(panel) || panel < 100.0f || panel > 1600.0f ||
        !isfinite(cap) || cap <= 0.0f || cap >= panel)
        return cap;
    return panel;
}

static inline void TLForwardNativeCap(TLNativeThermalCapIMP original,
                                      void *controller, float cap, float fade,
                                      TLNativeCapPolicy p) {
    if (original) original(controller, TLNativeCapNits(cap, p), fade);
}

// Lift a nits-denominated ceiling (e.g. BLNitsCap, CPMS.CLTM.Cap, CPMS.UPO.Cap,
// CPMS.HDR.Cap, CBBrightnessProxyCA setBrightnessLimit:) when display is on.
// Zero, negative, non-finite, and values >= ceiling pass through unchanged.
static inline float TLLiftPositiveNitsCap(float value, float ceiling,
                                          bool enabled, bool display_on) {
    if (!enabled || !display_on || !TLValidNitsCeiling(ceiling) ||
        !isfinite(value) || value <= 0.0f || value >= ceiling)
        return value;
    return ceiling;
}

// Lift a BackLightCC integer ceiling (0..100 scale, e.g. 100 / 90 / 76 / 50).
static inline int TLLiftPercentCeilingInt(int value, bool enabled) {
    if (!enabled) return value;
    if (value >= 0 && value < 100) return 100;
    return value;
}

// Lift MaxBrightness / BrightnessWeakCap / BackLight_maxLI numeric property values.
// Thermalmonitord sends 0..100 percentages; if a path ever supplies a nit ceiling
// strictly above 100 and below sdr_max_nits, lift it to sdr_max_nits as well.
static inline double TLLiftThermalPropertyNumber(double value, TLCapContext ctx) {
    if (!ctx.enabled || !isfinite(value) || value < 0.0)
        return value;
    if (value < 100.0)
        return 100.0;
    if (value > 100.0 && TLValidNitsCeiling(ctx.sdr_max_nits) &&
        value < (double)ctx.sdr_max_nits)
        return (double)ctx.sdr_max_nits;
    return value;
}

// Lift BrightnessRestrictions max_Factor (e.g. 0.833 -> 1.0).
static inline double TLLiftRestrictionFactor(double factor, bool enabled) {
    if (!enabled || !isfinite(factor) || factor <= 0.0 || factor >= 1.0)
        return factor;
    return 1.0;
}

// Lift a CPMS power budget entry (mW) up to the client's declared maximum power
// level for that timescale so thermal/UPO power budget cuts do not dim the display.
static inline double TLLiftCPMSBudget(double granted, double max_budget,
                                      bool enabled, bool display_on) {
    if (!enabled || !display_on || !isfinite(granted) || !isfinite(max_budget) ||
        max_budget <= 0.0 || granted <= 0.0 || granted >= max_budget)
        return granted;
    return max_budget;
}

// Sanitize a DisplayBrightness dictionary snapshot without fighting the user's
// brightness slider or breaking screen-off (0 nits) transitions:
//  - Lift positive DynSliderCap and NitsCap below sdr_max_nits to sdr_max_nits.
//  - Lift NitsPhysical and NitsSDR ONLY up to min(Nits, sdr_max_nits), so lower
//    slider positions remain untouched while 100% slider indoors reaches 600 nit.
static inline TLDisplayBrightnessResult
TLSanitizeDisplayBrightnessSample(TLDisplayBrightnessSample s, TLCapContext ctx) {
    TLDisplayBrightnessResult out;
    memset(&out, 0, sizeof(out));
    out.dyn_slider_cap = s.dyn_slider_cap;
    out.nits_cap = s.nits_cap;
    out.nits_physical = s.nits_physical;
    out.nits_sdr = s.nits_sdr;
    out.desired_nits = NAN;

    if (!ctx.enabled || !ctx.display_on || !TLValidNitsCeiling(ctx.sdr_max_nits))
        return out;

    double sdr_max = (double)ctx.sdr_max_nits;

    if (s.has_dyn_slider_cap && isfinite(s.dyn_slider_cap) &&
        s.dyn_slider_cap > 0.0 && s.dyn_slider_cap < sdr_max - 0.05) {
        out.dyn_slider_cap = sdr_max;
        out.dyn_slider_lifted = true;
        out.modified = true;
    }

    if (s.has_nits_cap && isfinite(s.nits_cap) &&
        s.nits_cap > 0.0 && s.nits_cap < sdr_max - 0.05) {
        out.nits_cap = sdr_max;
        out.modified = true;
    }

    if (s.has_nits && isfinite(s.nits) && s.nits > 0.0) {
        double desired = s.nits < sdr_max ? s.nits : sdr_max;
        out.desired_nits = desired;
        if (s.has_nits_physical && isfinite(s.nits_physical) &&
            s.nits_physical > 0.0 && s.nits_physical < desired - 0.25) {
            out.nits_physical = desired;
            out.modified = true;
        }
        if (s.has_nits_sdr && isfinite(s.nits_sdr) &&
            s.nits_sdr > 0.0 && s.nits_sdr < desired - 0.25) {
            out.nits_sdr = desired;
            out.modified = true;
        }
    }

    return out;
}

#endif
