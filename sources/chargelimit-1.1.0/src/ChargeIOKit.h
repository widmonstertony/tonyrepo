// Shared IOKit battery/charger reader, clean ChargeLimiter-compatible writer with singular
// IORegistryEntrySetCFProperty fallback, PowerUI SmartCharge suppression, and dual-path
// mobile preference loader for M2 (iPadOS 16) and A10X (iPadOS 17).
#ifndef CL_CHARGE_IOKIT_H
#define CL_CHARGE_IOKIT_H

#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <dlfcn.h>
#import <dispatch/dispatch.h>
#import <objc/runtime.h>
#import <sys/stat.h>
#import <string.h>
#import "ChargePolicy.h"
#import "Release.h"

@interface NSObject (CLPowerUIRuntime)
- (instancetype)initWithClientName:(NSString *)name;
- (int)isSmartChargingCurrentlyEnabled:(NSError **)err;
- (BOOL)disableSmartCharging:(NSError **)err;
@end

typedef kern_return_t (*CLSetCFPropertiesFn)(io_registry_entry_t, CFTypeRef);
typedef kern_return_t (*CLSetCFPropertyFn)(io_registry_entry_t, CFStringRef, CFTypeRef);

static inline void CLResolveIOKitWriters(CLSetCFPropertiesFn *outMulti, CLSetCFPropertyFn *outSingle) {
    static CLSetCFPropertiesFn sMulti = NULL;
    static CLSetCFPropertyFn sSingle = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sMulti = (CLSetCFPropertiesFn)dlsym(RTLD_DEFAULT, "IORegistryEntrySetCFProperties");
        sSingle = (CLSetCFPropertyFn)dlsym(RTLD_DEFAULT, "IORegistryEntrySetCFProperty");
        if (!sMulti || !sSingle) {
            void *h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY | RTLD_GLOBAL);
            if (h) {
                if (!sMulti) sMulti = (CLSetCFPropertiesFn)dlsym(h, "IORegistryEntrySetCFProperties");
                if (!sSingle) sSingle = (CLSetCFPropertyFn)dlsym(h, "IORegistryEntrySetCFProperty");
            }
        }
    });
    if (outMulti) *outMulti = sMulti;
    if (outSingle) *outSingle = sSingle;
}

static inline bool CLHasIOKitWriterSymbol(void) {
    CLSetCFPropertiesFn multi = NULL;
    CLSetCFPropertyFn single = NULL;
    CLResolveIOKitWriters(&multi, &single);
    return multi != NULL || single != NULL;
}

static inline kern_return_t CLSetEntryCFProperties(io_registry_entry_t entry,
                                                   NSDictionary *props,
                                                   bool *usedSingleFallback) {
    CLSetCFPropertiesFn multi = NULL;
    CLSetCFPropertyFn single = NULL;
    CLResolveIOKitWriters(&multi, &single);

    kern_return_t kr = KERN_NOT_SUPPORTED;
    if (multi) {
        kr = multi(entry, (__bridge CFTypeRef)props);
        if (kr == KERN_SUCCESS) {
            if (usedSingleFallback) *usedSingleFallback = false;
            return KERN_SUCCESS;
        }
    }
    if (single) {
        kern_return_t lastSingle = KERN_SUCCESS;
        bool anyOk = false;
        for (NSString *k in props) {
            kern_return_t skr = single(entry, (__bridge CFStringRef)k, (__bridge CFTypeRef)props[k]);
            if (skr == KERN_SUCCESS) {
                anyOk = true;
            } else {
                lastSingle = skr;
            }
        }
        if (anyOk && lastSingle == KERN_SUCCESS) {
            if (usedSingleFallback) *usedSingleFallback = true;
            return KERN_SUCCESS;
        }
        if (kr == KERN_NOT_SUPPORTED) kr = lastSingle;
    }
    return kr;
}

#define CL_MAX_BATTERY_SERVICES 8

typedef struct {
    io_service_t services[CL_MAX_BATTERY_SERVICES];
    char classes[CL_MAX_BATTERY_SERVICES][64];
    kern_return_t last_kr[CL_MAX_BATTERY_SERVICES];
    bool has_capacity[CL_MAX_BATTERY_SERVICES];
    int count;
    bool has_smart_battery;
    bool used_single_key;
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
    list->used_single_key = false;
}

static inline bool CLServiceHasBatteryCapacity(io_service_t serv) {
    CFTypeRef cap = IORegistryEntryCreateCFProperty(serv, CFSTR("CurrentCapacity"), kCFAllocatorDefault, 0);
    if (cap) {
        CFRelease(cap);
        return true;
    }
    CFTypeRef inst = IORegistryEntryCreateCFProperty(serv, CFSTR("BatteryInstalled"), kCFAllocatorDefault, 0);
    if (inst) {
        bool ok = (CFGetTypeID(inst) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)inst));
        CFRelease(inst);
        return ok;
    }
    return false;
}

static inline void CLCollectMatchingServices(const char *matchClass,
                                             bool requireCapacity,
                                             CLBatteryServiceList *list) {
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
        if (strstr(cls, "Accessory") || strstr(cls, "HID")) {
            IOObjectRelease(s);
            continue;
        }
        bool hasCap = CLServiceHasBatteryCapacity(s);
        if (requireCapacity && !hasCap) {
            IOObjectRelease(s);
            continue;
        }
        int idx = list->count;
        list->services[idx] = s;
        strlcpy(list->classes[idx], cls, sizeof(list->classes[0]));
        list->last_kr[idx] = KERN_SUCCESS;
        list->has_capacity[idx] = hasCap;
        if (strstr(cls, "AppleSmartBattery")) {
            list->has_smart_battery = true;
        }
        list->count++;
    }
    IOObjectRelease(it);
}

// Match real IOPMPowerSource / AppleSmartBattery entries exposing CurrentCapacity first
// so dummy or auxiliary power-source nubs cannot mask real write results.
static inline int CLOpenBatteryServices(CLBatteryServiceList *list) {
    if (!list) return 0;
    memset(list, 0, sizeof(*list));
    CLCollectMatchingServices("IOPMPowerSource", true, list);
    CLCollectMatchingServices("AppleSmartBattery", true, list);
    if (list->count == 0) {
        CLCollectMatchingServices("IOPMPowerSource", false, list);
        CLCollectMatchingServices("AppleSmartBattery", false, list);
    }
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
        out->has_amperage = true;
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
    if ([info[@"DesignCapacity"] isKindOfClass:[NSNumber class]]) {
        out->design_capacity_mah = [info[@"DesignCapacity"] intValue];
    }
    id nomObj = info[@"NominalChargeCapacity"] ?: info[@"AppleRawMaxCapacity"];
    if ([nomObj isKindOfClass:[NSNumber class]]) {
        out->nominal_capacity_mah = [nomObj intValue];
    }
    if ([info[@"AppleRawCurrentCapacity"] isKindOfClass:[NSNumber class]]) {
        out->raw_current_capacity_mah = [info[@"AppleRawCurrentCapacity"] intValue];
    }
    out->health_percent = CLComputeHealthPercent(out->design_capacity_mah, out->nominal_capacity_mah);

    bool adapterFromDetails = false;
    id details = info[@"AdapterDetails"];
    if ([details isKindOfClass:[NSDictionary class]]) {
        NSDictionary *ad = (NSDictionary *)details;
        if ([ad[@"Watts"] isKindOfClass:[NSNumber class]]) {
            out->adapter_watts = [ad[@"Watts"] intValue];
            if (out->adapter_watts > 0) adapterFromDetails = true;
        }
        if ([ad[@"Current"] isKindOfClass:[NSNumber class]] && [ad[@"Current"] intValue] > 0) {
            adapterFromDetails = true;
        }
        if (([ad[@"Voltage"] isKindOfClass:[NSNumber class]] && [ad[@"Voltage"] intValue] > 0) ||
            ([ad[@"AdapterVoltage"] isKindOfClass:[NSNumber class]] && [ad[@"AdapterVoltage"] intValue] > 0)) {
            adapterFromDetails = true;
        }
        id desc = ad[@"Description"];
        if ([desc isKindOfClass:[NSString class]] && [(NSString *)desc length] > 0) {
            strlcpy(out->adapter_desc, [(NSString *)desc UTF8String], sizeof(out->adapter_desc));
            if (![(NSString *)desc isEqualToString:@"batt"]) {
                adapterFromDetails = true;
            }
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

static inline kern_return_t CLWriteDictToAllServices(CLBatteryServiceList *list, NSDictionary *props) {
    if (!list || list->count == 0 || !props) return KERN_INVALID_ARGUMENT;
    kern_return_t best = KERN_FAILURE;
    bool any_ok = false;
    for (int i = 0; i < list->count; i++) {
        bool singleUsed = false;
        kern_return_t kr = CLSetEntryCFProperties(list->services[i], props, &singleUsed);
        list->last_kr[i] = kr;
        if (kr == KERN_SUCCESS) {
            any_ok = true;
            best = KERN_SUCCESS;
            if (singleUsed) list->used_single_key = true;
        } else if (!any_ok) {
            best = kr;
        }
    }
    return best;
}

// Match ChargeLimiter's proven minimal dictionaries:
// - NEVER include ExternalConnected=@YES inside Tier 1 or Tier 2 inhibit calls (it resets charger state).
// - In Tier 3, write IsCharging=@NO first, then ExternalConnected=@NO in a SEPARATE IOKit call.
static inline kern_return_t CLWriteInhibit(CLBatteryServiceList *list, CLControlMethod method) {
    if (method == CL_METHOD_INFLOW) {
        (void)CLWriteDictToAllServices(list, @{
            @"IsCharging": @NO,
            @"PredictiveChargingInhibit": @NO,
        });
        return CLWriteDictToAllServices(list, @{
            @"ExternalConnected": @NO,
        });
    }
    if (method == CL_METHOD_ISCHARGING) {
        return CLWriteDictToAllServices(list, @{
            @"IsCharging": @NO,
            @"PredictiveChargingInhibit": @NO,
        });
    }
    // Tier 1: PredictiveChargingInhibit (native bypass)
    return CLWriteDictToAllServices(list, @{
        @"IsCharging": @YES,
        @"PredictiveChargingInhibit": @YES,
    });
}

static inline kern_return_t CLResetCharging(CLBatteryServiceList *list) {
    kern_return_t kr = CLWriteDictToAllServices(list, @{
        @"IsCharging": @YES,
        @"PredictiveChargingInhibit": @NO,
        @"ExternalConnected": @YES,
    });
    if (kr != KERN_SUCCESS) {
        kern_return_t krExt = CLWriteDictToAllServices(list, @{ @"ExternalConnected": @YES });
        kern_return_t krChg = CLWriteDictToAllServices(list, @{
            @"IsCharging": @YES,
            @"PredictiveChargingInhibit": @NO,
        });
        if (krExt == KERN_SUCCESS || krChg == KERN_SUCCESS) kr = KERN_SUCCESS;
    }
    return kr;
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

static inline NSDictionary *CLLoadFreshestDiskPrefs(void) {
    struct stat stStd, stJb;
    bool hasStd = (stat(CL_PREFS_PATH, &stStd) == 0);
    bool hasJb  = (stat(CL_PREFS_JB_PATH, &stJb) == 0);
    const char *primary = NULL;
    const char *secondary = NULL;
    if (hasStd && hasJb) {
        if (stJb.st_mtime > stStd.st_mtime) {
            primary = CL_PREFS_JB_PATH;
            secondary = CL_PREFS_PATH;
        } else {
            primary = CL_PREFS_PATH;
            secondary = CL_PREFS_JB_PATH;
        }
    } else if (hasStd) {
        primary = CL_PREFS_PATH;
    } else if (hasJb) {
        primary = CL_PREFS_JB_PATH;
    }
    NSMutableDictionary *merged = [NSMutableDictionary dictionary];
    if (secondary) {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:@(secondary)];
        if ([d isKindOfClass:[NSDictionary class]]) [merged addEntriesFromDictionary:d];
    }
    if (primary) {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:@(primary)];
        if ([d isKindOfClass:[NSDictionary class]]) [merged addEntriesFromDictionary:d];
    }
    return merged.count > 0 ? merged : nil;
}

static inline id CLCopyMobilePrefValue(CFStringRef key, NSDictionary *diskDict) {
    // Prefer on-disk plist written by Settings/PreferenceLoader or chargelimitctl first,
    // because cross-user CFPreferences from root can occasionally lag or return stale cache.
    if (diskDict) {
        id v = diskDict[(__bridge NSString *)key];
        if (v) return v;
    }
    CFPropertyListRef val = CFPreferencesCopyValue(key, CL_DOMAIN, CL_MOBILE_USER, kCFPreferencesAnyHost);
    if (val) return (__bridge_transfer id)val;
    val = CFPreferencesCopyAppValue(key, CL_DOMAIN);
    if (val) return (__bridge_transfer id)val;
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
    NSDictionary *diskDict = CLLoadFreshestDiskPrefs();

    id enabledObj = CLCopyMobilePrefValue(CFSTR("Enabled"), diskDict);
    if ([enabledObj respondsToSelector:@selector(boolValue)]) {
        cfg.enabled = [enabledObj boolValue];
    }
    id limitObj = CLCopyMobilePrefValue(CFSTR("LimitPercent"), diskDict);
    if ([limitObj respondsToSelector:@selector(intValue)]) {
        cfg.limit_percent = [limitObj intValue];
    }
    id hystObj = CLCopyMobilePrefValue(CFSTR("Hysteresis"), diskDict);
    if ([hystObj respondsToSelector:@selector(intValue)]) {
        cfg.hysteresis = [hystObj intValue];
    }
    id methodObj = CLCopyMobilePrefValue(CFSTR("Method"), diskDict);
    if ([methodObj isKindOfClass:[NSNumber class]]) {
        cfg.method = (CLControlMethod)[methodObj intValue];
    } else if ([methodObj isKindOfClass:[NSString class]]) {
        NSString *m = [(NSString *)methodObj lowercaseString];
        if ([m isEqualToString:@"predictive"] || [m isEqualToString:@"1"]) cfg.method = CL_METHOD_PREDICTIVE;
        else if ([m isEqualToString:@"ischarging"] || [m isEqualToString:@"2"]) cfg.method = CL_METHOD_ISCHARGING;
        else if ([m isEqualToString:@"inflow"] || [m isEqualToString:@"3"]) cfg.method = CL_METHOD_INFLOW;
        else cfg.method = CL_METHOD_AUTO;
    }
    return CLNormalizeConfig(cfg);
}

static inline BOOL CLSaveMobilePref(CFStringRef key, id value) {
    CFPreferencesSetValue(key, (__bridge CFPropertyListRef)value,
                          CL_DOMAIN, CL_MOBILE_USER, kCFPreferencesAnyHost);
    BOOL synced = CFPreferencesSynchronize(CL_DOMAIN, CL_MOBILE_USER, kCFPreferencesAnyHost) ? YES : NO;

    NSMutableDictionary *dict = [[NSDictionary dictionaryWithContentsOfFile:@CL_PREFS_PATH] mutableCopy]
                                ?: [NSMutableDictionary dictionary];
    dict[(__bridge NSString *)key] = value;
    BOOL wrote = [dict writeToFile:@CL_PREFS_PATH atomically:YES];
    if (wrote) chmod(CL_PREFS_PATH, 0644);
    return synced || wrote;
}

static inline const char *CLMethodName(CLControlMethod m) {
    switch (m) {
        case CL_METHOD_PREDICTIVE: return "PredictiveChargingInhibit(旁路)";
        case CL_METHOD_ISCHARGING: return "IsCharging(停充)";
        case CL_METHOD_INFLOW:     return "ExternalConnected(禁流/消闪电)";
        default:                   return "auto(旁路优先，必要时停充)";
    }
}

static inline const char *CLPowerFlowName(CLPowerFlowKind k) {
    switch (k) {
        case CL_FLOW_UNKNOWN:          return "等待电流读数";
        case CL_FLOW_ON_BATTERY:       return "电池供电(未插电)";
        case CL_FLOW_CHARGING:         return "充电中";
        case CL_FLOW_BYPASS:           return "已停充(旁路直供电)";
        case CL_FLOW_DISCHARGING_ON_AC:return "未充电(电池供电或外接状态待确认)";
    }
    return "未知";
}

#endif
