#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <dispatch/dispatch.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <notify.h>
#import <spawn.h>
#import <stdatomic.h>
#import <sys/sysctl.h>
#import <sys/wait.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>
#import "NativeThermalCap.h"
#import "Release.h"
#import "VerifiedEntry.h"

@interface NSObject (TLCoreBrightnessRuntime)
- (id)copyPropertyForKey:(id)key;
- (BOOL)setProperty:(id)property forKey:(id)key;
- (void)resetMitigationState;
@end

@interface NSObject (TLCPMSRuntime)
+ (id)sharedCPMSAgent;
- (id)clientSet;
- (long long)clientId;
- (id)powerLevels;
- (void (^)(NSDictionary *))notificationCallback;
- (void)setNotificationCallback:(void (^)(NSDictionary *))callback;
@end

typedef void (*TLHookFunction)(void *, void *, void **);
typedef void (*TLHookMessageEx)(Class, SEL, IMP, IMP *);

// Original function pointers (PAC-authenticated on arm64e, regular on arm64)
static _Atomic(TLNativeThermalCapIMP) TLOriginalNativeCap;

typedef BOOL (*TLSetPropClientIMP)(id, SEL, id, id, id);
typedef void (*TLSetOwnedPropClientIMP)(id, SEL, id, id, id);
typedef id (*TLAggregatedPropIMP)(id, SEL, id) __attribute__((ns_returns_retained));
typedef BOOL (*TLBLSetPropIMP)(id, SEL, id, id, id);
typedef void (*TLBLHandleNotifIMP)(id, SEL, id, id);
typedef BOOL (*TLModuleSetPropIMP)(id, SEL, id, id);
typedef void (*TLContainerNotifIMP)(id, SEL, id, id, id);
typedef void (*TLModuleNotifIMP)(id, SEL, id, id);
typedef void (*TLObjectArgIMP)(id, SEL, id);
typedef float (*TLFloatNoArgIMP)(id, SEL);
typedef void (*TLUpdateEDRIMP)(id, SEL, unsigned long long, float);
typedef void (*TLFloatArgIMP)(id, SEL, float);
typedef void (*TLVoidNoArgIMP)(id, SEL);
typedef BOOL (*TLCPMSRegisterIMP)(id, SEL, id, void *);
typedef id (*TLCPMSCopyBudgetIMP)(id, SEL, id, long long, void *) __attribute__((ns_returns_retained));
typedef id (*TLCPMSCopyBudgetProfileIMP)(id, SEL, id, long long, id, void *) __attribute__((ns_returns_retained));
typedef id (*TLCPMSRequestBudgetIMP)(id, SEL, id, long long, void *);
typedef void (*TLIntArgIMP)(id, SEL, int);
typedef BOOL (*TLClientSetPropDispIMP)(id, SEL, id, id, unsigned long long);

static IMP TLOrigBSISetProperty = NULL;
static IMP TLOrigBSISetOwnedProperty = NULL;
static IMP TLOrigBSISetCombinableProperty = NULL;
static IMP TLOrigBSIAggregatedProperty = NULL;
static IMP TLOrigBLSetPropertyInternal = NULL;
static IMP TLOrigBLHandleNotification = NULL;
static IMP TLOrigContainerSetProperty = NULL;
static IMP TLOrigContainerHandleNotification = NULL;
static IMP TLOrigDisplayModSetProperty = NULL;
static IMP TLOrigDisplayModHandleNotification = NULL;
static IMP TLOrigDisplayModBrightnessUpdate = NULL;
static IMP TLOrigDisplayModUpdateSDRLimits = NULL;
static IMP TLOrigDisplayModComputeComp = NULL;
static IMP TLOrigDisplayModHandleEDRReq = NULL;
static IMP TLOrigDisplayModUpdateEDRState = NULL;
static IMP TLOrigCASetBrightnessLimit = NULL;
static IMP TLOrigCASetSDRBrightness = NULL;
static IMP TLOrigCAManagerBrightnessHandler = NULL;
static IMP TLOrigEDRModBrightnessUpdate = NULL;
static IMP TLOrigEDRModHandleNotification = NULL;
static IMP TLOrigSBIMMitigationTimer = NULL;
static IMP TLOrigCPMSRegisterClient = NULL;
static IMP TLOrigCPMSCopyBudget = NULL;
static IMP TLOrigCPMSCopyBudgetProfile = NULL;
static IMP TLOrigCPMSRequestBudget = NULL;

// thermalmonitord originals
static IMP TLOrigBackLightSetMaxLI = NULL;
static IMP TLOrigBackLightSetMaxLISoft = NULL;
static IMP TLOrigBackLightSetBrightnessKeyVoid = NULL;
static IMP TLOrigBackLightSetBrightnessKeyBool = NULL;
static IMP TLOrigClientSetProperty = NULL;
static IMP TLOrigClientSetPropertyForDisplay = NULL;

// Shared state and telemetry counters
static _Atomic(bool) TLEnabled = true;
static _Atomic(bool) TLChanged = false;
static _Atomic(bool) TLResetOK = false;
static _Atomic(uint64_t) TLHooksMask = 0;
static _Atomic(uint64_t) TLCLTMCalls = 0;
static _Atomic(uint64_t) TLPropCalls = 0;
static _Atomic(uint64_t) TLDynSliderCalls = 0;
static _Atomic(uint64_t) TLCPMSCalls = 0;
static _Atomic(uint64_t) TLCACalls = 0;
static _Atomic(uint64_t) TLLastSample = 0;

// Dynamic panel ceilings (auto-calibrated from live CBDisplayModuleiOS _maxNits / _maxNitsPanel)
static _Atomic(uint32_t) TLSdrMaxBits = 0x44160000U; // 600.0f default until module ivar is read
static _Atomic(uint32_t) TLHdrMaxBits = 0x44160000U; // updated from _maxNitsPanel when available

// Thread-local desired SDR nits set during handleDisplayBrightnessUpdate:
static _Thread_local float TLThreadDesiredNits = NAN;

static int TLDisplayToken = -1;
static int TLPingToken = -1;
static int TLResetToken = -1;
static int TLStateToken = -1;
static int TLHooksToken = -1;
static int TLSampleToken = -1;
static int TLMaxNitsToken = -1;
static int TLCountCLTMToken = -1;
static int TLCountPropToken = -1;
static int TLCountDynSliderToken = -1;
static int TLCountCPMSToken = -1;
static int TLCountCAToken = -1;
static int TLPreferenceToken = -1;
static NSProcessInfo *TLProcess = nil;
static TLHookMessageEx TLMSHookMessageEx = NULL;
static const void *TLCPMSWrappedAssocKey = &TLCPMSWrappedAssocKey;

static uint32_t TLFloatBits(float value) {
    uint32_t bits;
    memcpy(&bits, &value, sizeof(bits));
    return bits;
}

static float TLBitsToFloat(uint32_t bits) {
    float value;
    memcpy(&value, &bits, sizeof(value));
    return value;
}

static float TLCurrentSdrMax(void) {
    float v = TLBitsToFloat(atomic_load(&TLSdrMaxBits));
    return TLValidNitsCeiling(v) ? v : 600.0f;
}

static float TLCurrentHdrMax(void) {
    float sdr = TLCurrentSdrMax();
    float hdr = TLBitsToFloat(atomic_load(&TLHdrMaxBits));
    if (TLValidNitsCeiling(hdr) && hdr > sdr) return hdr;
    return sdr;
}

static void TLUpdatePanelCeilings(float sdr, float hdr) {
    if (isfinite(sdr) && sdr >= 100.0f && sdr <= 1600.0f) {
        atomic_store(&TLSdrMaxBits, TLFloatBits(sdr));
    }
    if (isfinite(hdr) && hdr >= 100.0f && hdr <= 2500.0f) {
        atomic_store(&TLHdrMaxBits, TLFloatBits(hdr));
    }
}

static bool TLDisplayOn(void) {
    uint64_t state = 0;
    return TLDisplayToken >= 0 &&
        notify_get_state(TLDisplayToken, &state) == NOTIFY_STATUS_OK && state == 1;
}

static TLCapContext TLCurrentContext(void) {
    TLCapContext ctx = {
        .enabled = atomic_load(&TLEnabled),
        .display_on = TLDisplayOn(),
        .sdr_max_nits = TLCurrentSdrMax(),
        .hdr_max_nits = TLCurrentHdrMax(),
    };
    return ctx;
}

static void TLReadPreference(void) {
    CFPreferencesAppSynchronize(TL_DOMAIN);
    CFPropertyListRef value = CFPreferencesCopyAppValue(CFSTR("Enabled"), TL_DOMAIN);
    if (!value) value = CFPreferencesCopyAppValue(CFSTR("Enabled"),CFSTR("com.codex.thermallight"));
    bool enabled = true;
    if (value) {
        if (CFGetTypeID(value) == CFBooleanGetTypeID())
            enabled = CFBooleanGetValue((CFBooleanRef)value);
        else if (CFGetTypeID(value) == CFNumberGetTypeID()) {
            int number = 1;
            CFNumberGetValue((CFNumberRef)value, kCFNumberIntType, &number);
            enabled = number != 0;
        }
        CFRelease(value);
    }
    atomic_store(&TLEnabled, enabled);
}

static bool TLCriticalOrUnknown(void) {
    @try {
        if (!TLProcess) return true;
        NSInteger state = TLProcess.thermalState;
        return state < NSProcessInfoThermalStateNominal ||
               state >= NSProcessInfoThermalStateCritical;
    } @catch (NSException *exception) {
        (void)exception;
        return true;
    }
}

static bool TLReadHardwareAndBuild(char *model, size_t mlen, char *build, size_t blen) {
    if (!model || !build || mlen == 0 || blen == 0) return false;
    model[0] = '\0';
    build[0] = '\0';
    return sysctlbyname("hw.machine", model, &mlen, NULL, 0) == 0 &&
           sysctlbyname("kern.osversion", build, &blen, NULL, 0) == 0;
}

static bool TLMatchesSupportedIPadOS(void) {
    char model[64] = {0}, build[32] = {0};
    if (!TLReadHardwareAndBuild(model, sizeof(model), build, sizeof(build)))
        return false;
    return TLIsSupportedIPadOSBuild(model, build);
}

static bool TLMatchesNative20B82Entry(void) {
    char model[64] = {0}, build[32] = {0};
    if (!TLReadHardwareAndBuild(model, sizeof(model), build, sizeof(build)))
        return false;
    return strcmp(model, "iPad14,6") == 0 && strcmp(build, "20B82") == 0;
}

// --- Safe runtime signature checks and ivar access ---

static bool TLCheckMethod(Method m, unsigned expectedArgs, const char *retChars,
                          const char *argTypes) {
    if (!m) return false;
    if (method_getNumberOfArguments(m) != expectedArgs) return false;
    char buf[16] = {0};
    method_getReturnType(m, buf, sizeof(buf));
    if (!buf[0] || !strchr(retChars, buf[0])) return false;
    for (unsigned i = 2; i < expectedArgs; i++) {
        memset(buf, 0, sizeof(buf));
        method_getArgumentType(m, i, buf, sizeof(buf));
        char expect = argTypes[i - 2];
        if (!buf[0]) return false;
        if (expect == '^') {
            if (buf[0] != '^') return false;
        } else if (expect == 'q') {
            if (buf[0] != 'q' && buf[0] != 'Q' && buf[0] != 'l' && buf[0] != 'L')
                return false;
        } else if (expect == 'Q') {
            if (buf[0] != 'Q' && buf[0] != 'q' && buf[0] != 'L' && buf[0] != 'I')
                return false;
        } else if (buf[0] != expect) {
            return false;
        }
    }
    return true;
}

static bool TLHookObjCMethod(Class cls, SEL sel, unsigned args,
                             const char *retChars, const char *argTypes,
                             IMP replacement, IMP *origSlot) {
    if (!cls || !sel || !replacement || !origSlot) return false;
    if (*origSlot != NULL) return true;
    Method m = class_getInstanceMethod(cls, sel);
    if (!TLCheckMethod(m, args, retChars, argTypes)) return false;
    if (TLMSHookMessageEx) {
        TLMSHookMessageEx(cls, sel, replacement, origSlot);
        if (*origSlot && *origSlot != replacement) return true;
    }
    IMP prev = method_setImplementation(m, replacement);
    if (!prev || prev == replacement) return false;
    *origSlot = prev;
    return true;
}

static float TLReadFloatIvar(id obj, const char *name) {
    if (!obj || !name) return NAN;
    Ivar iv = class_getInstanceVariable(object_getClass(obj), name);
    if (!iv) return NAN;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || enc[0] != 'f' || enc[1] != '\0') return NAN;
    float value = NAN;
    memcpy(&value, (const uint8_t *)(__bridge const void *)obj + ivar_getOffset(iv), sizeof(value));
    return value;
}

static void TLWriteFloatIvar(id obj, const char *name, float value) {
    if (!obj || !name || !isfinite(value)) return;
    Ivar iv = class_getInstanceVariable(object_getClass(obj), name);
    if (!iv) return;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || enc[0] != 'f' || enc[1] != '\0') return;
    memcpy((uint8_t *)(__bridge void *)obj + ivar_getOffset(iv), &value, sizeof(value));
}

static void TLWriteBoolIvar(id obj, const char *name, bool value) {
    if (!obj || !name) return;
    Ivar iv = class_getInstanceVariable(object_getClass(obj), name);
    if (!iv) return;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || (enc[0] != 'B' && enc[0] != 'c') || enc[1] != '\0') return;
    uint8_t byte = value ? 1 : 0;
    memcpy((uint8_t *)(__bridge void *)obj + ivar_getOffset(iv), &byte, sizeof(byte));
}

static void TLRefreshPanelCeilingsFromModule(id module) {
    if (!module) return;
    float sdrMax = TLReadFloatIvar(module, "_maxNits");
    float panelMax = TLReadFloatIvar(module, "_maxNitsPanel");
    if (isfinite(sdrMax) && sdrMax >= 100.0f && sdrMax <= 1600.0f) {
        TLUpdatePanelCeilings(sdrMax, isfinite(panelMax) ? panelMax : TLCurrentHdrMax());
    } else if (isfinite(panelMax) && panelMax >= 100.0f && panelMax <= 2500.0f) {
        TLUpdatePanelCeilings(TLCurrentSdrMax(), panelMax);
    }
}

// --- Property & notification classification and sanitization ---

static bool TLIsPercentThermalCapKey(NSString *key) {
    if (![key isKindOfClass:[NSString class]]) return false;
    return [key isEqualToString:@"MaxBrightness"] ||
           [key isEqualToString:@"BrightnessWeakCap"] ||
           [key isEqualToString:@"BackLight_maxLI"];
}

static bool TLIsCPMSNitsCapKey(NSString *key, bool *isHDR) {
    if (isHDR) *isHDR = false;
    if (![key isKindOfClass:[NSString class]]) return false;
    if ([key isEqualToString:@"CPMS.HDR.Cap"]) {
        if (isHDR) *isHDR = true;
        return true;
    }
    return [key isEqualToString:@"CPMS.CLTM.Cap"] ||
           [key isEqualToString:@"CPMS.UPO.Cap"] ||
           [key isEqualToString:@"CPMSNitsCap"] ||
           [key isEqualToString:@"CPMSNitCap"] ||
           [key isEqualToString:@"CPMSSetNitsCapWithDuration"] ||
           [key isEqualToString:@"CLTMCap"] ||
           [key isEqualToString:@"UPOCap"];
}

static bool TLIsBrightnessRestrictionsKey(NSString *key) {
    if (![key isKindOfClass:[NSString class]]) return false;
    return [key isEqualToString:@"BrightnessRestrictions"] ||
           [key isEqualToString:@"BrightnessRestrictionsFromPreferences"];
}

static id TLUncapPercentPayload(id value, TLCapContext ctx, bool *changed) {
    if (changed) *changed = false;
    if (!value || !ctx.enabled) return value;
    if ([value isKindOfClass:[NSNumber class]]) {
        double orig = [value doubleValue];
        double lifted = TLLiftThermalPropertyNumber(orig, ctx);
        if (isfinite(lifted) && lifted != orig) {
            if (changed) *changed = true;
            return @(lifted);
        }
        return value;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)value;
        NSMutableDictionary *copy = nil;
        for (NSString *k in @[@"MaxBrightness", @"BrightnessWeakCap", @"BackLight_maxLI", @"Value", @"value", @"Cap", @"Nits", @"NitsCap"]) {
            id entry = dict[k];
            if ([entry isKindOfClass:[NSNumber class]]) {
                double orig = [entry doubleValue];
                double lifted = TLLiftThermalPropertyNumber(orig, ctx);
                if (isfinite(lifted) && lifted != orig) {
                    if (!copy) copy = [dict mutableCopy];
                    copy[k] = @(lifted);
                }
            }
        }
        if (copy) {
            if (changed) *changed = true;
            return copy;
        }
    }
    return value;
}

static id TLUncapCPMSNitsPayload(id value, float ceiling, TLCapContext ctx, bool *changed) {
    if (changed) *changed = false;
    if (!value || !ctx.enabled || !ctx.display_on) return value;
    if ([value isKindOfClass:[NSNumber class]]) {
        float orig = [value floatValue];
        float lifted = TLLiftPositiveNitsCap(orig, ceiling, ctx.enabled, ctx.display_on);
        if (TLFloatBits(lifted) != TLFloatBits(orig)) {
            if (changed) *changed = true;
            return @(lifted);
        }
        return value;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)value;
        NSMutableDictionary *copy = nil;
        for (NSString *k in @[@"targetNits", @"Nits", @"NitsCap", @"Cap", @"cap", @"Value", @"value"]) {
            id entry = dict[k];
            if ([entry isKindOfClass:[NSNumber class]]) {
                float orig = [entry floatValue];
                float lifted = TLLiftPositiveNitsCap(orig, ceiling, ctx.enabled, ctx.display_on);
                if (TLFloatBits(lifted) != TLFloatBits(orig)) {
                    if (!copy) copy = [dict mutableCopy];
                    copy[k] = @(lifted);
                }
            }
        }
        if (copy) {
            if (changed) *changed = true;
            return copy;
        }
    }
    return value;
}

static id TLSanitizeBrightnessRestrictions(id value, bool enabled, bool *changed) {
    if (changed) *changed = false;
    if (!enabled || ![value isKindOfClass:[NSDictionary class]]) return value;
    NSDictionary *dict = (NSDictionary *)value;
    NSMutableDictionary *copy = nil;
    for (NSString *k in @[@"max_Factor", @"max_Factor_AABOff", @"max-restriction-factor"]) {
        id entry = dict[k];
        if ([entry isKindOfClass:[NSNumber class]]) {
            double orig = [entry doubleValue];
            double lifted = TLLiftRestrictionFactor(orig, enabled);
            if (lifted != orig) {
                if (!copy) copy = [dict mutableCopy];
                copy[k] = @(lifted);
            }
        }
    }
    if (copy) {
        if (changed) *changed = true;
        return copy;
    }
    return value;
}

static id TLSanitizeDisplayBrightnessDict(id value, TLCapContext ctx, float *desiredOut) {
    if (desiredOut) *desiredOut = NAN;
    if (![value isKindOfClass:[NSDictionary class]]) return value;
    NSDictionary *dict = (NSDictionary *)value;
    TLDisplayBrightnessSample sample;
    memset(&sample, 0, sizeof(sample));

    id nitsObj = dict[@"Nits"];
    if ([nitsObj isKindOfClass:[NSNumber class]]) {
        sample.has_nits = true;
        sample.nits = [nitsObj doubleValue];
    }
    id dynObj = dict[@"DynSliderCap"];
    if ([dynObj isKindOfClass:[NSNumber class]]) {
        sample.has_dyn_slider_cap = true;
        sample.dyn_slider_cap = [dynObj doubleValue];
    }
    id capObj = dict[@"NitsCap"];
    if ([capObj isKindOfClass:[NSNumber class]]) {
        sample.has_nits_cap = true;
        sample.nits_cap = [capObj doubleValue];
    }
    id physObj = dict[@"NitsPhysical"];
    if ([physObj isKindOfClass:[NSNumber class]]) {
        sample.has_nits_physical = true;
        sample.nits_physical = [physObj doubleValue];
    }
    id sdrObj = dict[@"NitsSDR"];
    if ([sdrObj isKindOfClass:[NSNumber class]]) {
        sample.has_nits_sdr = true;
        sample.nits_sdr = [sdrObj doubleValue];
    }

    TLDisplayBrightnessResult res = TLSanitizeDisplayBrightnessSample(sample, ctx);
    if (desiredOut && isfinite(res.desired_nits)) {
        *desiredOut = (float)res.desired_nits;
    }
    if (!res.modified) return value;

    NSMutableDictionary *copy = [dict mutableCopy];
    if (sample.has_dyn_slider_cap) copy[@"DynSliderCap"] = @(res.dyn_slider_cap);
    if (sample.has_nits_cap) copy[@"NitsCap"] = @(res.nits_cap);
    if (sample.has_nits_physical) copy[@"NitsPhysical"] = @(res.nits_physical);
    if (sample.has_nits_sdr) copy[@"NitsSDR"] = @(res.nits_sdr);

    atomic_fetch_add(&TLDynSliderCalls, 1);
    atomic_store(&TLChanged, true);
    return copy;
}

static id TLSanitizePropertyForKey(id value, id key, bool displayContext) {
    if (![key isKindOfClass:[NSString class]]) return value;
    NSString *keyStr = (NSString *)key;
    TLCapContext ctx = TLCurrentContext();
    if (!ctx.enabled) return value;

    if (TLIsPercentThermalCapKey(keyStr)) {
        bool changed = false;
        id out = TLUncapPercentPayload(value, ctx, &changed);
        if (changed) {
            atomic_fetch_add(&TLPropCalls, 1);
            atomic_store(&TLChanged, true);
        }
        return out;
    }

    bool isHDR = false;
    if (TLIsCPMSNitsCapKey(keyStr, &isHDR)) {
        bool changed = false;
        float ceiling = isHDR ? ctx.hdr_max_nits : ctx.sdr_max_nits;
        id out = TLUncapCPMSNitsPayload(value, ceiling, ctx, &changed);
        if (changed) {
            atomic_fetch_add(&TLCPMSCalls, 1);
            atomic_store(&TLChanged, true);
        }
        return out;
    }

    if (TLIsBrightnessRestrictionsKey(keyStr)) {
        bool changed = false;
        id out = TLSanitizeBrightnessRestrictions(value, ctx.enabled, &changed);
        if (changed) {
            atomic_fetch_add(&TLDynSliderCalls, 1);
            atomic_store(&TLChanged, true);
        }
        return out;
    }

    if ([keyStr isEqualToString:@"DynamicSliderEnable"]) {
        if ([value isKindOfClass:[NSNumber class]] && [value boolValue]) {
            atomic_fetch_add(&TLDynSliderCalls, 1);
            atomic_store(&TLChanged, true);
            return @NO;
        }
        return value;
    }

    if (displayContext && [keyStr isEqualToString:@"DisplayBrightness"]) {
        return TLSanitizeDisplayBrightnessDict(value, ctx, NULL);
    }

    return value;
}

// --- Path 1: Verified 20B82 Native CLTM Hook (iPad14,6 / 20B82 only) ---

static void TLSetThermalCap(void *controller, float capNits, float fadeSeconds) {
    TLNativeThermalCapIMP original = atomic_load(&TLOriginalNativeCap);
    if (!original) return;
    float panel = NAN;
    if (controller)
        memcpy(&panel, (const uint8_t *)controller + 0x480U, sizeof(panel));
    bool calibrated = isfinite(panel) && panel >= 599.5f && panel <= 600.5f;
    if (calibrated) {
        TLUpdatePanelCeilings(panel, TLCurrentHdrMax());
    }
    TLNativeCapPolicy policy = {
        atomic_load(&TLEnabled), calibrated, TLDisplayOn(), panel
    };
    float output = TLNativeCapNits(capNits, policy);
    atomic_store(&TLLastSample, ((uint64_t)TLFloatBits(capNits) << 32) |
                                 TLFloatBits(output));
    if (TLFloatBits(output) != TLFloatBits(capNits))
        atomic_store(&TLChanged, true);
    atomic_fetch_add(&TLCLTMCalls, 1);
    // Preserve controller (X0) and fadeSeconds (S1) verbatim.
    original(controller, output, fadeSeconds);
}

static const uint8_t *TLVerifiedEntry(void) {
    if (!TLMatchesNative20B82Entry()) return NULL;
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name || !strstr(name, "/CoreBrightness.framework/CoreBrightness"))
            continue;
        const struct mach_header_64 *header = (const void *)_dyld_get_image_header(i);
        if (!header || header->magic != MH_MAGIC_64 || header->sizeofcmds > 65536)
            return NULL;
        const uint8_t *start = (const void *)header;
        const uint8_t *cursor = start + sizeof(*header);
        const uint8_t *end = cursor + header->sizeofcmds;
        bool uuidMatch = false, inExecutableSegment = false;
        intptr_t slide = _dyld_get_image_vmaddr_slide(i);
        uintptr_t entry = (uintptr_t)start + 0xFDF10U;
        for (uint32_t j = 0; j < header->ncmds; j++) {
            if ((size_t)(end - cursor) < sizeof(struct load_command)) return NULL;
            const struct load_command *lc = (const void *)cursor;
            if (lc->cmdsize < sizeof(*lc) || lc->cmdsize > (size_t)(end - cursor))
                return NULL;
            if (lc->cmd == LC_UUID && lc->cmdsize >= sizeof(struct uuid_command)) {
                const struct uuid_command *u = (const void *)lc;
                uuidMatch = memcmp(u->uuid, TLVerifiedUUID, 16) == 0;
            }
            if (lc->cmd == LC_SEGMENT_64 && lc->cmdsize >= sizeof(struct segment_command_64)) {
                const struct segment_command_64 *s = (const void *)lc;
                uintptr_t low = (uintptr_t)(s->vmaddr + slide);
                if ((s->initprot & VM_PROT_EXECUTE) && entry >= low &&
                    s->vmsize >= 384 && entry - low <= s->vmsize - 384)
                    inExecutableSegment = true;
            }
            cursor += lc->cmdsize;
        }
        if (!uuidMatch || !inExecutableSegment) return NULL;
        uint8_t digest[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256((const void *)entry, 384, digest);
        return memcmp(digest, TLVerifiedEntrySHA256, sizeof(digest)) == 0
            ? (const void *)entry : NULL;
    }
    return NULL;
}

// --- Path 2: BrightnessSystemInternal & BLControl hooks ---

static BOOL TLHookBSISetProperty(id self, SEL _cmd, id prop, id key, id client) {
    TLSetPropClientIMP orig = (TLSetPropClientIMP)TLOrigBSISetProperty;
    if (!orig) return NO;
    @try {
        prop = TLSanitizePropertyForKey(prop, key, false);
    } @catch (NSException *e) { (void)e; }
    return orig(self, _cmd, prop, key, client);
}

static void TLHookBSISetOwnedProperty(id self, SEL _cmd, id prop, id key, id client) {
    TLSetOwnedPropClientIMP orig = (TLSetOwnedPropClientIMP)TLOrigBSISetOwnedProperty;
    if (!orig) return;
    @try {
        prop = TLSanitizePropertyForKey(prop, key, false);
    } @catch (NSException *e) { (void)e; }
    orig(self, _cmd, prop, key, client);
}

static BOOL TLHookBSISetCombinableProperty(id self, SEL _cmd, id prop, id key, id client) {
    TLSetPropClientIMP orig = (TLSetPropClientIMP)TLOrigBSISetCombinableProperty;
    if (!orig) return NO;
    @try {
        prop = TLSanitizePropertyForKey(prop, key, false);
    } @catch (NSException *e) { (void)e; }
    return orig(self, _cmd, prop, key, client);
}

static id __attribute__((ns_returns_retained))
TLHookBSIAggregatedProperty(id self, SEL _cmd, id key) {
    TLAggregatedPropIMP orig = (TLAggregatedPropIMP)TLOrigBSIAggregatedProperty;
    if (!orig) return nil;
    id result = orig(self, _cmd, key);
    @try {
        result = TLSanitizePropertyForKey(result, key, false);
    } @catch (NSException *e) { (void)e; }
    return result;
}

static BOOL TLHookBLSetPropertyInternal(id self, SEL _cmd, id key, id prop, id client) {
    TLBLSetPropIMP orig = (TLBLSetPropIMP)TLOrigBLSetPropertyInternal;
    if (!orig) return NO;
    @try {
        prop = TLSanitizePropertyForKey(prop, key, false);
    } @catch (NSException *e) { (void)e; }
    return orig(self, _cmd, key, prop, client);
}

static void TLHookBLHandleNotification(id self, SEL _cmd, id key, id val) {
    TLBLHandleNotifIMP orig = (TLBLHandleNotifIMP)TLOrigBLHandleNotification;
    if (!orig) return;
    @try {
        val = TLSanitizePropertyForKey(val, key, true);
    } @catch (NSException *e) { (void)e; }
    orig(self, _cmd, key, val);
}

// --- Path 3: CBDisplayContaineriOS, CBDisplayModuleiOS, CBCAManager, CBEDRModule, CBSBIM ---

static void TLNeutralizeDisplayModuleCaps(id module) {
    if (!module) return;
    TLRefreshPanelCeilingsFromModule(module);
    if (!atomic_load(&TLEnabled) || !TLDisplayOn()) return;

    float sdrMax = TLCurrentSdrMax();
    float capCeiling = TLCurrentHdrMax();

    float dynCap = TLReadFloatIvar(module, "_dynSliderCap");
    if (isfinite(dynCap) && dynCap > 0.0f && dynCap < sdrMax - 0.05f) {
        TLWriteFloatIvar(module, "_dynSliderCap", sdrMax);
    }

    TLWriteBoolIvar(module, "_rtplcCapApplied", false);

    float rtplcCap = TLReadFloatIvar(module, "_rtplcCap");
    if (isfinite(rtplcCap) && rtplcCap > 0.0f && rtplcCap < capCeiling) {
        TLWriteFloatIvar(module, "_rtplcCap", capCeiling);
    }
    float rtplcTarget = TLReadFloatIvar(module, "_currentRTPLCTarget");
    if (isfinite(rtplcTarget) && rtplcTarget > 0.0f && rtplcTarget < capCeiling) {
        TLWriteFloatIvar(module, "_currentRTPLCTarget", capCeiling);
    }
    float rampStart = TLReadFloatIvar(module, "_nitsAtRTPLCRampStart");
    if (isfinite(rampStart) && rampStart > 0.0f && rampStart < capCeiling) {
        TLWriteFloatIvar(module, "_nitsAtRTPLCRampStart", capCeiling);
    }
    float capToCA = TLReadFloatIvar(module, "_currentCapToCA");
    if (isfinite(capToCA) && capToCA > 0.0f && capToCA < sdrMax) {
        TLWriteFloatIvar(module, "_currentCapToCA", sdrMax);
    }
}

static BOOL TLHookContainerSetProperty(id self, SEL _cmd, id prop, id key) {
    TLModuleSetPropIMP orig = (TLModuleSetPropIMP)TLOrigContainerSetProperty;
    if (!orig) return NO;
    @try {
        prop = TLSanitizePropertyForKey(prop, key, false);
    } @catch (NSException *e) { (void)e; }
    return orig(self, _cmd, prop, key);
}

static void TLHookContainerHandleNotification(id self, SEL _cmd, id key, id prop, id from) {
    TLContainerNotifIMP orig = (TLContainerNotifIMP)TLOrigContainerHandleNotification;
    if (!orig) return;
    @try {
        prop = TLSanitizePropertyForKey(prop, key, true);
    } @catch (NSException *e) { (void)e; }
    orig(self, _cmd, key, prop, from);
}

static BOOL TLHookDisplayModSetProperty(id self, SEL _cmd, id prop, id key) {
    TLModuleSetPropIMP orig = (TLModuleSetPropIMP)TLOrigDisplayModSetProperty;
    if (!orig) return NO;
    @try {
        TLRefreshPanelCeilingsFromModule(self);
        prop = TLSanitizePropertyForKey(prop, key, false);
    } @catch (NSException *e) { (void)e; }
    return orig(self, _cmd, prop, key);
}

static void TLHookDisplayModHandleNotification(id self, SEL _cmd, id key, id prop) {
    TLModuleNotifIMP orig = (TLModuleNotifIMP)TLOrigDisplayModHandleNotification;
    if (!orig) return;
    @try {
        TLRefreshPanelCeilingsFromModule(self);
        prop = TLSanitizePropertyForKey(prop, key, true);
    } @catch (NSException *e) { (void)e; }
    orig(self, _cmd, key, prop);
}

static void TLHookDisplayModBrightnessUpdate(id self, SEL _cmd, id prop) {
    TLObjectArgIMP orig = (TLObjectArgIMP)TLOrigDisplayModBrightnessUpdate;
    if (!orig) return;
    float prevDesired = TLThreadDesiredNits;
    float desired = NAN;
    @try {
        TLNeutralizeDisplayModuleCaps(self);
        TLCapContext ctx = TLCurrentContext();
        prop = TLSanitizeDisplayBrightnessDict(prop, ctx, &desired);
    } @catch (NSException *e) { (void)e; }
    TLThreadDesiredNits = desired;
    orig(self, _cmd, prop);
    TLThreadDesiredNits = prevDesired;
    @try {
        TLNeutralizeDisplayModuleCaps(self);
    } @catch (NSException *e) { (void)e; }
}

static void TLHookDisplayModUpdateSDRLimits(id self, SEL _cmd, id arg) {
    TLObjectArgIMP orig = (TLObjectArgIMP)TLOrigDisplayModUpdateSDRLimits;
    if (!orig) return;
    @try { TLNeutralizeDisplayModuleCaps(self); } @catch (NSException *e) { (void)e; }
    orig(self, _cmd, arg);
    @try { TLNeutralizeDisplayModuleCaps(self); } @catch (NSException *e) { (void)e; }
}

static float TLHookDisplayModComputeComp(id self, SEL _cmd) {
    TLFloatNoArgIMP orig = (TLFloatNoArgIMP)TLOrigDisplayModComputeComp;
    if (!orig) return 1.0f;
    float result = orig(self, _cmd);
    if (atomic_load(&TLEnabled) && TLDisplayOn() &&
        isfinite(result) && result > 0.0f && result < 1.0f) {
        return 1.0f;
    }
    return result;
}

static void TLHookDisplayModHandleEDRReq(id self, SEL _cmd, id req) {
    TLObjectArgIMP orig = (TLObjectArgIMP)TLOrigDisplayModHandleEDRReq;
    if (!orig) return;
    @try { TLNeutralizeDisplayModuleCaps(self); } @catch (NSException *e) { (void)e; }
    orig(self, _cmd, req);
    @try { TLNeutralizeDisplayModuleCaps(self); } @catch (NSException *e) { (void)e; }
}

static void TLHookDisplayModUpdateEDRState(id self, SEL _cmd, unsigned long long ev, float headroom) {
    TLUpdateEDRIMP orig = (TLUpdateEDRIMP)TLOrigDisplayModUpdateEDRState;
    if (!orig) return;
    @try { TLNeutralizeDisplayModuleCaps(self); } @catch (NSException *e) { (void)e; }
    orig(self, _cmd, ev, headroom);
    @try { TLNeutralizeDisplayModuleCaps(self); } @catch (NSException *e) { (void)e; }
}

static void TLHookCAManagerBrightnessHandler(id self, SEL _cmd, id prop) {
    TLObjectArgIMP orig = (TLObjectArgIMP)TLOrigCAManagerBrightnessHandler;
    if (!orig) return;
    @try {
        prop = TLSanitizeDisplayBrightnessDict(prop, TLCurrentContext(), NULL);
    } @catch (NSException *e) { (void)e; }
    orig(self, _cmd, prop);
}

static void TLHookEDRModBrightnessUpdate(id self, SEL _cmd, id prop) {
    TLObjectArgIMP orig = (TLObjectArgIMP)TLOrigEDRModBrightnessUpdate;
    if (!orig) return;
    @try {
        prop = TLSanitizeDisplayBrightnessDict(prop, TLCurrentContext(), NULL);
    } @catch (NSException *e) { (void)e; }
    orig(self, _cmd, prop);
}

static void TLHookEDRModHandleNotification(id self, SEL _cmd, id key, id prop) {
    TLModuleNotifIMP orig = (TLModuleNotifIMP)TLOrigEDRModHandleNotification;
    if (!orig) return;
    @try {
        prop = TLSanitizePropertyForKey(prop, key, true);
    } @catch (NSException *e) { (void)e; }
    orig(self, _cmd, key, prop);
}

static void TLHookSBIMMitigationTimer(id self, SEL _cmd) {
    TLVoidNoArgIMP orig = (TLVoidNoArgIMP)TLOrigSBIMMitigationTimer;
    if (!orig) return;
    if (atomic_load(&TLEnabled) && TLDisplayOn()) {
        @try {
            if ([self respondsToSelector:@selector(resetMitigationState)]) {
                [self resetMitigationState];
            }
        } @catch (NSException *e) { (void)e; }
        return;
    }
    orig(self, _cmd);
}

// --- Path 4: CBBrightnessProxyCA hardware commit layer ---

static void TLHookCASetBrightnessLimit(id self, SEL _cmd, float limit) {
    TLFloatArgIMP orig = (TLFloatArgIMP)TLOrigCASetBrightnessLimit;
    if (!orig) return;
    float sdrMax = TLCurrentSdrMax();
    float output = TLLiftPositiveNitsCap(limit, sdrMax,
                                         atomic_load(&TLEnabled), TLDisplayOn());
    if (TLFloatBits(output) != TLFloatBits(limit)) {
        atomic_fetch_add(&TLCACalls, 1);
        atomic_store(&TLChanged, true);
    }
    orig(self, _cmd, output);
}

static void TLHookCASetSDRBrightness(id self, SEL _cmd, float nits) {
    TLFloatArgIMP orig = (TLFloatArgIMP)TLOrigCASetSDRBrightness;
    if (!orig) return;
    float output = nits;
    float desired = TLThreadDesiredNits;
    if (atomic_load(&TLEnabled) && TLDisplayOn() &&
        isfinite(desired) && desired > 0.0f &&
        isfinite(nits) && nits > 0.0f && nits < desired - 0.25f) {
        output = desired;
        atomic_fetch_add(&TLCACalls, 1);
        atomic_store(&TLChanged, true);
    }
    orig(self, _cmd, output);
}

// --- Path 5: CPMSAgent power budget pipeline ---

static double TLExtractMaxNumber(id obj) {
    if (!obj) return NAN;
    if ([obj isKindOfClass:[NSNumber class]]) {
        double v = [obj doubleValue];
        return (isfinite(v) && v > 0.0) ? v : NAN;
    }
    if ([obj isKindOfClass:[NSArray class]]) {
        double best = NAN;
        for (id item in (NSArray *)obj) {
            double v = TLExtractMaxNumber(item);
            if (isfinite(v) && (!isfinite(best) || v > best)) best = v;
        }
        return best;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = (NSDictionary *)obj;
        id explicitMax = d[@"cpms_maxPwr"];
        if ([explicitMax isKindOfClass:[NSNumber class]]) {
            double v = [explicitMax doubleValue];
            if (isfinite(v) && v > 0.0) return v;
        }
        double best = NAN;
        for (id key in d) {
            double v = TLExtractMaxNumber(d[key]);
            if (isfinite(v) && (!isfinite(best) || v > best)) best = v;
        }
        return best;
    }
    return NAN;
}

static NSDictionary<NSString *, NSNumber *> *TLBuildCPMSMaxLevels(id powerLevels) {
    if (![powerLevels isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *dict = (NSDictionary *)powerLevels;
    NSMutableDictionary<NSString *, NSNumber *> *result = [NSMutableDictionary dictionary];
    double overallMax = NAN;
    for (id key in dict) {
        if (![key isKindOfClass:[NSString class]]) continue;
        double m = TLExtractMaxNumber(dict[key]);
        if (isfinite(m) && m > 0.0) {
            result[(NSString *)key] = @(m);
            if (!isfinite(overallMax) || m > overallMax) overallMax = m;
        }
    }
    if (isfinite(overallMax)) result[@"*"] = @(overallMax);
    return result.count > 0 ? result : nil;
}

static NSDictionary *TLUpliftCPMSBudgetDict(NSDictionary *budget,
                                            NSDictionary *referenceMax,
                                            bool *changed) {
    if (changed) *changed = false;
    if (![budget isKindOfClass:[NSDictionary class]] ||
        ![referenceMax isKindOfClass:[NSDictionary class]])
        return budget;
    bool enabled = atomic_load(&TLEnabled);
    bool displayOn = TLDisplayOn();
    if (!enabled || !displayOn) return budget;

    NSNumber *fallback = referenceMax[@"*"];
    NSMutableDictionary *copy = nil;
    for (id key in budget) {
        id val = budget[key];
        if (![val isKindOfClass:[NSNumber class]]) continue;
        id refObj = referenceMax[key] ?: fallback;
        if (![refObj isKindOfClass:[NSNumber class]]) continue;
        double granted = [val doubleValue];
        double ceiling = [refObj doubleValue];
        double lifted = TLLiftCPMSBudget(granted, ceiling, enabled, displayOn);
        if (lifted != granted) {
            if (!copy) copy = [budget mutableCopy];
            copy[key] = @(lifted);
        }
    }
    if (copy) {
        if (changed) *changed = true;
        return copy;
    }
    return budget;
}

static void TLWrapCPMSClientDescription(id desc) {
    if (!desc) return;
    @try {
        if (objc_getAssociatedObject(desc, TLCPMSWrappedAssocKey)) return;
        if (![desc respondsToSelector:@selector(notificationCallback)] ||
            ![desc respondsToSelector:@selector(setNotificationCallback:)])
            return;
        void (^origCallback)(NSDictionary *) = [desc notificationCallback];
        if (!origCallback) return;
        id powerLevels = [desc respondsToSelector:@selector(powerLevels)]
            ? [desc powerLevels] : nil;
        NSDictionary<NSString *, NSNumber *> *maxLevels = TLBuildCPMSMaxLevels(powerLevels);
        if (!maxLevels) return;

        void (^copiedOrig)(NSDictionary *) = [origCallback copy];
        void (^wrapped)(NSDictionary *) = ^(NSDictionary *budget) {
            NSDictionary *outBudget = budget;
            @try {
                bool changed = false;
                outBudget = TLUpliftCPMSBudgetDict(budget, maxLevels, &changed);
                if (changed) {
                    atomic_fetch_add(&TLCPMSCalls, 1);
                    atomic_store(&TLChanged, true);
                }
            } @catch (NSException *e) { (void)e; }
            copiedOrig(outBudget);
        };
        [desc setNotificationCallback:wrapped];
        objc_setAssociatedObject(desc, TLCPMSWrappedAssocKey, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } @catch (NSException *e) { (void)e; }
}

static BOOL TLHookCPMSRegisterClient(id self, SEL _cmd, id desc, void *errOut) {
    TLCPMSRegisterIMP orig = (TLCPMSRegisterIMP)TLOrigCPMSRegisterClient;
    if (!orig) return NO;
    TLWrapCPMSClientDescription(desc);
    return orig(self, _cmd, desc, errOut);
}

static id __attribute__((ns_returns_retained))
TLHookCPMSCopyBudget(id self, SEL _cmd, id req, long long clientId, void *errOut) {
    TLCPMSCopyBudgetIMP orig = (TLCPMSCopyBudgetIMP)TLOrigCPMSCopyBudget;
    if (!orig) return nil;
    id result = orig(self, _cmd, req, clientId, errOut);
    @try {
        if ([result isKindOfClass:[NSDictionary class]] &&
            [req isKindOfClass:[NSDictionary class]]) {
            bool changed = false;
            NSDictionary *lifted = TLUpliftCPMSBudgetDict(result, req, &changed);
            if (changed) {
                atomic_fetch_add(&TLCPMSCalls, 1);
                atomic_store(&TLChanged, true);
                return lifted;
            }
        }
    } @catch (NSException *e) { (void)e; }
    return result;
}

static id __attribute__((ns_returns_retained))
TLHookCPMSCopyBudgetProfile(id self, SEL _cmd, id req, long long clientId, id profile, void *errOut) {
    TLCPMSCopyBudgetProfileIMP orig = (TLCPMSCopyBudgetProfileIMP)TLOrigCPMSCopyBudgetProfile;
    if (!orig) return nil;
    id result = orig(self, _cmd, req, clientId, profile, errOut);
    @try {
        if ([result isKindOfClass:[NSDictionary class]] &&
            [req isKindOfClass:[NSDictionary class]]) {
            bool changed = false;
            NSDictionary *lifted = TLUpliftCPMSBudgetDict(result, req, &changed);
            if (changed) {
                atomic_fetch_add(&TLCPMSCalls, 1);
                atomic_store(&TLChanged, true);
                return lifted;
            }
        }
    } @catch (NSException *e) { (void)e; }
    return result;
}

static id TLHookCPMSRequestBudget(id self, SEL _cmd, id req, long long clientId, void *errOut) {
    TLCPMSRequestBudgetIMP orig = (TLCPMSRequestBudgetIMP)TLOrigCPMSRequestBudget;
    if (!orig) return nil;
    id result = orig(self, _cmd, req, clientId, errOut);
    @try {
        if ([result isKindOfClass:[NSDictionary class]] &&
            [req isKindOfClass:[NSDictionary class]]) {
            bool changed = false;
            NSDictionary *lifted = TLUpliftCPMSBudgetDict(result, req, &changed);
            if (changed) {
                atomic_fetch_add(&TLCPMSCalls, 1);
                atomic_store(&TLChanged, true);
                return lifted;
            }
        }
    } @catch (NSException *e) { (void)e; }
    return result;
}

static void TLInstallCPMSHooks(uint64_t *hooksMask) {
    dlopen("/System/Library/PrivateFrameworks/CPMS.framework/CPMS", RTLD_NOLOAD | RTLD_LOCAL);
    Class cpmsCls = objc_getClass("CPMSAgent");
    if (!cpmsCls) return;

    bool any = false;
    any |= TLHookObjCMethod(cpmsCls, @selector(registerClientWithDescription:error:),
                            4, "Bc", "@^", (IMP)TLHookCPMSRegisterClient, &TLOrigCPMSRegisterClient);
    any |= TLHookObjCMethod(cpmsCls, @selector(copyPowerBudgetForRequest:forClient:error:),
                            5, "@", "@q^", (IMP)TLHookCPMSCopyBudget, &TLOrigCPMSCopyBudget);
    any |= TLHookObjCMethod(cpmsCls, @selector(copyPowerBudgetForRequest:forClient:withPowerProfile:error:),
                            6, "@", "@q@^", (IMP)TLHookCPMSCopyBudgetProfile, &TLOrigCPMSCopyBudgetProfile);
    any |= TLHookObjCMethod(cpmsCls, @selector(requestPowerBudget:forClient:error:),
                            5, "@", "@q^", (IMP)TLHookCPMSRequestBudget, &TLOrigCPMSRequestBudget);

    @try {
        if ([cpmsCls respondsToSelector:@selector(sharedCPMSAgent)]) {
            id agent = [cpmsCls sharedCPMSAgent];
            if (agent && [agent respondsToSelector:@selector(clientSet)]) {
                id rawSet = [agent clientSet];
                if ([rawSet isKindOfClass:[NSSet class]]) {
                    NSSet *snapshot = [(NSSet *)rawSet copy];
                    for (id desc in snapshot) {
                        TLWrapCPMSClientDescription(desc);
                        any = true;
                    }
                }
            }
        }
    } @catch (NSException *e) { (void)e; }

    if (any) *hooksMask |= TL_HOOK_CPMS_AGENT;
}

// --- Path 6: Pre-Load Cap Reset (clears boot-time DynSliderCap / thermal caps) ---

static void TLResetActiveCaps(void) {
    if (!atomic_load(&TLEnabled) || !TLDisplayOn()) return;
    @autoreleasepool {
        @try {
            Class clientCls = NSClassFromString(@"BrightnessSystemClient");
            if (!clientCls) return;
            id client = [[clientCls alloc] init];
            if (!client) return;

            for (NSString *key in @[@"MaxBrightness", @"BrightnessWeakCap", @"BackLight_maxLI"]) {
                [client setProperty:@(100.0) forKey:key];
            }
            [client setProperty:@NO forKey:@"DynamicSliderEnable"];

            id restrictions = [client copyPropertyForKey:@"BrightnessRestrictions"];
            if ([restrictions isKindOfClass:[NSDictionary class]]) {
                bool changed = false;
                id patched = TLSanitizeBrightnessRestrictions(restrictions, true, &changed);
                if (changed) {
                    [client setProperty:patched forKey:@"BrightnessRestrictions"];
                }
            }

            id current = [client copyPropertyForKey:@"DisplayBrightness"];
            if ([current isKindOfClass:[NSDictionary class]]) {
                NSDictionary *d = (NSDictionary *)current;
                float sdrMax = TLCurrentSdrMax();
                double b = [d[@"Brightness"] isKindOfClass:[NSNumber class]]
                    ? [d[@"Brightness"] doubleValue] : NAN;
                double nits = [d[@"Nits"] isKindOfClass:[NSNumber class]]
                    ? [d[@"Nits"] doubleValue] : NAN;
                double dynCap = [d[@"DynSliderCap"] isKindOfClass:[NSNumber class]]
                    ? [d[@"DynSliderCap"] doubleValue] : NAN;
                double nitsCap = [d[@"NitsCap"] isKindOfClass:[NSNumber class]]
                    ? [d[@"NitsCap"] doubleValue] : NAN;
                double phys = [d[@"NitsPhysical"] isKindOfClass:[NSNumber class]]
                    ? [d[@"NitsPhysical"] doubleValue] : NAN;

                bool needsRefresh =
                    (isfinite(dynCap) && dynCap > 0.0 && dynCap < sdrMax - 0.5) ||
                    (isfinite(nitsCap) && nitsCap > 0.0 && nitsCap < sdrMax - 0.5) ||
                    (isfinite(nits) && isfinite(phys) && nits > 0.0 && phys > 0.0 &&
                     phys < fmin(nits, (double)sdrMax) - 1.0);

                if (needsRefresh && isfinite(b) && b > 0.02 && b <= 1.0) {
                    double nudged = (b > 0.5) ? (b - 0.001) : (b + 0.001);
                    [client setProperty:@{ @"Brightness": @(nudged) } forKey:@"DisplayBrightness"];
                    usleep(40000);
                    [client setProperty:@{ @"Brightness": @(b) } forKey:@"DisplayBrightness"];
                }
            }
            atomic_store(&TLResetOK, true);
        } @catch (NSException *e) { (void)e; }
    }
}

// --- Telemetry publishing ---

static void TLPublish(void) {
    uint64_t hooks = atomic_load(&TLHooksMask);
    uint64_t state = (hooks != 0) ? TL_STATE_LOADED : 0;
    if (atomic_load(&TLEnabled)) state |= TL_STATE_ENABLED;
    if (TLCriticalOrUnknown()) state |= TL_STATE_CRITICAL;
    if (TLDisplayOn()) state |= TL_STATE_DISPLAY;
    if (atomic_load(&TLChanged)) state |= TL_STATE_CHANGED;
    if (atomic_load(&TLResetOK)) state |= TL_STATE_RESET_OK;

    notify_set_state(TLStateToken, state);
    notify_set_state(TLHooksToken, hooks);
    notify_set_state(TLSampleToken, atomic_load(&TLLastSample));
    uint64_t maxNitsPacked = (((uint64_t)TLFloatBits(TLCurrentSdrMax())) << 32) |
                             (uint64_t)TLFloatBits(TLCurrentHdrMax());
    notify_set_state(TLMaxNitsToken, maxNitsPacked);
    notify_set_state(TLCountCLTMToken, atomic_load(&TLCLTMCalls));
    notify_set_state(TLCountPropToken, atomic_load(&TLPropCalls));
    notify_set_state(TLCountDynSliderToken, atomic_load(&TLDynSliderCalls));
    notify_set_state(TLCountCPMSToken, atomic_load(&TLCPMSCalls));
    notify_set_state(TLCountCAToken, atomic_load(&TLCACalls));
    notify_post(TL_PONG);
}

// --- backboardd installation (unified iPadOS 16-17, optional verified 20B82 native entry) ---

static void TLInstallBackboard(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        @autoreleasepool {
            if (!dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness",
                        RTLD_NOW | RTLD_LOCAL))
                return;

            TLProcess = NSProcessInfo.processInfo;
            TLReadPreference();

            if (notify_register_check("com.apple.iokit.hid.displayStatus", &TLDisplayToken) != NOTIFY_STATUS_OK ||
                notify_register_check(TL_STATE, &TLStateToken) != NOTIFY_STATUS_OK ||
                notify_register_check(TL_HOOKS, &TLHooksToken) != NOTIFY_STATUS_OK ||
                notify_register_check(TL_SAMPLE, &TLSampleToken) != NOTIFY_STATUS_OK ||
                notify_register_check(TL_MAX_NITS, &TLMaxNitsToken) != NOTIFY_STATUS_OK ||
                notify_register_check(TL_COUNT_CLTM, &TLCountCLTMToken) != NOTIFY_STATUS_OK ||
                notify_register_check(TL_COUNT_PROP, &TLCountPropToken) != NOTIFY_STATUS_OK ||
                notify_register_check(TL_COUNT_DYNSLIDER, &TLCountDynSliderToken) != NOTIFY_STATUS_OK ||
                notify_register_check(TL_COUNT_CPMS, &TLCountCPMSToken) != NOTIFY_STATUS_OK ||
                notify_register_check(TL_COUNT_CA, &TLCountCAToken) != NOTIFY_STATUS_OK)
                return;

            void *lib = dlopen("/var/jb/usr/lib/libsubstrate.dylib", RTLD_NOW | RTLD_GLOBAL);
            TLHookFunction hookFn = lib ? (TLHookFunction)dlsym(lib, "MSHookFunction") : NULL;
            TLMSHookMessageEx = lib ? (TLHookMessageEx)dlsym(lib, "MSHookMessageEx") : NULL;

            uint64_t hooksMask = 0;

            // 1. Optional verified native 20B82 CLTM cap hook at CoreBrightness + 0xFDF10.
            // Strictly gated on iPad14,6 + 20B82 + UUID + 384-byte SHA-256; skipped on iPadOS 17.
            const uint8_t *entry = TLVerifiedEntry();
            if (entry && hookFn) {
                void *originalNative = NULL;
                hookFn((void *)entry, (void *)TLSetThermalCap, &originalNative);
                if (originalNative && originalNative != (void *)TLSetThermalCap) {
                    atomic_store(&TLOriginalNativeCap, (TLNativeThermalCapIMP)originalNative);
                    hooksMask |= TL_HOOK_NATIVE_CLTM;
                }
            }

            // 2. BrightnessSystemInternal (MaxBrightness, BrightnessWeakCap, CPMS, Restrictions)
            Class bsiCls = objc_getClass("BrightnessSystemInternal");
            if (bsiCls) {
                bool ok = false;
                ok |= TLHookObjCMethod(bsiCls, @selector(setProperty:forKey:client:),
                                       5, "Bc", "@@@", (IMP)TLHookBSISetProperty, &TLOrigBSISetProperty);
                ok |= TLHookObjCMethod(bsiCls, @selector(setOwnedProperty:forKey:client:),
                                       5, "v", "@@@", (IMP)TLHookBSISetOwnedProperty, &TLOrigBSISetOwnedProperty);
                ok |= TLHookObjCMethod(bsiCls, @selector(setCombinableProperty:forKey:client:),
                                       5, "Bc", "@@@", (IMP)TLHookBSISetCombinableProperty, &TLOrigBSISetCombinableProperty);
                ok |= TLHookObjCMethod(bsiCls, @selector(newAggregatedPropertyForCombinablePropertiesForKey:),
                                       3, "@", "@", (IMP)TLHookBSIAggregatedProperty, &TLOrigBSIAggregatedProperty);
                if (ok) hooksMask |= TL_HOOK_BSI_PROPS;
            }

            // 3. BLControl internal property/notification hooks
            Class blCls = objc_getClass("BLControl");
            if (blCls) {
                bool ok = false;
                ok |= TLHookObjCMethod(blCls, @selector(setPropertyInternalWithKey:property:client:),
                                       5, "Bc", "@@@", (IMP)TLHookBLSetPropertyInternal, &TLOrigBLSetPropertyInternal);
                ok |= TLHookObjCMethod(blCls, @selector(handleNotificationInternalForKey:withValue:),
                                       4, "v", "@@", (IMP)TLHookBLHandleNotification, &TLOrigBLHandleNotification);
                if (ok) hooksMask |= TL_HOOK_BLCONTROL;
            }

            // 4. CBDisplayContaineriOS & CBDisplayModuleiOS (DynSliderCap, DisplayBrightness, RTPLC, CPMS)
            Class containerCls = objc_getClass("CBDisplayContaineriOS");
            if (containerCls) {
                TLHookObjCMethod(containerCls, @selector(setProperty:forKey:),
                                 4, "Bc", "@@", (IMP)TLHookContainerSetProperty, &TLOrigContainerSetProperty);
                TLHookObjCMethod(containerCls, @selector(handleNotificationForKey:withProperty:from:),
                                 5, "v", "@@@", (IMP)TLHookContainerHandleNotification, &TLOrigContainerHandleNotification);
            }

            Class dispModCls = objc_getClass("CBDisplayModuleiOS");
            if (dispModCls) {
                bool ok = false;
                ok |= TLHookObjCMethod(dispModCls, @selector(setProperty:forKey:),
                                       4, "Bc", "@@", (IMP)TLHookDisplayModSetProperty, &TLOrigDisplayModSetProperty);
                ok |= TLHookObjCMethod(dispModCls, @selector(handleNotificationForKey:withProperty:),
                                       4, "v", "@@", (IMP)TLHookDisplayModHandleNotification, &TLOrigDisplayModHandleNotification);
                ok |= TLHookObjCMethod(dispModCls, @selector(handleDisplayBrightnessUpdate:),
                                       3, "v", "@", (IMP)TLHookDisplayModBrightnessUpdate, &TLOrigDisplayModBrightnessUpdate);
                ok |= TLHookObjCMethod(dispModCls, @selector(updateSDRLimits:),
                                       3, "v", "@", (IMP)TLHookDisplayModUpdateSDRLimits, &TLOrigDisplayModUpdateSDRLimits);
                ok |= TLHookObjCMethod(dispModCls, @selector(computeBrightnessCompensation),
                                       2, "f", "", (IMP)TLHookDisplayModComputeComp, &TLOrigDisplayModComputeComp);
                TLHookObjCMethod(dispModCls, @selector(handleEDRHeadroomRequest:),
                                 3, "v", "@", (IMP)TLHookDisplayModHandleEDRReq, &TLOrigDisplayModHandleEDRReq);
                TLHookObjCMethod(dispModCls, @selector(updateEDRStateForEvent:andHeadroom:),
                                 4, "v", "Qf", (IMP)TLHookDisplayModUpdateEDRState, &TLOrigDisplayModUpdateEDRState);
                if (ok) hooksMask |= TL_HOOK_DISPLAY_MOD;
            }

            // 5. CBBrightnessProxyCA (BLNitsCap & IOMFBBrightnessLevel commit layer)
            Class caProxyCls = objc_getClass("CBBrightnessProxyCA");
            if (caProxyCls) {
                bool ok = false;
                ok |= TLHookObjCMethod(caProxyCls, @selector(setBrightnessLimit:),
                                       3, "v", "f", (IMP)TLHookCASetBrightnessLimit, &TLOrigCASetBrightnessLimit);
                ok |= TLHookObjCMethod(caProxyCls, @selector(setSDRBrightness:),
                                       3, "v", "f", (IMP)TLHookCASetSDRBrightness, &TLOrigCASetSDRBrightness);
                if (ok) hooksMask |= TL_HOOK_BRIGHTNESS_CA;
            }

            // 6. CBCAManager, CBEDRModule, CBSBIM
            bool edrOk = false;
            Class caMgrCls = objc_getClass("CBCAManager");
            if (caMgrCls) {
                edrOk |= TLHookObjCMethod(caMgrCls, @selector(displayBrightnessPropertyHandler:),
                                          3, "v", "@", (IMP)TLHookCAManagerBrightnessHandler, &TLOrigCAManagerBrightnessHandler);
            }
            Class edrModCls = objc_getClass("CBEDRModule");
            if (edrModCls) {
                edrOk |= TLHookObjCMethod(edrModCls, @selector(handleBrightnessUpdate:),
                                          3, "v", "@", (IMP)TLHookEDRModBrightnessUpdate, &TLOrigEDRModBrightnessUpdate);
                edrOk |= TLHookObjCMethod(edrModCls, @selector(handleNotificationForKey:withProperty:),
                                          4, "v", "@@", (IMP)TLHookEDRModHandleNotification, &TLOrigEDRModHandleNotification);
            }
            Class sbimCls = objc_getClass("CBSBIM");
            if (sbimCls) {
                edrOk |= TLHookObjCMethod(sbimCls, @selector(mitigationTimerHandler),
                                          2, "v", "", (IMP)TLHookSBIMMitigationTimer, &TLOrigSBIMMitigationTimer);
            }
            if (edrOk) hooksMask |= TL_HOOK_EDR_SBIM;

            // 7. CPMSAgent power budget callbacks & queries
            TLInstallCPMSHooks(&hooksMask);

            // Fail-closed: require at least core property/display hooks to succeed.
            if ((hooksMask & (TL_HOOK_BSI_PROPS | TL_HOOK_DISPLAY_MOD | TL_HOOK_NATIVE_CLTM)) == 0)
                return;

            atomic_store(&TLHooksMask, hooksMask);

            notify_register_dispatch(TL_PREFS, &TLPreferenceToken,
                dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int token) {
                    (void)token;
                    @autoreleasepool {
                        bool wasEnabled = atomic_load(&TLEnabled);
                        TLReadPreference();
                        if (!wasEnabled && atomic_load(&TLEnabled)) {
                            TLResetActiveCaps();
                        }
                    }
                });

            notify_register_dispatch(TL_PING, &TLPingToken,
                dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int token) {
                    (void)token;
                    @autoreleasepool { TLPublish(); }
                });

            notify_register_dispatch(TL_RESET, &TLResetToken,
                dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int token) {
                    (void)token;
                    @autoreleasepool { TLResetActiveCaps(); }
                });

            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC),
                dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                    TLResetActiveCaps();
                });
        }
    });
}

// --- thermalmonitord hooks (BackLightCC + BrightnessSystemClient ONLY) ---

static void TLHookBackLightSetMaxLI(id self, SEL _cmd, int ceiling) {
    TLIntArgIMP orig = (TLIntArgIMP)TLOrigBackLightSetMaxLI;
    if (!orig) return;
    int out = TLLiftPercentCeilingInt(ceiling, atomic_load(&TLEnabled));
    orig(self, _cmd, out);
}

static void TLHookBackLightSetMaxLISoft(id self, SEL _cmd, int ceiling) {
    TLIntArgIMP orig = (TLIntArgIMP)TLOrigBackLightSetMaxLISoft;
    if (!orig) return;
    int out = TLLiftPercentCeilingInt(ceiling, atomic_load(&TLEnabled));
    orig(self, _cmd, out);
}

static void TLHookBackLightSetBrightnessKeyVoid(id self, SEL _cmd, id key, id val) {
    TLModuleNotifIMP orig = (TLModuleNotifIMP)TLOrigBackLightSetBrightnessKeyVoid;
    if (!orig) return;
    @try {
        if (TLIsPercentThermalCapKey(key) && atomic_load(&TLEnabled)) {
            TLCapContext ctx = { true, true, 600.0f, 600.0f };
            val = TLUncapPercentPayload(val, ctx, NULL);
        }
    } @catch (NSException *e) { (void)e; }
    orig(self, _cmd, key, val);
}

static BOOL TLHookBackLightSetBrightnessKeyBool(id self, SEL _cmd, id key, id val) {
    TLModuleSetPropIMP orig = (TLModuleSetPropIMP)TLOrigBackLightSetBrightnessKeyBool;
    if (!orig) return NO;
    @try {
        if (TLIsPercentThermalCapKey(key) && atomic_load(&TLEnabled)) {
            TLCapContext ctx = { true, true, 600.0f, 600.0f };
            val = TLUncapPercentPayload(val, ctx, NULL);
        }
    } @catch (NSException *e) { (void)e; }
    return orig(self, _cmd, key, val);
}

static BOOL TLHookClientSetProperty(id self, SEL _cmd, id prop, id key) {
    TLModuleSetPropIMP orig = (TLModuleSetPropIMP)TLOrigClientSetProperty;
    if (!orig) return NO;
    @try {
        if (TLIsPercentThermalCapKey(key) && atomic_load(&TLEnabled)) {
            TLCapContext ctx = { true, true, 600.0f, 600.0f };
            prop = TLUncapPercentPayload(prop, ctx, NULL);
        }
    } @catch (NSException *e) { (void)e; }
    return orig(self, _cmd, prop, key);
}

static BOOL TLHookClientSetPropertyForDisplay(id self, SEL _cmd, id prop, id key, unsigned long long disp) {
    TLClientSetPropDispIMP orig = (TLClientSetPropDispIMP)TLOrigClientSetPropertyForDisplay;
    if (!orig) return NO;
    @try {
        if (TLIsPercentThermalCapKey(key) && atomic_load(&TLEnabled)) {
            TLCapContext ctx = { true, true, 600.0f, 600.0f };
            prop = TLUncapPercentPayload(prop, ctx, NULL);
        }
    } @catch (NSException *e) { (void)e; }
    return orig(self, _cmd, prop, key, disp);
}

static void TLInstallThermalMonitorHooks(void) {
    TLReadPreference();
    void *lib = dlopen("/var/jb/usr/lib/libsubstrate.dylib", RTLD_NOW | RTLD_GLOBAL);
    TLMSHookMessageEx = lib ? (TLHookMessageEx)dlsym(lib, "MSHookMessageEx") : NULL;

    Class blcc = objc_getClass("BackLightCC");
    if (blcc) {
        TLHookObjCMethod(blcc, @selector(setMaxLICeiling:),
                         3, "v", "i", (IMP)TLHookBackLightSetMaxLI, &TLOrigBackLightSetMaxLI);
        TLHookObjCMethod(blcc, @selector(setMaxLICeilingSoft:),
                         3, "v", "i", (IMP)TLHookBackLightSetMaxLISoft, &TLOrigBackLightSetMaxLISoft);
        if (!TLHookObjCMethod(blcc, @selector(setBrightnessKey:value:),
                              4, "v", "@@", (IMP)TLHookBackLightSetBrightnessKeyVoid,
                              &TLOrigBackLightSetBrightnessKeyVoid)) {
            TLHookObjCMethod(blcc, @selector(setBrightnessKey:value:),
                             4, "Bc", "@@", (IMP)TLHookBackLightSetBrightnessKeyBool,
                             &TLOrigBackLightSetBrightnessKeyBool);
        }
    }

    dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness",
           RTLD_NOW | RTLD_LOCAL);
    Class clientCls = objc_getClass("BrightnessSystemClient");
    if (clientCls) {
        TLHookObjCMethod(clientCls, @selector(setProperty:forKey:),
                         4, "Bc", "@@", (IMP)TLHookClientSetProperty, &TLOrigClientSetProperty);
        TLHookObjCMethod(clientCls, @selector(setProperty:withKey:andDisplay:),
                         5, "Bc", "@@Q", (IMP)TLHookClientSetPropertyForDisplay,
                         &TLOrigClientSetPropertyForDisplay);
    }

    notify_register_dispatch(TL_PREFS, &TLPreferenceToken,
        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int token) {
            (void)token;
            @autoreleasepool { TLReadPreference(); }
        });
}

static void TLStartValidator(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC),
        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            char *const args[] = {"/var/jb/usr/libexec/thermallight-loader-lock", NULL};
            char *const env[] = {"PATH=/var/jb/usr/bin:/var/jb/bin:/usr/bin:/bin", NULL};
            pid_t child = -1;
            if (posix_spawn(&child, args[0], NULL, NULL, args, env) != 0 || child <= 1)
                return;
            int status;
            while (waitpid(child, &status, 0) < 0 && errno == EINTR) {}
        });
}

__attribute__((constructor)) static void TLInitialize(void) {
    @autoreleasepool {
        const char *program = getprogname();
        if (!program || !TLMatchesSupportedIPadOS()) return;
        if (strcmp(program, "thermalmonitord") == 0) {
            TLInstallThermalMonitorHooks();
            TLStartValidator();
        } else if (strcmp(program, "backboardd") == 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC),
                dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                    TLInstallBackboard();
                });
        }
    }
}
