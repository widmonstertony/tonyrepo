// Native PreferenceBundle for ThermalLightControl 3.9.4.
// Registers TLSettingsController : PSListController dynamically at load time so the bundle
// compiles as a pure two-level Mach-O with ZERO -undefined dynamic_lookup symbols (dyld4-safe
// on both iPadOS 16 arm64e and iPadOS 17 arm64).
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <notify.h>
#import "Release.h"
#import "TLTelemetry.h"
#define TP_SETTINGS 1
#import "Phone.m"

typedef NS_ENUM(NSInteger, TLPSCellType) {
    TLPSGroupCell      = 0,
    TLPSTitleValueCell = 4,
    TLPSSwitchCell     = 6,
    TLPSButtonCell     = 13,
};

@interface NSObject (TLPreferencesRuntime)
+ (id)groupSpecifierWithName:(NSString *)name;
+ (id)preferenceSpecifierNamed:(NSString *)name
                        target:(id)target
                           set:(SEL)setter
                           get:(SEL)getter
                        detail:(Class)detail
                          cell:(NSInteger)cellType
                          edit:(Class)edit;
- (void)setButtonAction:(SEL)action;
- (void)reloadSpecifiers;
@end

static inline void TLSpecSetProp(id spec, id val, NSString *key) {
    ((void (*)(id, SEL, id, id))objc_msgSend)(spec, sel_registerName("setProperty:forKey:"), val, key);
}

static const void *kTLSnapAssocKey = &kTLSnapAssocKey;
static const void *kTLSpecsAssocKey = &kTLSpecsAssocKey;

@interface TLSnapshotBox : NSObject {
@public
    TLLiveSnapshot snap;
}
@end

@implementation TLSnapshotBox
@end

static TLSnapshotBox *TLGetOrRefreshSnap(id selfObj, BOOL forceRefresh) {
    TLSnapshotBox *box = objc_getAssociatedObject(selfObj, kTLSnapAssocKey);
    if (!box || forceRefresh) {
        if (!box) {
            box = [TLSnapshotBox new];
            objc_setAssociatedObject(selfObj, kTLSnapAssocKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        TLCollectLiveSnapshot(&box->snap);
    }
    return box;
}

static void TLViewDidLoad(id selfObj, SEL _cmd) {
    struct objc_super sup = {
        .receiver = selfObj,
        .super_class = class_getSuperclass(object_getClass(selfObj)),
    };
    ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, _cmd);
    [(UIViewController *)selfObj setTitle:@"ThermalLightControl"];
}

static void TLViewWillAppear(id selfObj, SEL _cmd, BOOL animated) {
    struct objc_super sup = {
        .receiver = selfObj,
        .super_class = class_getSuperclass(object_getClass(selfObj)),
    };
    ((void (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&sup, _cmd, animated);
    TLGetOrRefreshSnap(selfObj, YES);
    [selfObj reloadSpecifiers];
}

static id TLSpecifiers(id selfObj, SEL _cmd) {
    (void)_cmd;
    TLSnapshotBox *box = TLGetOrRefreshSnap(selfObj, NO);
    const TLLiveSnapshot *s = &box->snap;

    Class psSpecCls = objc_getClass("PSSpecifier");
    if (!psSpecCls) return @[];

    NSMutableArray *list = [NSMutableArray array];

    BOOL phone = !strncmp(s->model,"iPhone",6);
    [list addObject:[psSpecCls groupSpecifierWithName:@"设备状态"]];
    [list addObject:[psSpecCls preferenceSpecifierNamed:@"系统温度状态" target:selfObj set:NULL get:sel_registerName("tpThermal:") detail:Nil cell:TLPSTitleValueCell edit:Nil]];
    [list addObject:[psSpecCls preferenceSpecifierNamed:@"电池温度" target:selfObj set:NULL get:sel_registerName("tpTemperature:") detail:Nil cell:TLPSTitleValueCell edit:Nil]];
    [list addObject:[psSpecCls preferenceSpecifierNamed:@"屏幕亮度" target:selfObj set:NULL get:sel_registerName("tpLevel:") detail:Nil cell:TLPSTitleValueCell edit:Nil]];

    // Group 1: Live Max Full-Blood Nit & Real-time Brightness
    id liveGroup = [psSpecCls groupSpecifierWithName:@"实时满血亮度 / Live Brightness"];
    NSString *liveFooter = [NSString stringWithFormat:
        @"机型 %s (%s) · 每次进入页面自动刷新，拉动亮度条后点下方「刷新实时亮度」可立即查看最新 nit。",
        s->model, s->build];
    if (phone && s->panel_max_nits>0) {
        liveFooter = [NSString stringWithFormat:@"面板驱动上限 %.1f nit，当前亮度 %.1f nit。点刷新可重新读取。",s->panel_max_nits,s->current_actual_nits];
    }
    TLSpecSetProp(liveGroup, liveFooter, @"footerText");
    [list addObject:liveGroup];

    [list addObject:[psSpecCls preferenceSpecifierNamed:(phone ? @"最高亮度（驱动上限）" : @"当前最高满血上限")
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readMaxFullNit:")
                                                 detail:Nil cell:TLPSTitleValueCell edit:Nil]];

    if (!phone) [list addObject:[psSpecCls preferenceSpecifierNamed:@"面板 SDR / 峰值上限"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readPanelCeiling:")
                                                 detail:Nil cell:TLPSTitleValueCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"当前屏幕实测亮度"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readCurrentNit:")
                                                 detail:Nil cell:TLPSTitleValueCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"CoreBrightness 上限"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readCoreBrightnessCap:")
                                                 detail:Nil cell:TLPSTitleValueCell edit:Nil]];

    if (phone) {
        id group=[psSpecCls groupSpecifierWithName:@"温控亮度"];
        TLSpecSetProp(group, @"系统温度恢复正常后，尝试一次恢复升温前的亮度。熄屏或低电量模式会取消本次恢复。保留系统过热保护。", @"footerText");
        [list addObject:group];
        [list addObject:[psSpecCls preferenceSpecifierNamed:@"降温后恢复亮度" target:selfObj set:sel_registerName("tpWrite:specifier:") get:sel_registerName("tpRead:") detail:Nil cell:TLPSSwitchCell edit:Nil]];
    } else {
    // Group 2: Core Status & Counters
    id statusGroup = [psSpecCls groupSpecifierWithName:@"核心运行状态 / Core Status"];
    NSString *statusFooter = s->core_loaded
        ? [NSString stringWithFormat:
            @"拦截统计：DynSlider %llu · CLTM %llu · CPMS %llu · 软硬限流 %llu · CA %llu",
            (unsigned long long)s->count_dynslider,
            (unsigned long long)s->count_cltm,
            (unsigned long long)s->count_cpms,
            (unsigned long long)s->count_prop,
            (unsigned long long)s->count_ca]
        : @"核心尚未加载：安装或升级后请先保存虚拟机（如有），再在 Dopamine 中手动重启用户空间（Reboot Userspace）。";
    TLSpecSetProp(statusGroup, statusFooter, @"footerText");
    [list addObject:statusGroup];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"核心状态"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readCoreStatus:")
                                                 detail:Nil cell:TLPSTitleValueCell edit:Nil]];

    // Group 3: Controls
    id ctrlGroup = [psSpecCls groupSpecifierWithName:@"开关与操作 / Controls"];
    TLSpecSetProp(ctrlGroup, @"仅放开亮度上限，保留系统 CPU/GPU 温控降频与临界安全保护。开关修改即时生效，无需重启。", @"footerText");
    [list addObject:ctrlGroup];

    id enableSpec = [psSpecCls preferenceSpecifierNamed:@"阻止温控降亮度"
                                                 target:selfObj
                                                    set:sel_registerName("setEnabledValue:specifier:")
                                                    get:sel_registerName("readEnabledValue:")
                                                 detail:Nil cell:TLPSSwitchCell edit:Nil];
    TLSpecSetProp(enableSpec, @"com.tony.thermallight", @"defaults");
    TLSpecSetProp(enableSpec, @"Enabled", @"key");
    TLSpecSetProp(enableSpec, @YES, @"default");
    [list addObject:enableSpec];

    }

    id refreshBtn = [psSpecCls preferenceSpecifierNamed:@"刷新实时满血亮度"
                                                 target:selfObj set:NULL get:NULL
                                                 detail:Nil cell:TLPSButtonCell edit:Nil];
    [refreshBtn setButtonAction:sel_registerName("actionRefreshNow:")];
    [list addObject:refreshBtn];

    id resetBtn = [psSpecCls preferenceSpecifierNamed:@"立即重置亮度上限"
                                               target:selfObj set:NULL get:NULL
                                               detail:Nil cell:TLPSButtonCell edit:Nil];
    [resetBtn setButtonAction:sel_registerName("actionResetCaps:")];
    if (!phone) [list addObject:resetBtn];

    NSArray *copy = [list copy];
    objc_setAssociatedObject(selfObj, kTLSpecsAssocKey, copy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    Ivar iv = class_getInstanceVariable(class_getSuperclass(object_getClass(selfObj)), "_specifiers");
    if (iv) {
        object_setIvar(selfObj, iv, copy);
    }
    return copy;
}

static id TLReadMaxFullNit(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    const TLLiveSnapshot *s = &TLGetOrRefreshSnap(selfObj, NO)->snap;
    if (s->full_blood_max_nits > 0.0) {
        return [NSString stringWithFormat:@"%.1f nit", s->full_blood_max_nits];
    }
    return !strncmp(s->model,"iPhone",6) ? @"无读数" : @"待核心加载";
}

static id TLReadPanelCeiling(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    const TLLiveSnapshot *s = &TLGetOrRefreshSnap(selfObj, NO)->snap;
    if (s->core_loaded && s->core_sdr_max_nits > 0.0f) {
        if (s->core_hdr_max_nits > s->core_sdr_max_nits + 1.0f) {
            return [NSString stringWithFormat:@"%.0f / %.0f nit",
                    s->core_sdr_max_nits, s->core_hdr_max_nits];
        }
        return [NSString stringWithFormat:@"%.0f nit", s->core_sdr_max_nits];
    }
    if (s->has_primary_bl_cap) {
        return [NSString stringWithFormat:@"%.0f nit (驱动)", s->primary_bl_cap_nits];
    }
    return @"-";
}

static id TLReadCurrentNit(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    const TLLiveSnapshot *s = &TLGetOrRefreshSnap(selfObj, NO)->snap;
    if (s->current_actual_nits <= 0) return @"无读数";
    if (s->has_cb) {
        return [NSString stringWithFormat:@"%.1f nit (%.0f%%)",
                s->current_actual_nits, s->cb_brightness * 100.0];
    }
    return [NSString stringWithFormat:@"%.1f nit", s->current_actual_nits];
}

static id TLReadCoreBrightnessCap(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    const TLLiveSnapshot *s = &TLGetOrRefreshSnap(selfObj, NO)->snap;
    if (!s->has_cb) return @"不可读";
    if (s->cb_nits_cap > 0.0 || s->cb_dyn_slider_cap > 0.0) {
        return [NSString stringWithFormat:@"Cap %.1f / Dyn %.1f",
                s->cb_nits_cap, s->cb_dyn_slider_cap];
    }
    return @"系统未报告限制";
}

static id TLReadCoreStatus(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    const TLLiveSnapshot *s = &TLGetOrRefreshSnap(selfObj, NO)->snap;
    if (s->core_loaded) {
        int active = TLCountActiveHooks(s->hooks_mask);
        return [NSString stringWithFormat:@"已加载 %s (%d/7 链路)", TL_VERSION, active];
    }
    return @"未加载（需重启用户空间）";
}

static id TLReadEnabledValue(id selfObj, SEL _cmd, id spec) {
    (void)selfObj; (void)_cmd; (void)spec;
    CFPreferencesAppSynchronize(TL_DOMAIN);
    CFPropertyListRef val = CFPreferencesCopyAppValue(CFSTR("Enabled"), TL_DOMAIN);
    if (!val) val = CFPreferencesCopyAppValue(CFSTR("Enabled"),CFSTR("com.codex.thermallight"));
    if (!val) return @YES;
    id obj = (__bridge_transfer id)val;
    if ([obj respondsToSelector:@selector(boolValue)]) {
        return @([obj boolValue]);
    }
    return @YES;
}

static void TLSetEnabledValue(id selfObj, SEL _cmd, id value, id spec) {
    (void)_cmd; (void)spec;
    BOOL enabled = [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : YES;
    CFPreferencesSetAppValue(CFSTR("Enabled"),
                             enabled ? kCFBooleanTrue : kCFBooleanFalse,
                             TL_DOMAIN);
    CFPreferencesAppSynchronize(TL_DOMAIN);
    notify_post(TL_PREFS);
    if (enabled) notify_post(TL_RESET);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 350 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        TLGetOrRefreshSnap(selfObj, YES);
        [selfObj reloadSpecifiers];
    });
}

static void TLActionRefreshNow(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    TLGetOrRefreshSnap(selfObj, YES);
    [selfObj reloadSpecifiers];
}

static void TLActionResetCaps(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    TLTriggerCapResetCommon();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        TLGetOrRefreshSnap(selfObj, YES);
        [selfObj reloadSpecifiers];
    });
}

__attribute__((constructor)) static void TLRegisterSettingsController(void) {
    if (objc_getClass("TLSettingsController")) return;
    char machine[64] = {0};
    size_t len = sizeof(machine);
    if (sysctlbyname("hw.machine",machine,&len,NULL,0)) return;
    if (strncmp(machine,"iPhone",6) && strncmp(machine,"iPad",4)) return;
    Class superCls = objc_getClass("PSListController");
    if (!superCls) {
        dlopen("/System/Library/PrivateFrameworks/Preferences.framework/Preferences", RTLD_NOW | RTLD_GLOBAL);
        superCls = objc_getClass("PSListController");
    }
    if (!superCls) return;
    Class cls = objc_allocateClassPair(superCls, "TLSettingsController", 0);
    if (!cls) return;

    class_addMethod(cls, @selector(viewDidLoad), (IMP)TLViewDidLoad, "v@:");
    class_addMethod(cls, @selector(viewWillAppear:), (IMP)TLViewWillAppear, "v@:B");
    class_addMethod(cls, sel_registerName("specifiers"), (IMP)TLSpecifiers, "@@:");
    class_addMethod(cls, sel_registerName("readMaxFullNit:"), (IMP)TLReadMaxFullNit, "@@:@");
    class_addMethod(cls, sel_registerName("readPanelCeiling:"), (IMP)TLReadPanelCeiling, "@@:@");
    class_addMethod(cls, sel_registerName("readCurrentNit:"), (IMP)TLReadCurrentNit, "@@:@");
    class_addMethod(cls, sel_registerName("readCoreBrightnessCap:"), (IMP)TLReadCoreBrightnessCap, "@@:@");
    class_addMethod(cls, sel_registerName("readCoreStatus:"), (IMP)TLReadCoreStatus, "@@:@");
    class_addMethod(cls, sel_registerName("readEnabledValue:"), (IMP)TLReadEnabledValue, "@@:@");
    class_addMethod(cls, sel_registerName("setEnabledValue:specifier:"), (IMP)TLSetEnabledValue, "v@:@@");
    class_addMethod(cls, sel_registerName("actionRefreshNow:"), (IMP)TLActionRefreshNow, "v@:@");
    class_addMethod(cls, sel_registerName("actionResetCaps:"), (IMP)TLActionResetCaps, "v@:@");

    class_addMethod(cls,sel_registerName("tpThermal:"),(IMP)TPThermal,"@@:@");
    class_addMethod(cls,sel_registerName("tpTemperature:"),(IMP)TPTemperature,"@@:@");
    class_addMethod(cls,sel_registerName("tpLevel:"),(IMP)TPLevel,"@@:@");
    class_addMethod(cls,sel_registerName("tpRead:"),(IMP)TPRead,"@@:@");
    class_addMethod(cls,sel_registerName("tpWrite:specifier:"),(IMP)TPWrite,"v@:@@");
    objc_registerClassPair(cls);
}
