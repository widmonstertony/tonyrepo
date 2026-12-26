// Shared live telemetry reader for thermallightctl and ThermalLightSettings.bundle.
// Reads daemon hook state, live panel SDR/HDR max nits, CoreBrightness DisplayBrightness,
// and IOKit AppleCLCD2/AppleCLCD/AppleARMBacklight BLNitsCap & IOMFBBrightnessLevel.
#ifndef TL_TELEMETRY_H
#define TL_TELEMETRY_H

#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <dlfcn.h>
#import <dispatch/dispatch.h>
#import <math.h>
#import <notify.h>
#import <string.h>
#import <sys/sysctl.h>
#import "Release.h"
#import "PanelReading.h"

@interface NSObject (TLTelemetryCBClient)
- (id)copyPropertyForKey:(id)key;
- (BOOL)setProperty:(id)property forKey:(id)key;
@end

#define TL_MAX_DISPLAY_ENTRIES 8

typedef struct {
    char class_name[32];
    char label[48];
    bool has_level;
    long long level_raw;
    double level_nits;
    bool has_bl_cap;
    long long bl_cap_raw;
    double bl_cap_nits;
    bool is_primary;
} TLDisplayDriverEntry;

typedef struct {
    char model[64];
    char build[32];

    bool core_loaded;
    uint64_t state_mask;
    uint64_t hooks_mask;
    uint64_t count_cltm;
    uint64_t count_prop;
    uint64_t count_dynslider;
    uint64_t count_cpms;
    uint64_t count_ca;
    float cltm_in_nits;
    float cltm_out_nits;
    float core_sdr_max_nits;
    float core_hdr_max_nits;

    bool has_cb;
    double cb_brightness;
    double cb_nits;
    double cb_dyn_slider_cap;
    double cb_nits_cap;
    double cb_nits_physical;
    double cb_nits_sdr;

    TLDisplayDriverEntry drivers[TL_MAX_DISPLAY_ENTRIES];
    int driver_count;
    bool has_primary_bl_cap;
    double primary_bl_cap_nits;
    double panel_max_nits;
    double backlight_nits;
    bool has_primary_level;
    double primary_level_nits;

    // Best resolved "max full-blood nit" for UI/CLI headline
    double full_blood_max_nits;
    char full_blood_source[48];
    double current_actual_nits;
} TLLiveSnapshot;

static inline uint64_t TLReadNotifyState(const char *name) {
    int token = -1;
    uint64_t value = 0;
    if (notify_register_check(name, &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &value);
        notify_cancel(token);
    }
    return value;
}

static inline float TLUnpackFloat32(uint32_t bits) {
    float f = 0.0f;
    memcpy(&f, &bits, sizeof(f));
    return f;
}

static inline BOOL TLPerformHandshake(void) {
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    int token = -1;
    if (notify_register_dispatch(TL_PONG, &token,
        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int t) {
            (void)t;
            dispatch_semaphore_signal(semaphore);
        }) != NOTIFY_STATUS_OK)
        return NO;
    notify_post(TL_PING);
    long result = dispatch_semaphore_wait(semaphore,
        dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC));
    notify_cancel(token);
    return result == 0 && (TLReadNotifyState(TL_STATE) & TL_STATE_LOADED) != 0;
}

static inline double TLPanelNumber(id value) {
    return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value)==CFNumberGetTypeID()
        ? [value doubleValue] : 0.;
}
static inline void TLReadPanelLimits(io_service_t service,TLLiveSnapshot *out) {
    id params=CFBridgingRelease(IORegistryEntryCreateCFProperty(service,CFSTR("IODisplayParameters"),kCFAllocatorDefault,0));
    id levels=[params isKindOfClass:NSDictionary.class] ? params[@"BrightnessMilliNits"] : nil;
    if (![levels isKindOfClass:NSDictionary.class]) levels=nil;
    double milli=TLPanelNumber(levels[@"max"]);
    double current=TLPanelNumber(levels[@"value"])/1000.;
    id cal=CFBridgingRelease(IORegistryEntryCreateCFProperty(service,CFSTR("backlight-calibration-parameters"),kCFAllocatorDefault,0));
    double fixed=[cal isKindOfClass:NSDictionary.class] ? TLPanelNumber(cal[@"lMaxPanel"]) : 0.;
    double maximum=TLPanelNits(milli,fixed);
    if (maximum>0 && !out->panel_max_nits) out->panel_max_nits=maximum;
    if (isfinite(current) && current>0 && current<=10000 && !out->backlight_nits) out->backlight_nits=current;
}

static inline void TLScanDisplayClass(const char *className, TLLiveSnapshot *out) {
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &it) != KERN_SUCCESS)
        return;
    io_service_t service;
    while ((service = IOIteratorNext(it)) != IO_OBJECT_NULL) {
        CFTypeRef matched = IORegistryEntryCreateCFProperty(service, CFSTR("IONameMatched"), kCFAllocatorDefault, 0);
        NSString *label = (matched && [(__bridge id)matched isKindOfClass:[NSString class]])
            ? (__bridge NSString *)matched : @(className);

        TLDisplayDriverEntry entry;
        memset(&entry, 0, sizeof(entry));
        strlcpy(entry.class_name, className, sizeof(entry.class_name));
        strlcpy(entry.label, label.UTF8String ?: className, sizeof(entry.label));
        entry.is_primary = ([label rangeOfString:@"dispext"].location == NSNotFound);

        if (entry.is_primary && !strcmp(className,"AppleARMBacklight")) TLReadPanelLimits(service,out);
        CFTypeRef lv = IORegistryEntryCreateCFProperty(service, CFSTR("IOMFBBrightnessLevel"), kCFAllocatorDefault, 0);
        if (lv) {
            if (CFGetTypeID(lv) == CFNumberGetTypeID()) {
                long long raw = 0;
                CFNumberGetValue((CFNumberRef)lv, kCFNumberLongLongType, &raw);
                entry.has_level = true;
                entry.level_raw = raw;
                entry.level_nits = (double)raw / 65536.0;
            }
            CFRelease(lv);
        }
        CFTypeRef cap = IORegistryEntryCreateCFProperty(service, CFSTR("BLNitsCap"), kCFAllocatorDefault, 0);
        if (cap) {
            if (CFGetTypeID(cap) == CFNumberGetTypeID()) {
                long long raw = 0;
                CFNumberGetValue((CFNumberRef)cap, kCFNumberLongLongType, &raw);
                entry.has_bl_cap = true;
                entry.bl_cap_raw = raw;
                entry.bl_cap_nits = (double)raw / 65536.0;
            }
            CFRelease(cap);
        }

        if ((entry.has_level || entry.has_bl_cap) && out->driver_count < TL_MAX_DISPLAY_ENTRIES) {
            out->drivers[out->driver_count++] = entry;
        }
        if (entry.is_primary && entry.has_bl_cap && entry.bl_cap_nits > 1.0 && !out->has_primary_bl_cap) {
            out->has_primary_bl_cap = true;
            out->primary_bl_cap_nits = entry.bl_cap_nits;
        }
        if (entry.is_primary && entry.has_level && !out->has_primary_level) {
            out->has_primary_level = true;
            out->primary_level_nits = entry.level_nits;
        }

        if (matched) CFRelease(matched);
        IOObjectRelease(service);
    }
    IOObjectRelease(it);
}

static inline void TLCollectLiveSnapshot(TLLiveSnapshot *out) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    strlcpy(out->model, "unknown", sizeof(out->model));
    strlcpy(out->build, "unknown", sizeof(out->build));
    size_t ml = sizeof(out->model), bl = sizeof(out->build);
    sysctlbyname("hw.machine", out->model, &ml, NULL, 0);
    sysctlbyname("kern.osversion", out->build, &bl, NULL, 0);

    out->core_loaded = !strncmp(out->model, "iPad", 4) && TLPerformHandshake();
    if (out->core_loaded) {
        out->state_mask = TLReadNotifyState(TL_STATE);
        out->hooks_mask = TLReadNotifyState(TL_HOOKS);
        out->count_cltm = TLReadNotifyState(TL_COUNT_CLTM);
        out->count_prop = TLReadNotifyState(TL_COUNT_PROP);
        out->count_dynslider = TLReadNotifyState(TL_COUNT_DYNSLIDER);
        out->count_cpms = TLReadNotifyState(TL_COUNT_CPMS);
        out->count_ca = TLReadNotifyState(TL_COUNT_CA);
        uint64_t sample = TLReadNotifyState(TL_SAMPLE);
        out->cltm_in_nits = TLUnpackFloat32((uint32_t)(sample >> 32));
        out->cltm_out_nits = TLUnpackFloat32((uint32_t)(sample & 0xFFFFFFFFULL));
        uint64_t maxNits = TLReadNotifyState(TL_MAX_NITS);
        float sdr = TLUnpackFloat32((uint32_t)(maxNits >> 32));
        float hdr = TLUnpackFloat32((uint32_t)(maxNits & 0xFFFFFFFFULL));
        if (isfinite(sdr) && sdr >= 100.0f && sdr <= 2500.0f) out->core_sdr_max_nits = sdr;
        if (isfinite(hdr) && hdr >= 100.0f && hdr <= 3000.0f) out->core_hdr_max_nits = hdr;
    }

    if (dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness",
               RTLD_NOW | RTLD_LOCAL)) {
        Class cls = NSClassFromString(@"BrightnessSystemClient");
        id client = cls ? [[cls alloc] init] : nil;
        id value = client ? [client copyPropertyForKey:@"DisplayBrightness"] : nil;
        if ([value isKindOfClass:[NSDictionary class]]) {
            NSDictionary *d = (NSDictionary *)value;
            out->has_cb = true;
            out->cb_brightness = [d[@"Brightness"] doubleValue];
            out->cb_nits = [d[@"Nits"] doubleValue];
            out->cb_dyn_slider_cap = [d[@"DynSliderCap"] doubleValue];
            out->cb_nits_cap = [d[@"NitsCap"] doubleValue];
            out->cb_nits_physical = [d[@"NitsPhysical"] doubleValue];
            out->cb_nits_sdr = [d[@"NitsSDR"] doubleValue];
        }
    }

    TLScanDisplayClass("AppleCLCD2", out);
    TLScanDisplayClass("AppleCLCD", out);
    TLScanDisplayClass("AppleARMBacklight", out);

    // Resolve headline "current max full-blood nit" cleanly for both AppleCLCD2 (M2) and AppleCLCD (A10X).
    if (out->has_primary_bl_cap && out->primary_bl_cap_nits >= 50.0) {
        out->full_blood_max_nits = out->primary_bl_cap_nits;
        strlcpy(out->full_blood_source, "驱动 BLNitsCap", sizeof(out->full_blood_source));
    } else if (out->core_loaded && out->core_sdr_max_nits >= 100.0f) {
        out->full_blood_max_nits = out->core_sdr_max_nits;
        strlcpy(out->full_blood_source, "核心面板上限", sizeof(out->full_blood_source));
    } else if (out->panel_max_nits > 0) {
        out->full_blood_max_nits = out->panel_max_nits;
        strlcpy(out->full_blood_source, "AppleARMBacklight 驱动上限", sizeof(out->full_blood_source));
    } else if (out->has_cb && out->cb_nits_cap >= 50.0) {
        out->full_blood_max_nits = out->cb_nits_cap;
        strlcpy(out->full_blood_source, "CoreBrightness NitsCap", sizeof(out->full_blood_source));
    } else {
        out->full_blood_max_nits = 0.0;
        strlcpy(out->full_blood_source, "未读取到上限", sizeof(out->full_blood_source));
    }

    if (out->has_primary_level && out->primary_level_nits > 0.0) {
        out->current_actual_nits = out->primary_level_nits;
    } else if (out->has_cb && out->cb_nits_physical > 0.0) {
        out->current_actual_nits = out->cb_nits_physical;
    } else if (out->backlight_nits>0) {
        out->current_actual_nits=out->backlight_nits;
    } else if (out->has_cb) {
        out->current_actual_nits = out->cb_nits;
    }
}

static inline BOOL TLTriggerCapResetCommon(void) {
    BOOL loaded = TLPerformHandshake();
    notify_post(TL_RESET);
    if (dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness",
               RTLD_NOW | RTLD_LOCAL)) {
        Class cls = NSClassFromString(@"BrightnessSystemClient");
        id client = cls ? [[cls alloc] init] : nil;
        if (client) {
            for (NSString *key in @[@"MaxBrightness", @"BrightnessWeakCap", @"BackLight_maxLI"]) {
                [client setProperty:@(100.0) forKey:key];
            }
            [client setProperty:@NO forKey:@"DynamicSliderEnable"];
        }
    }
    return loaded;
}

static inline int TLCountActiveHooks(uint64_t mask) {
    int count = 0;
    for (int i = 0; i < 7; i++) {
        if (mask & (1ULL << i)) count++;
    }
    return count;
}

#endif
