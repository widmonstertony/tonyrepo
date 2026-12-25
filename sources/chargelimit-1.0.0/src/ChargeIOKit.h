// Shared IOKit battery/charger reader, writer, and mobile-user preference loader
// for both M2 (AppleSmartBattery / AppleSMC) and A10X (IOPMPowerSource / AppleARMPMUCharger).
#ifndef CL_CHARGE_IOKIT_H
#define CL_CHARGE_IOKIT_H

#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <dlfcn.h>
#import <dispatch/dispatch.h>
#import <string.h>
#import "ChargePolicy.h"
#import "Release.h"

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

static inline io_service_t CLOpenBatteryService(char *matchedClass, size_t classLen, bool *isSmartOut) {
    if (matchedClass && classLen > 0) matchedClass[0] = '\0';
    if (isSmartOut) *isSmartOut = false;

    io_service_t serv = IOServiceGetMatchingService(kIOMainPortDefault,
                                                    IOServiceMatching("AppleSmartBattery"));
    bool smart = (serv != IO_OBJECT_NULL);
    if (!smart) {
        serv = IOServiceGetMatchingService(kIOMainPortDefault,
                                           IOServiceMatching("IOPMPowerSource"));
    }
    if (serv != IO_OBJECT_NULL) {
        io_name_t cls = {0};
        if (IOObjectGetClass(serv, cls) == KERN_SUCCESS && matchedClass && classLen > 0) {
            strlcpy(matchedClass, cls, classLen);
        }
        if (isSmartOut) *isSmartOut = smart;
    }
    return serv;
}

static inline bool CLReadBatterySnapshot(io_service_t serv, CLBatterySnapshot *out) {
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
        // IOKit sometimes stores signed 64-bit values as unsigned wrap in CFNumber.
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
    out->adapter_present = out->external_connected || out->external_charge_capable || adapterFromDetails;
    return true;
}

static inline kern_return_t CLWriteInhibit(io_service_t serv, CLControlMethod method) {
    if (serv == IO_OBJECT_NULL) return KERN_INVALID_ARGUMENT;
    NSDictionary *props = nil;
    if (method == CL_METHOD_ISCHARGING) {
        props = @{
            @"IsCharging": @NO,
            @"PredictiveChargingInhibit": @NO,
        };
    } else {
        props = @{
            @"IsCharging": @YES,
            @"PredictiveChargingInhibit": @YES,
        };
    }
    return CLSetEntryCFProperties(serv, (__bridge CFDictionaryRef)props);
}

static inline kern_return_t CLResetCharging(io_service_t serv) {
    if (serv == IO_OBJECT_NULL) return KERN_INVALID_ARGUMENT;
    NSDictionary *props = @{
        @"IsCharging": @YES,
        @"PredictiveChargingInhibit": @NO,
        @"ExternalConnected": @YES,
    };
    return CLSetEntryCFProperties(serv, (__bridge CFDictionaryRef)props);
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
        default: return "auto";
    }
}

static inline const char *CLPowerFlowName(CLPowerFlowKind k) {
    switch (k) {
        case CL_FLOW_ON_BATTERY: return "电池供电(未插电)";
        case CL_FLOW_CHARGING: return "充电中";
        case CL_FLOW_BYPASS: return "已停充(旁路直供电)";
        case CL_FLOW_DISCHARGING_ON_AC: return "已停充(外接但电池轻放电)";
    }
    return "未知";
}

#endif
