// Native PreferenceBundle for Tony WindowBoost 1.2.0 (pure two-level dyld4-safe Mach-O).
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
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
    [(UIViewController *)selfObj setTitle:@"Window Boost / 台前调度"];
}

static id WBSpecifiers(id selfObj, SEL _cmd) {
    (void)_cmd;
    Class psSpecCls = objc_getClass("PSSpecifier");
    if (!psSpecCls) return @[];

    BOOL legacy = WBIsLegacyNonMDevice(WBSettingsModel);
    NSMutableArray *list = [NSMutableArray array];

    id grp1 = [psSpecCls groupSpecifierWithName:@"Window Boost 1.2.0"];
    NSString *modelStr = @(WBSettingsModel);
    NSString *footer1 = legacy
        ? [NSString stringWithFormat:@"机型 %@（非 M 芯片）· 已启用安全台前调度解锁，100%% 保留苹果原版窗口层级、焦点切换与外观，不创建悬浮窗、不破坏窗口前后置顶切换。", modelStr]
        : [NSString stringWithFormat:@"机型 %@（M 系列原生支持台前调度）· 已移除所有干扰窗口层级/焦点的悬浮窗与网格篡改 Hook，100%% 保持苹果原版窗口前后切换体验。", modelStr];
    WBSpecSetProp(grp1, footer1, @"footerText");
    [list addObject:grp1];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"开启 Window Boost"
                                                 target:selfObj
                                                    set:sel_registerName("setEnabledVal:specifier:")
                                                    get:sel_registerName("readEnabledVal:")
                                                 detail:Nil cell:WBPSSwitchCell edit:Nil]];

    id grp2 = [psSpecCls groupSpecifierWithName:@"非 M 芯片台前调度解锁（如 A10X）"];
    WBSpecSetProp(grp2, @"修改解锁开关后手动重启 SpringBoard 生效。M2 iPad 原生已支持台前调度，默认关闭无需 Hook。", @"footerText");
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

    NSArray *copy = [list copy];
    objc_setAssociatedObject(selfObj, kWBSpecsKey, copy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    Ivar iv = class_getInstanceVariable(class_getSuperclass(object_getClass(selfObj)), "_specifiers");
    if (iv) object_setIvar(selfObj, iv, copy);
    return copy;
}

static id WBReadBool(NSString *k, BOOL def) { return WBReadPref(k, @(def)); }
static id WBReadEnabledVal(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WBReadBool(@"Enabled", YES); }
static void WBSetEnabledVal(id s, SEL c, id v, id sp) { (void)c;(void)sp; WBSavePref(@"Enabled", @([v boolValue])); [s reloadSpecifiers]; }
static id WBReadUnlockSMVal(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WBReadBool(@"UnlockStageManager", WBIsLegacyNonMDevice(WBSettingsModel)); }
static void WBSetUnlockSMVal(id s, SEL c, id v, id sp) { (void)c;(void)sp; WBSavePref(@"UnlockStageManager", @([v boolValue])); [s reloadSpecifiers]; }
static id WBReadUnlockExtVal(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WBReadBool(@"UnlockExternalDisplay", WBIsLegacyNonMDevice(WBSettingsModel)); }
static void WBSetUnlockExtVal(id s, SEL c, id v, id sp) { (void)c;(void)sp; WBSavePref(@"UnlockExternalDisplay", @([v boolValue])); [s reloadSpecifiers]; }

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
    class_addMethod(cls, sel_registerName("readUnlockSMVal:"), (IMP)WBReadUnlockSMVal, "@@:@");
    class_addMethod(cls, sel_registerName("setUnlockSMVal:specifier:"), (IMP)WBSetUnlockSMVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readUnlockExtVal:"), (IMP)WBReadUnlockExtVal, "@@:@");
    class_addMethod(cls, sel_registerName("setUnlockExtVal:specifier:"), (IMP)WBSetUnlockExtVal, "v@:@@");

    objc_registerClassPair(cls);
}
