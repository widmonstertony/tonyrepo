#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <dlfcn.h>
#import <notify.h>
#import <stdatomic.h>
#import <string.h>
#import <sys/sysctl.h>
#import "Release.h"

@interface NSObject (TLReadOnlyClient)
- (id)copyPropertyForKey:(id)key;
- (BOOL)setProperty:(id)property forKey:(id)key;
@end

static uint64_t TLState(const char *name) {
    int token = -1;
    uint64_t value = 0;
    if (notify_register_check(name, &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &value);
        notify_cancel(token);
    }
    return value;
}

static BOOL TLHandshake(void) {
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
        dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    notify_cancel(token);
    return result == 0 && (TLState(TL_STATE) & TL_STATE_LOADED) != 0;
}

static int TLTriggerReset(void) {
    BOOL loaded = TLHandshake();
    notify_post(TL_RESET);
    if (dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness",
               RTLD_NOW | RTLD_LOCAL)) {
        id client = [[NSClassFromString(@"BrightnessSystemClient") alloc] init];
        if (client) {
            for (NSString *key in @[@"MaxBrightness", @"BrightnessWeakCap", @"BackLight_maxLI"]) {
                [client setProperty:@(100.0) forKey:key];
            }
            [client setProperty:@NO forKey:@"DynamicSliderEnable"];
        }
    }
    if (!loaded) {
        puts("已下发上限重置请求，但核心尚未确认加载（可能需要手动重启用户空间）。");
        return 5;
    }
    puts("已触发加载后上限重置（MaxBrightness / BrightnessWeakCap / DynSliderCap）。");
    return 0;
}

static int TLSetEnabled(BOOL enabled) {
    CFPreferencesSetAppValue(CFSTR("Enabled"),
                             enabled ? kCFBooleanTrue : kCFBooleanFalse,
                             TL_DOMAIN);
    if (!CFPreferencesAppSynchronize(TL_DOMAIN)) return 2;
    notify_post(TL_PREFS);
    if (enabled) {
        notify_post(TL_RESET);
        puts("开关已开启；已通知核心同步配置并重置当前亮度上限。");
    } else {
        puts("开关已关闭；后续温控与 CPMS 事件交还系统处理。");
    }
    return 0;
}

static float TLFloat(uint32_t bits) {
    float f;
    memcpy(&f, &bits, sizeof(f));
    return f;
}

static void TLPrintHooks(uint64_t mask) {
    printf("已激活链路 (0x%llx)：CLTM原生=%s BSI属性=%s DisplayMod=%s CA提交=%s CPMS=%s EDR/SBIM=%s BLControl=%s\n",
           (unsigned long long)mask,
           (mask & TL_HOOK_NATIVE_CLTM)   ? "OK" : "跳过(非20B82)",
           (mask & TL_HOOK_BSI_PROPS)     ? "OK" : "无",
           (mask & TL_HOOK_DISPLAY_MOD)   ? "OK" : "无",
           (mask & TL_HOOK_BRIGHTNESS_CA) ? "OK" : "无",
           (mask & TL_HOOK_CPMS_AGENT)    ? "OK" : "无",
           (mask & TL_HOOK_EDR_SBIM)      ? "OK" : "无",
           (mask & TL_HOOK_BLCONTROL)     ? "OK" : "无");
}

static void TLPrintServiceBrightness(const char *className) {
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &it) != KERN_SUCCESS)
        return;
    io_service_t service;
    while ((service = IOIteratorNext(it))) {
        CFTypeRef matched = IORegistryEntryCreateCFProperty(service, CFSTR("IONameMatched"), kCFAllocatorDefault, 0);
        NSString *label = (matched && [(__bridge id)matched isKindOfClass:[NSString class]])
            ? (__bridge NSString *)matched : @(className);
        for (NSString *key in @[@"IOMFBBrightnessLevel", @"BLNitsCap"]) {
            CFTypeRef v = IORegistryEntryCreateCFProperty(service, (__bridge CFStringRef)key, kCFAllocatorDefault, 0);
            if (v) {
                if (CFGetTypeID(v) == CFNumberGetTypeID()) {
                    long long raw = 0;
                    CFNumberGetValue((CFNumberRef)v, kCFNumberLongLongType, &raw);
                    printf("%s (%s) %s raw=%lld (%.2f nit)\n",
                           className, label.UTF8String, key.UTF8String, raw, (double)raw / 65536.0);
                } else {
                    printf("%s (%s) %s raw=%s\n",
                           className, label.UTF8String, key.UTF8String,
                           [[(__bridge id)v description] UTF8String] ?: "不可读");
                }
                CFRelease(v);
            }
        }
        if (matched) CFRelease(matched);
        IOObjectRelease(service);
    }
    IOObjectRelease(it);
}

static void TLPrintReports(void) {
    if (dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness",
               RTLD_NOW | RTLD_LOCAL)) {
        id client = [[NSClassFromString(@"BrightnessSystemClient") alloc] init];
        id value = [client copyPropertyForKey:@"DisplayBrightness"];
        if ([value isKindOfClass:[NSDictionary class]]) {
            NSDictionary *d = (NSDictionary *)value;
            printf("DisplayBrightness: Brightness=%.3f Nits=%.1f DynSliderCap=%.1f NitsCap=%.1f NitsPhysical=%.1f NitsSDR=%.1f\n",
                   [d[@"Brightness"] doubleValue],
                   [d[@"Nits"] doubleValue],
                   [d[@"DynSliderCap"] doubleValue],
                   [d[@"NitsCap"] doubleValue],
                   [d[@"NitsPhysical"] doubleValue],
                   [d[@"NitsSDR"] doubleValue]);
        } else {
            printf("DisplayBrightness：%s\n", [[value description] UTF8String] ?: "无法读取");
        }
    }
    TLPrintServiceBrightness("AppleCLCD2");
    TLPrintServiceBrightness("AppleCLCD");
    TLPrintServiceBrightness("AppleARMBacklight");
}

int main(int argc, char **argv) {
    @autoreleasepool {
        const char *mode = argc > 1 ? argv[1] : "status";
        if (!strcmp(mode, "on")) return TLSetEnabled(YES);
        if (!strcmp(mode, "off")) return TLSetEnabled(NO);
        if (!strcmp(mode, "reset") || !strcmp(mode, "repair")) return TLTriggerReset();
        if (!strcmp(mode, "hookcheck") || !strcmp(mode, "ping"))
            return TLHandshake() ? 0 : 5;
        if (strcmp(mode, "status") && strcmp(mode, "check")) {
            fputs("用法：thermallightctl status|check|on|off|reset|hookcheck|ping\n", stderr);
            return 64;
        }
        char model[64] = "unknown", build[32] = "unknown";
        size_t mlen = sizeof(model), blen = sizeof(build);
        sysctlbyname("hw.machine", model, &mlen, NULL, 0);
        sysctlbyname("kern.osversion", build, &blen, NULL, 0);

        BOOL loaded = TLHandshake();
        uint64_t state = TLState(TL_STATE);
        uint64_t hooks = TLState(TL_HOOKS);
        printf("ThermalLightControl %s (%s / %s)：核心%s\n",
               TL_VERSION, model, build, loaded ? "已加载" : "未确认加载");
        if (loaded) {
            printf("开关=%s 显示=%s 温控=%s 启动重置=%s\n",
                   (state & TL_STATE_ENABLED)  ? "开" : "关",
                   (state & TL_STATE_DISPLAY)  ? "亮屏" : "息屏/未知",
                   (state & TL_STATE_CRITICAL) ? "临界或未知" : "正常/非临界",
                   (state & TL_STATE_RESET_OK) ? "已完成" : "未触发");
            TLPrintHooks(hooks);
            uint64_t sample = TLState(TL_SAMPLE);
            printf("拦截计数：CLTM原生=%llu 软硬属性(MaxBrightness/WeakCap)=%llu DynSlider/Restrictions=%llu CPMS=%llu CA提交=%llu\n",
                   (unsigned long long)TLState(TL_COUNT_CLTM),
                   (unsigned long long)TLState(TL_COUNT_PROP),
                   (unsigned long long)TLState(TL_COUNT_DYNSLIDER),
                   (unsigned long long)TLState(TL_COUNT_CPMS),
                   (unsigned long long)TLState(TL_COUNT_CA));
            if (TLState(TL_COUNT_CLTM) > 0) {
                printf("最近 CLTM 原生入口：%.3f -> %.3f nit\n",
                       TLFloat((uint32_t)(sample >> 32)), TLFloat((uint32_t)sample));
            }
        }
        TLPrintReports();
        return loaded ? 0 : 5;
    }
}
