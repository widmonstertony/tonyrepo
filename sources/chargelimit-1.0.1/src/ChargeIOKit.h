// Shared IOKit battery/charger reader, multi-service writer, PowerUI SmartCharge helper,
// and mobile-user preference loader for M2 (iPadOS 16) and A10X (iPadOS 17).
#ifndef CL_CHARGE_IOKIT_H
#define CL_CHARGE_IOKIT_H

#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <dlfcn.h>
#import <dispatch/dispatch.h>
#import <objc/runtime.h>
#import <string.h>
#import "ChargePolicy.h"
#import "Release.h"

@interface NSObject (CLPowerUIRuntime)
- (instancetype)initWithClientName:(NSString *)name;
- (int)isSmartChargingCurrentlyEnabled:(NSError **)err;
- (BOOL)disableSmartCharging:(NSError **)err;
@end

typedef kern_return_t (*CLSetCFPropertiesFn)(io_registry_entry_t, CFTypeRef);

static inline kern_return_t CLSetEntryCFProperties(io_registry_entry_t entry, CFDictionaryRef props) {
    static CLSetCFPropertiesFn fn = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fn = (CLSetCFPropertiesFn)dlsym(RTLD_DEFAULT, "IORegistryEntrySetCFProperties");
    });
    if (!fn) return KERN_NOT_SUPPORTED;
    return fn(entry, (CFTypeRef)props);
}

#define CL_MAX_BATTERY_SERVICES 8

typedef struct {
    io_service_t services[CL_MAX_BATTERY_SERVICES];
    char classes[CL_MAX_BATTERY_SERVICES][64];
    int count;
    bool has_smart_battery;
} CLBatteryServiceList;

static inline void CLReleaseBatteryServices(CLBatteryServiceList *list) {
    if (!list) return;
    for (int i = 0; i < list->count; i++) {
        if (list->services[i] != IO_OBJECT_NULL) {
            IOObjectRelease(list->services[i]);
            list->services[i] = IO_OBJECT_NULL;
        }
    }
    list->count = 0;
    list->has_smart_battery = false;
}

static inline void CLCollectMatchingServices(const char *matchClass, CLBatteryServiceList *list) {
    io_iterator_t it = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(matchClass), &it) != KERN_SUCCESS ||
        it == IO_OBJECT_NULL)
        return;
    io_service_t s;
    while ((s = IOIteratorNext(it)) != IO_OBJECT_NULL) {
        bool dup = false;
        for (int i = 0; i < list->count; i++) {
            if (IOObjectIsEqualTo(list->services[i], s)) {
                dup = true;
                break;
            }
        }
        if (dup || list->count >= CL_MAX_BATTERY_SERVICES) {
            IOObjectRelease(s);
            continue;
        }
        io_name_t cls = {0};
        IOObjectGetClass(s, cls);
        // Skip accessory/HID battery nubs; target primary built-in power source & smart battery.
        if (strstr(cls, "Accessory") || strstr(cls, "HID")) {
            IOObjectRelease(s);
            continue;
        }
        list->services[list->count] = s;
        strlcpy(list->classes[list->count], cls, sizeof(list->classes[0]));
        if (strstr(cls, "AppleSmartBattery")) {
            list->has_smart_battery = true;
        }
        list->count++;
    }
    IOObjectRelease(it);
}

// Match IOPMPowerSource FIRST (matches ChargeLimiter default & works on both M2 and A10X),
// then include any distinct AppleSmartBattery services so writes hit every relevant nub.
static inline int CLOpenBatteryServices(CLBatteryServiceList *list) {
    if (!list) return 0;
    memset(list, 0, sizeof(*list));
    CLCollectMatchingServices("IOPMPowerSource", list);
    CLCollectMatchingServices("AppleSmartBattery", list);
    return list->count;
}

static inline bool CLReadBatterySnapshotFromService(io_service_t serv, CLBatterySnapshot *out) {
    if (!out) return false;
    memset(out, 0, sizeof(*out));
    if (serv == IO_OBJECT_NULL) return false;

    CFMutableDictionaryRef rawProps = NULL;
    if (IORegistryEntryCreateCFProperties(serv, &rawProps, kCFAllocatorDefault, 0) != KERN_SUCCESS ||
        !rawProps) {
        return false;
    }
    NSDictionary *info = (__bridge_transfer NSDictionary *)rawProps;

    id capObj = info[@"CurrentCapacity"];
    if (![capObj isKindOfClass:[NSNumber class]]) return false;

    out->valid = true;
    out->capacity = [capObj intValue];
    out->is_charging = [info[@"IsCharging"] boolValue];
    out->external_connected = [info[@"ExternalConnected"] boolValue];
    out->external_charge_capable = [info[@"ExternalChargeCapable"] boolValue];

    id predObj = info[@"PredictiveChargingInhibit"];
    if ([predObj isKindOfClass:[NSNumber class]]) {
        out->has_predictive_key = true;
        out->predictive_inhibit = [predObj boolValue];
    }

    id instAmp = info[@"InstantAmperage"] ?: info[@"Amperage"];
    if ([instAmp isKindOfClass:[NSNumber class]]) {
        out->instant_amperage_ma = (int)[instAmp longLongValue];
    }
    if ([info[@"Voltage"] isKindOfClass:[NSNumber class]]) {
        out->voltage_mv = [info[@"Voltage"] intValue];
    }
    if ([info[@"Temperature"] isKindOfClass:[NSNumber class]]) {
        out->temperature_c = [info[@"Temperature"] doubleValue] / 100.0;
    }
    if ([info[@"CycleCount"] isKindOfClass:[NSNumber class]]) {
        out->cycle_count = [info[@"CycleCount"] intValue];
    }

    bool adapterFromDetails = false;
    id details = info[@"AdapterDetails"];
    if ([details isKindOfClass:[NSDictionary class]]) {
        NSDictionary *ad = (NSDictionary *)details;
        if ([ad[@"Watts"] isKindOfClass:[NSNumber class]]) {
            out->adapter_watts = [ad[@"Watts"] intValue];
        }
        id desc = ad[@"Description"];
        if ([desc isKindOfClass:[NSString class]] &&
            [(NSString *)desc length] > 0 &&
            ![(NSString *)desc isEqualToString:@"batt"]) {
            adapterFromDetails = true;
        }
    }
    out->adapter_details_ac = adapterFromDetails;
    out->adapter_present = out->external_connected || out->external_charge_capable || adapterFromDetails;
    return true;
}

static inline bool CLReadBatterySnapshot(const CLBatteryServiceList *list, CLBatterySnapshot *out) {
    if (!list || !out) return false;
    for (int i = 0; i < list->count; i++) {
        if (CLReadBatterySnapshotFromService(list->services[i], out)) {
            return true;
        }
    }
    return false;
}

static inline kern_return_t CLWriteDictToAllServices(const CLBatteryServiceList *list, NSDictionary *props) {
    if (!list || list->count == 0 || !props) return KERN_INVALID_ARGUMENT;
    kern_return_t best = KERN_FAILURE;
    bool any_ok = false;
    for (int i = 0; i < list->count; i++) {
        kern_return_t kr = CLSetEntryCFProperties(list->services[i], (__bridge CFDictionaryRef)props);
        if (kr == KERN_SUCCESS) {
            any_ok = true;
            best = KERN_SUCCESS;
        } else if (!any_ok) {
            best = kr;
        }
    }
    return best;
}

static inline kern_return_t CLWriteInhibit(const CLBatteryServiceList *list, CLControlMethod method) {
    NSDictionary *props = nil;
    if (method == CL_METHOD_INFLOW) {
        props = @{
            @"ExternalConnected": @NO,
            @"IsCharging": @NO,
            @"PredictiveChargingInhibit": @YES,
        };
    } else if (method == CL_METHOD_ISCHARGING) {
        props = @{
            @"ExternalConnected": @YES,
            @"IsCharging": @NO,
            @"PredictiveChargingInhibit": @NO,
        };
    } else {
        props = @{
            @"ExternalConnected": @YES,
            @"IsCharging": @YES,
            @"PredictiveChargingInhibit": @YES,
        };
    }
    return CLWriteDictToAllServices(list, props);
}

static inline kern_return_t CLResetCharging(const CLBatteryServiceList *list) {
    NSDictionary *props = @{
        @"ExternalConnected": @YES,
        @"IsCharging": @YES,
        @"PredictiveChargingInhibit": @NO,
    };
    return CLWriteDictToAllServices(list, props);
}

// Disable iOS's built-in Optimized Battery Charging (PowerUI) so it does not overwrite
// PredictiveChargingInhibit back to NO while ChargeLimitControl is active.
static inline void CLDisableSystemSmartCharging(void) {
    @try {
        if (!dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_LAZY | RTLD_LOCAL))
            return;
        Class cls = objc_getClass("PowerUISmartChargeClient");
        if (!cls) return;
        id client = [[cls alloc] initWithClientName:@"Settings"];
        if (!client) return;
        NSError *err = nil;
        if ([client respondsToSelector:@selector(isSmartChargingCurrentlyEnabled:)] &&
            [client respondsToSelector:@selector(disableSmartCharging:)]) {
            int status = [client isSmartChargingCurrentlyEnabled:&err];
            if (!err && status != 0) {
                [client disableSmartCharging:&err];
            }
        }
    } @catch (NSException *e) { (void)e; }
}

static inline id CLCopyMobilePrefValue(CFStringRef key, NSDictionary *fallbackDict) {
    CFPropertyListRef val = CFPreferencesCopyValue(key, CL_DOMAIN, CL_MOBILE_USER, kCFPreferencesAnyHost);
    if (val) return (__bridge_transfer id)val;
    if (fallbackDict) return fallbackDict[(__bridge NSString *)key];
    return nil;
}

static inline CLChargeConfig CLReadConfig(void) {
    CLChargeConfig cfg = {
        .enabled = true,
        .limit_percent = 80,
        .hysteresis = 5,
        .method = CL_METHOD_AUTO,
    };
    CFPreferencesSynchronize(CL_DOMAIN, CL_MOBILE_USER, kCFPreferencesAnyHost);
    NSDictionary *fallback = [NSDictionary dictionaryWithContentsOfFile:@CL_PREFS_PATH];

    id enabledObj = CLCopyMobilePrefValue(CFSTR("Enabled"), fallback);
    if ([enabledObj isKindOfClass:[NSNumber class]]) {
        cfg.enabled = [enabledObj boolValue];
    }
    id limitObj = CLCopyMobilePrefValue(CFSTR("LimitPercent"), fallback);
    if ([limitObj isKindOfClass:[NSNumber class]]) {
        cfg.limit_percent = [limitObj intValue];
    }
    id hystObj = CLCopyMobilePrefValue(CFSTR("Hysteresis"), fallback);
    if ([hystObj isKindOfClass:[NSNumber class]]) {
        cfg.hysteresis = [hystObj intValue];
    }
    id methodObj = CLCopyMobilePrefValue(CFSTR("Method"), fallback);
    if ([methodObj isKindOfClass:[NSNumber class]]) {
        cfg.method = (CLControlMethod)[methodObj intValue];
    } else if ([methodObj isKindOfClass:[NSString class]]) {
        NSString *m = [(NSString *)methodObj lowercaseString];
        if ([m isEqualToString:@"predictive"]) cfg.method = CL_METHOD_PREDICTIVE;
        else if ([m isEqualToString:@"ischarging"]) cfg.method = CL_METHOD_ISCHARGING;
        else if ([m isEqualToString:@"inflow"]) cfg.method = CL_METHOD_INFLOW;
        else cfg.method = CL_METHOD_AUTO;
    }
    return CLNormalizeConfig(cfg);
}

static inline BOOL CLSaveMobilePref(CFStringRef key, id value) {
    CFPreferencesSetValue(key, (__bridge CFPropertyListRef)value,
                          CL_DOMAIN, CL_MOBILE_USER, kCFPreferencesAnyHost);
    return CFPreferencesSynchronize(CL_DOMAIN, CL_MOBILE_USER, kCFPreferencesAnyHost) ? YES : NO;
}

static inline const char *CLMethodName(CLControlMethod m) {
    switch (m) {
        case CL_METHOD_PREDICTIVE: return "PredictiveChargingInhibit";
        case CL_METHOD_ISCHARGING: return "IsCharging";
        case CL_METHOD_INFLOW:     return "ExternalConnected(禁流)";
        default:                   return "auto";
    }
}

static inline const char *CLPowerFlowName(CLPowerFlowKind k) {
    switch (k) {
        case CL_FLOW_ON_BATTERY:       return "电池供电(未插电)";
        case CL_FLOW_CHARGING:         return "充电中";
        case CL_FLOW_BYPASS:           return "已停充(旁路直供电)";
        case CL_FLOW_DISCHARGING_ON_AC:return "已停充(禁流/电池供电)";
    }
    return "未知";
}

#endif
