// Native PreferenceBundle for Tony WindowBoost 1.0.0 (pure two-level dyld4-safe Mach-O).
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <math.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import "Release.h"
#import "WindowBoostPolicy.h"

typedef NS_ENUM(NSInteger, WBPSCellType) {
    WBPSGroupCell      = 0,
    WBPSTitleValueCell = 4,
    WBPSSliderCell     = 5,
    WBPSSwitchCell     = 6,
};

@interface NSObject (WBPreferencesRuntime)
+ (id)groupSpecifierWithName:(NSString *)name;
+ (id)preferenceSpecifierNamed:(NSString *)name
                        target:(id)target
                           set:(SEL)setter
                           get:(SEL)getter
                        detail:(Class)detail
                          cell:(NSInteger)cellType
                          edit:(Class)edit;
- (void)reloadSpecifiers;
@end

static inline void WBSpecSetProp(id spec, id val, NSString *key) {
    ((void (*)(id, SEL, id, id))objc_msgSend)(spec, sel_registerName("setProperty:forKey:"), val, key);
}

static const void *kWBSpecsKey = &kWBSpecsKey;
static char WBSettingsModel[64] = "unknown";

static id WBReadPref(NSString *key, id fallback) {
    CFPreferencesAppSynchronize(WB_DOMAIN);
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:@WB_PREFS_PATH];
    if ([d isKindOfClass:[NSDictionary class]] && d[key]) return d[key];
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, WB_DOMAIN);
    if (v) return (__bridge_transfer id)v;
    return fallback;
}

static void WBSavePref(NSString *key, id val) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)val, WB_DOMAIN);
    CFPreferencesAppSynchronize(WB_DOMAIN);
    NSMutableDictionary *d = [[NSDictionary dictionaryWithContentsOfFile:@WB_PREFS_PATH] mutableCopy]
                             ?: [NSMutableDictionary dictionary];
    d[key] = val;
    if ([d writeToFile:@WB_PREFS_PATH atomically:YES]) {
        chmod(WB_PREFS_PATH, 0644);
    }
    notify_post(WB_PREFS_CHANGED);
}

static void WBViewDidLoad(id selfObj, SEL _cmd) {
    struct objc_super sup = { selfObj, class_getSuperclass(object_getClass(selfObj)) };
    ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, _cmd);
    [(UIViewController *)selfObj setTitle:@"Window Boost / 窗口与菜单栏"];
}

static id WBSpecifiers(id selfObj, SEL _cmd) {
    (void)_cmd;
    Class psSpecCls = objc_getClass("PSSpecifier");
    if (!psSpecCls) return @[];

    BOOL legacy = WBIsLegacyNonMDevice(WBSettingsModel);
    NSMutableArray *list = [NSMutableArray array];

    id grp1 = [psSpecCls groupSpecifierWithName:@"iPadOS 26/27 桌面窗口与菜单栏 / Window Boost"];
    NSString *footer1 = [NSString stringWithFormat:
        @"机型 %s · 整合非 M 芯片台前调度解锁（替代 EnableStageManager）、iPadOS 27 常驻顶部菜单栏（显示当前焦点 App + 快捷入口）、突破 4 窗口限制与半屏/自由缩放网格。顶部菜单栏即时生效；窗口上限与调度解锁需手动重启 SpringBoard 后生效（M2 宿主请先保存 VirtualMac）。",
        WBSettingsModel];
    WBSpecSetProp(grp1, footer1, @"footerText");
    [list addObject:grp1];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"开启 Window Boost"
                                                 target:selfObj
                                                    set:sel_registerName("setEnabledVal:specifier:")
                                                    get:sel_registerName("readEnabledVal:")
                                                 detail:Nil cell:WBPSSwitchCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"常驻顶部菜单栏（iPadOS 27）"
                                                 target:selfObj
                                                    set:sel_registerName("setMenuBarVal:specifier:")
                                                    get:sel_registerName("readMenuBarVal:")
                                                 detail:Nil cell:WBPSSwitchCell edit:Nil]];

    id grp2 = [psSpecCls groupSpecifierWithName:@"台前调度与多窗口 / Stage Manager & Windows"];
    WBSpecSetProp(grp2,
        legacy ? @"已检测到老款非 M 芯片 iPad（如 A10X），默认开启台前调度解锁并设安全并发上限 6 个窗口。"
               : @"已检测到 M 系列 iPad，默认放开窗口上限至 8 个并自动保护 VirtualMac。",
        @"footerText");
    [list addObject:grp2];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"解锁非 M 芯片台前调度"
                                                 target:selfObj
                                                    set:sel_registerName("setUnlockSMVal:specifier:")
                                                    get:sel_registerName("readUnlockSMVal:")
                                                 detail:Nil cell:WBPSSwitchCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"解锁外接屏扩展调度"
                                                 target:selfObj
                                                    set:sel_registerName("setUnlockExtVal:specifier:")
                                                    get:sel_registerName("readUnlockExtVal:")
                                                 detail:Nil cell:WBPSSwitchCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"当前同屏最大窗口数"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readMaxWinText:")
                                                 detail:Nil cell:WBPSTitleValueCell edit:Nil]];

    id winSlider = [psSpecCls preferenceSpecifierNamed:@"最大窗口数"
                                                target:selfObj
                                                   set:sel_registerName("setMaxWinVal:specifier:")
                                                   get:sel_registerName("readMaxWinVal:")
                                                detail:Nil cell:WBPSSliderCell edit:Nil];
    WBSpecSetProp(winSlider, @(4.0), @"min");
    WBSpecSetProp(winSlider, @(12.0), @"max");
    WBSpecSetProp(winSlider, @NO, @"isContinuous");
    [list addObject:winSlider];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"精细缩放网格（半屏/自由缩放）"
                                                 target:selfObj
                                                    set:sel_registerName("setFreeGridVal:specifier:")
                                                    get:sel_registerName("readFreeGridVal:")
                                                 detail:Nil cell:WBPSSwitchCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"VirtualMac 自动避让保护"
                                                 target:selfObj
                                                    set:sel_registerName("setProtectVMVal:specifier:")
                                                    get:sel_registerName("readProtectVMVal:")
                                                 detail:Nil cell:WBPSSwitchCell edit:Nil]];

    NSArray *copy = [list copy];
    objc_setAssociatedObject(selfObj, kWBSpecsKey, copy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    Ivar iv = class_getInstanceVariable(class_getSuperclass(object_getClass(selfObj)), "_specifiers");
    if (iv) object_setIvar(selfObj, iv, copy);
    return copy;
}

static id WBReadBool(NSString *k, BOOL def) { return WBReadPref(k, @(def)); }
static id WBReadEnabledVal(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WBReadBool(@"Enabled", YES); }
static void WBSetEnabledVal(id s, SEL c, id v, id sp) { (void)c;(void)sp; WBSavePref(@"Enabled", @([v boolValue])); [s reloadSpecifiers]; }
static id WBReadMenuBarVal(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WBReadBool(@"AlwaysOnMenuBar", YES); }
static void WBSetMenuBarVal(id s, SEL c, id v, id sp) { (void)c;(void)sp; WBSavePref(@"AlwaysOnMenuBar", @([v boolValue])); [s reloadSpecifiers]; }
static id WBReadUnlockSMVal(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WBReadBool(@"UnlockStageManager", WBIsLegacyNonMDevice(WBSettingsModel)); }
static void WBSetUnlockSMVal(id s, SEL c, id v, id sp) { (void)c;(void)sp; WBSavePref(@"UnlockStageManager", @([v boolValue])); [s reloadSpecifiers]; }
static id WBReadUnlockExtVal(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WBReadBool(@"UnlockExternalDisplay", WBIsLegacyNonMDevice(WBSettingsModel)); }
static void WBSetUnlockExtVal(id s, SEL c, id v, id sp) { (void)c;(void)sp; WBSavePref(@"UnlockExternalDisplay", @([v boolValue])); [s reloadSpecifiers]; }
static id WBReadFreeGridVal(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WBReadBool(@"FreeResizeGrid", YES); }
static void WBSetFreeGridVal(id s, SEL c, id v, id sp) { (void)c;(void)sp; WBSavePref(@"FreeResizeGrid", @([v boolValue])); [s reloadSpecifiers]; }
static id WBReadProtectVMVal(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WBReadBool(@"ProtectVirtualMac", YES); }
static void WBSetProtectVMVal(id s, SEL c, id v, id sp) { (void)c;(void)sp; WBSavePref(@"ProtectVirtualMac", @([v boolValue])); [s reloadSpecifiers]; }

static id WBReadMaxWinVal(id s, SEL c, id sp) {
    (void)s;(void)c;(void)sp;
    int def = WBIsLegacyNonMDevice(WBSettingsModel) ? 6 : 8;
    return WBReadPref(@"MaxWindows", @(def));
}
static void WBSetMaxWinVal(id s, SEL c, id v, id sp) {
    (void)c;(void)sp;
    int n = (int)lround([v doubleValue]);
    if (n < 4) n = 4;
    if (n > 12) n = 12;
    WBSavePref(@"MaxWindows", @(n));
    [s reloadSpecifiers];
}
static id WBReadMaxWinText(id s, SEL c, id sp) {
    (void)s;(void)c;(void)sp;
    int n = [WBReadMaxWinVal(s, c, sp) intValue];
    return [NSString stringWithFormat:@"%d 个窗口", n];
}

__attribute__((constructor)) static void WBRegisterSettingsController(void) {
    size_t len = sizeof(WBSettingsModel);
    sysctlbyname("hw.machine", WBSettingsModel, &len, NULL, 0);
    if (objc_getClass("WBSettingsController")) return;
    Class superCls = objc_getClass("PSListController");
    if (!superCls) {
        dlopen("/System/Library/PrivateFrameworks/Preferences.framework/Preferences", RTLD_NOW | RTLD_GLOBAL);
        superCls = objc_getClass("PSListController");
    }
    if (!superCls) return;
    Class cls = objc_allocateClassPair(superCls, "WBSettingsController", 0);
    if (!cls) return;

    class_addMethod(cls, @selector(viewDidLoad), (IMP)WBViewDidLoad, "v@:");
    class_addMethod(cls, sel_registerName("specifiers"), (IMP)WBSpecifiers, "@@:");
    class_addMethod(cls, sel_registerName("readEnabledVal:"), (IMP)WBReadEnabledVal, "@@:@");
    class_addMethod(cls, sel_registerName("setEnabledVal:specifier:"), (IMP)WBSetEnabledVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readMenuBarVal:"), (IMP)WBReadMenuBarVal, "@@:@");
    class_addMethod(cls, sel_registerName("setMenuBarVal:specifier:"), (IMP)WBSetMenuBarVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readUnlockSMVal:"), (IMP)WBReadUnlockSMVal, "@@:@");
    class_addMethod(cls, sel_registerName("setUnlockSMVal:specifier:"), (IMP)WBSetUnlockSMVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readUnlockExtVal:"), (IMP)WBReadUnlockExtVal, "@@:@");
    class_addMethod(cls, sel_registerName("setUnlockExtVal:specifier:"), (IMP)WBSetUnlockExtVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readFreeGridVal:"), (IMP)WBReadFreeGridVal, "@@:@");
    class_addMethod(cls, sel_registerName("setFreeGridVal:specifier:"), (IMP)WBSetFreeGridVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readProtectVMVal:"), (IMP)WBReadProtectVMVal, "@@:@");
    class_addMethod(cls, sel_registerName("setProtectVMVal:specifier:"), (IMP)WBSetProtectVMVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readMaxWinVal:"), (IMP)WBReadMaxWinVal, "@@:@");
    class_addMethod(cls, sel_registerName("setMaxWinVal:specifier:"), (IMP)WBSetMaxWinVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readMaxWinText:"), (IMP)WBReadMaxWinText, "@@:@");

    objc_registerClassPair(cls);
}
