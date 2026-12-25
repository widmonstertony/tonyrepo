// Pure C brightness-cap policies shared by runtime hooks (iPadOS 16-17 arm64/arm64e)
// and host unit tests.
#ifndef TL_NATIVE_CAP_H
#define TL_NATIVE_CAP_H

#include <stdbool.h>
#include <math.h>
#include <string.h>
#include <ctype.h>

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

// Match iPad hardware on iPadOS 16 (20*) or iPadOS 17 (21*) builds.
static inline bool TLIsSupportedIPadOSBuild(const char *model, const char *build) {
    if (!model || !build) return false;
    if (strncmp(model, "iPad", 4) != 0 || !isdigit((unsigned char)model[4]))
        return false;
    if (strlen(build) < 4) return false;
    if (!((build[0] == '2' && build[1] == '0') ||
          (build[0] == '2' && build[1] == '1')))
        return false;
    if (!isupper((unsigned char)build[2]) || !isdigit((unsigned char)build[3]))
        return false;
    return true;
}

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

static inline float TLLiftPositiveNitsCap(float value, float ceiling,
                                          bool enabled, bool display_on) {
    if (!enabled || !display_on || !TLValidNitsCeiling(ceiling) ||
        !isfinite(value) || value <= 0.0f || value >= ceiling)
        return value;
    return ceiling;
}

static inline int TLLiftPercentCeilingInt(int value, bool enabled) {
    if (!enabled) return value;
    if (value >= 0 && value < 100) return 100;
    return value;
}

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

static inline double TLLiftRestrictionFactor(double factor, bool enabled) {
    if (!enabled || !isfinite(factor) || factor <= 0.0 || factor >= 1.0)
        return factor;
    return 1.0;
}

static inline double TLLiftCPMSBudget(double granted, double max_budget,
                                      bool enabled, bool display_on) {
    if (!enabled || !display_on || !isfinite(granted) || !isfinite(max_budget) ||
        max_budget <= 0.0 || granted <= 0.0 || granted >= max_budget)
        return granted;
    return max_budget;
}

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
