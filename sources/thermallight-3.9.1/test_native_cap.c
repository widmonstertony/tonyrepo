#include "src/NativeThermalCap.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static unsigned cases, calls;
static void *received_controller;
static float received_cap, received_fade;

static void capture(void *controller, float cap, float fade) {
    calls++;
    received_controller = controller;
    received_cap = cap;
    received_fade = fade;
}

static int same_f(float a, float b) { return memcmp(&a, &b, sizeof(a)) == 0; }
static int near_d(double a, double b) { return fabs(a - b) < 1e-6; }

static void check_native(float cap, float fade, TLNativeCapPolicy policy, float expected) {
    unsigned before = calls;
    TLForwardNativeCap(capture, &cases, cap, fade, policy);
    assert(calls == before + 1 && received_controller == &cases);
    assert(same_f(received_cap, expected) && same_f(received_fade, fade));
    cases++;
}

int main(void) {
    // 0. Hardware / iPadOS 16-17 build matcher
    assert(TLIsSupportedIPadOSBuild("iPad14,6", "20B82"));
    assert(TLIsSupportedIPadOSBuild("iPad14,6", "20B101"));
    assert(TLIsSupportedIPadOSBuild("iPad7,2", "21H461"));
    assert(TLIsSupportedIPadOSBuild("iPad13,8", "21A329"));
    assert(!TLIsSupportedIPadOSBuild("iPad14,6", "22A3354"));
    assert(!TLIsSupportedIPadOSBuild("iPad14,6", "19H12"));
    assert(!TLIsSupportedIPadOSBuild("iPhone14,2", "20B82"));
    assert(!TLIsSupportedIPadOSBuild("iPhone15,2", "21H461"));
    assert(!TLIsSupportedIPadOSBuild("", ""));
    cases += 9;

    // 1. Verified native CLTM cap & fade preservation
    TLNativeCapPolicy p = {true, true, true, 600.0f};
    check_native(153.448f, 4.0f, p, 600.0f);
    check_native(499.8f, 0.0f, p, 600.0f);
    check_native(499.8f, 0.5f, p, 600.0f);
    check_native(600.0f, 16.0f, p, 600.0f);
    check_native(700.0f, 4.0f, p, 700.0f);
    check_native(0.0f, 0.5f, p, 0.0f);
    check_native(-0.0f, 4.0f, p, -0.0f);
    check_native(-1.0f, 4.0f, p, -1.0f);
    check_native(NAN, 4.0f, p, NAN);
    check_native(INFINITY, 4.0f, p, INFINITY);
    check_native(-INFINITY, 4.0f, p, -INFINITY);
    check_native(153.448f, NAN, p, 600.0f);
    p.enabled = false; check_native(153.0f, 4.0f, p, 153.0f); p.enabled = true;
    p.exact_layout_verified = false; check_native(153.0f, 4.0f, p, 153.0f); p.exact_layout_verified = true;
    p.display_on = false; check_native(153.0f, 4.0f, p, 153.0f); p.display_on = true;
    unsigned before = calls;
    TLForwardNativeCap(NULL, &cases, 153.0f, 4.0f, p);
    assert(calls == before);
    cases++;

    // 2. BackLightCC integer percent ceilings (100 / 90 / 76 / 50)
    assert(TLLiftPercentCeilingInt(50, true) == 100);
    assert(TLLiftPercentCeilingInt(76, true) == 100);
    assert(TLLiftPercentCeilingInt(90, true) == 100);
    assert(TLLiftPercentCeilingInt(100, true) == 100);
    assert(TLLiftPercentCeilingInt(0, true) == 100);
    assert(TLLiftPercentCeilingInt(-1, true) == -1);
    assert(TLLiftPercentCeilingInt(50, false) == 50);
    cases += 7;

    // 3. MaxBrightness / BrightnessWeakCap property values
    TLCapContext ctx = {true, true, 600.0f, 1600.0f};
    assert(near_d(TLLiftThermalPropertyNumber(50.0, ctx), 100.0));
    assert(near_d(TLLiftThermalPropertyNumber(76.0, ctx), 100.0));
    assert(near_d(TLLiftThermalPropertyNumber(90.0, ctx), 100.0));
    assert(near_d(TLLiftThermalPropertyNumber(100.0, ctx), 100.0));
    assert(near_d(TLLiftThermalPropertyNumber(350.0, ctx), 600.0));
    assert(near_d(TLLiftThermalPropertyNumber(600.0, ctx), 600.0));
    assert(near_d(TLLiftThermalPropertyNumber(-5.0, ctx), -5.0));
    ctx.enabled = false;
    assert(near_d(TLLiftThermalPropertyNumber(50.0, ctx), 50.0));
    ctx.enabled = true;
    cases += 8;

    // 4. BrightnessRestrictions max_Factor (0.833 -> 1.0)
    assert(near_d(TLLiftRestrictionFactor(0.833, true), 1.0));
    assert(near_d(TLLiftRestrictionFactor(1.0, true), 1.0));
    assert(near_d(TLLiftRestrictionFactor(0.0, true), 0.0));
    assert(near_d(TLLiftRestrictionFactor(0.833, false), 0.833));
    cases += 4;

    // 5. Positive nits caps (CBBrightnessProxyCA setBrightnessLimit, CPMS.CLTM/UPO/HDR.Cap)
    assert(same_f(TLLiftPositiveNitsCap(499.8f, 600.0f, true, true), 600.0f));
    assert(same_f(TLLiftPositiveNitsCap(416.5f, 500.0f, true, true), 500.0f));
    assert(same_f(TLLiftPositiveNitsCap(300.0f, 1600.0f, true, true), 1600.0f));
    assert(same_f(TLLiftPositiveNitsCap(1000.0f, 600.0f, true, true), 1000.0f));
    assert(same_f(TLLiftPositiveNitsCap(0.0f, 600.0f, true, true), 0.0f));
    assert(same_f(TLLiftPositiveNitsCap(499.8f, 600.0f, true, false), 499.8f));
    assert(same_f(TLLiftPositiveNitsCap(499.8f, 600.0f, false, true), 499.8f));
    cases += 7;

    // 6. CPMS power budget uplift (mW)
    assert(near_d(TLLiftCPMSBudget(1800.0, 4500.0, true, true), 4500.0));
    assert(near_d(TLLiftCPMSBudget(4500.0, 4500.0, true, true), 4500.0));
    assert(near_d(TLLiftCPMSBudget(5000.0, 4500.0, true, true), 5000.0));
    assert(near_d(TLLiftCPMSBudget(0.0, 4500.0, true, true), 0.0));
    assert(near_d(TLLiftCPMSBudget(1800.0, 4500.0, true, false), 1800.0));
    assert(near_d(TLLiftCPMSBudget(1800.0, 4500.0, false, true), 1800.0));
    cases += 6;

    // 7. DisplayBrightness sanitization on 600-nit Pro and 500-nit Air panels
    TLDisplayBrightnessSample indoor_max = {
        .has_nits = true, .nits = 600.0,
        .has_dyn_slider_cap = true, .dyn_slider_cap = 499.8,
        .has_nits_cap = true, .nits_cap = 499.8,
        .has_nits_physical = true, .nits_physical = 499.8,
        .has_nits_sdr = true, .nits_sdr = 499.8,
    };
    TLDisplayBrightnessResult r1 = TLSanitizeDisplayBrightnessSample(indoor_max, ctx);
    assert(r1.modified && r1.dyn_slider_lifted);
    assert(near_d(r1.dyn_slider_cap, 600.0) && near_d(r1.nits_cap, 600.0));
    assert(near_d(r1.nits_physical, 600.0) && near_d(r1.nits_sdr, 600.0));
    cases++;

    TLCapContext air_ctx = {true, true, 500.0f, 500.0f};
    TLDisplayBrightnessSample air_max = {
        .has_nits = true, .nits = 500.0,
        .has_dyn_slider_cap = true, .dyn_slider_cap = 416.5,
        .has_nits_cap = true, .nits_cap = 416.5,
        .has_nits_physical = true, .nits_physical = 416.5,
        .has_nits_sdr = true, .nits_sdr = 416.5,
    };
    TLDisplayBrightnessResult ra = TLSanitizeDisplayBrightnessSample(air_max, air_ctx);
    assert(ra.modified && ra.dyn_slider_lifted);
    assert(near_d(ra.dyn_slider_cap, 500.0) && near_d(ra.nits_physical, 500.0));
    cases++;

    // 8. 50% slider (120 nits): lift caps to 600, preserve 120-nit user output
    TLDisplayBrightnessSample indoor_mid = {
        .has_nits = true, .nits = 120.0,
        .has_dyn_slider_cap = true, .dyn_slider_cap = 499.8,
        .has_nits_cap = true, .nits_cap = 499.8,
        .has_nits_physical = true, .nits_physical = 120.0,
        .has_nits_sdr = true, .nits_sdr = 120.0,
    };
    TLDisplayBrightnessResult r2 = TLSanitizeDisplayBrightnessSample(indoor_mid, ctx);
    assert(r2.modified && near_d(r2.nits_cap, 600.0));
    assert(near_d(r2.nits_physical, 120.0) && near_d(r2.nits_sdr, 120.0));
    cases++;

    // 9. Display off or disabled switch -> zero modifications
    ctx.display_on = false;
    assert(!TLSanitizeDisplayBrightnessSample(indoor_max, ctx).modified);
    ctx.display_on = true;
    ctx.enabled = false;
    assert(!TLSanitizeDisplayBrightnessSample(indoor_max, ctx).modified);
    cases += 2;

    printf("PASS %u universal iPadOS 16-17 policy/ABI unit test cases.\n", cases);
    return 0;
}
