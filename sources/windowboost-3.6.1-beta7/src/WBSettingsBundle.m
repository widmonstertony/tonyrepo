// Native PreferenceBundle for Tony WindowBoost 2.0.0 (pure two-level dyld4-safe Mach-O).
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import "WBPreferenceRead.h"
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
    return WBPrefValue(WBPrefsSnapshot(),key) ?: fallback;
}

static void WBSavePref(NSString *key, id val) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)val, WB_DOMAIN);
    CFPreferencesAppSynchronize(WB_DOMAIN);
    NSMutableDictionary *d = [WBPrefsSnapshot() mutableCopy] ?: [NSMutableDictionary dictionary];
    d[key] = val;
    if ([d writeToFile:@WB_PREFS_PATH atomically:YES]) {
        chmod(WB_PREFS_PATH, 0644);
        unlink(WB_PREFS_JB_PATH);
    }
    notify_post(WB_PREFS_CHANGED);
}

static void WBViewDidLoad(id selfObj, SEL _cmd) {
    struct objc_super sup = { selfObj, class_getSuperclass(object_getClass(selfObj)) };
    ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, _cmd);
    [(UIViewController *)selfObj setTitle:@"Window Boost / 窗口管理"];
}

static id WBSpecifiers(id selfObj, SEL _cmd) {
    (void)_cmd;
    Class psSpecCls = objc_getClass("PSSpecifier");
    if (!psSpecCls) return @[];

    NSMutableArray *list = [NSMutableArray array];

    id grp1 = [psSpecCls groupSpecifierWithName:@"Window Boost " @WB_VERSION];
    NSString *modelStr = @(WBSettingsModel);
    NSString *footer1 = [NSString stringWithFormat:
        @"机型 %@ · 轻点窗口顶边显示三色按钮，长按按钮可打开应用菜单栏、查看该应用的窗口、排列窗口、撤销排列或在当前组置顶。选择「自由窗口」后可拖动顶边任意放置，不需要先打开台前调度。把程序坞里的 App 拖到屏幕侧边中间的箭头即可新建侧拉，拖到已有侧拉的顶部或收起后的箭头可替换。点侧拉三色按钮可选「适配窄窗」或「与当前应用并排」，拖动中间分隔条同时调整两侧，轻点分隔条恢复。拖动顶边换侧或滑出收起，点边缘箭头拉回。全屏时按钮移到顶部中央。窗口模式下可以从四角拉伸，仅右下角显示手柄。自由拉伸按屏幕像素对齐，为可见的 Dock 预留空间。开启自由重排后，原本只有固定尺寸的第三方 App 也可随窗口调整布局。若某个 App 显示异常，可关闭此项后重新打开 App。",
        modelStr];
    BOOL phone=[modelStr hasPrefix:@"iPhone"];
    if (phone) footer1=@"轻点应用顶部中央，选择小窗或半屏。拖动标题栏移动窗口，拖动斜箭头自由缩放。双击标题栏还原。固定位置可避免误拖。固定布局的应用可选等比显示，支持重排的应用可在菜单里切换。进入侧拉后轻点确认，再切换应用。拖动顶边换侧，下角缩放。";
    WBSpecSetProp(grp1, footer1, @"footerText");
    [list addObject:grp1];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"开启 Window Boost"
                                                 target:selfObj
                                                    set:sel_registerName("setEnabledVal:specifier:")
                                                    get:sel_registerName("readEnabledVal:")
                                                 detail:Nil cell:WBPSSwitchCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:(phone?@"显示窗口按钮":@"红黄绿窗口按钮")
                                                 target:selfObj
                                                    set:sel_registerName("setTrafficVal:specifier:")
                                                    get:sel_registerName("readTrafficVal:")
                                                 detail:Nil cell:WBPSSwitchCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"自动隐藏窗口按钮" target:selfObj
        set:sel_registerName("setHide:specifier:") get:sel_registerName("readHide:")
        detail:Nil cell:WBPSSwitchCell edit:Nil]];
    if (!phone) {
    [list addObject:[psSpecCls preferenceSpecifierNamed:@"自由缩放与 Dock 避让"
                                                 target:selfObj
                                                    set:sel_registerName("setFreeGridVal:specifier:")
                                                    get:sel_registerName("readFreeGridVal:")
                                                 detail:Nil cell:WBPSSwitchCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"固定尺寸 App 自由重排（实验）"
                                                 target:selfObj
                                                    set:sel_registerName("setAdaptiveVal:specifier:")
                                                    get:sel_registerName("readAdaptiveVal:")
                                                 detail:Nil cell:WBPSSwitchCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"始终保留左侧缩略图栏（宽窗口不自动隐藏）"
                                                 target:selfObj
                                                    set:sel_registerName("setStripVal:specifier:")
                                                    get:sel_registerName("readStripVal:")
                                                 detail:Nil cell:WBPSSwitchCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"从四角调整窗口大小"
                    target:selfObj set:sel_registerName("setCorners:specifier:")
                    get:sel_registerName("readCorners:") detail:Nil cell:WBPSSwitchCell edit:Nil]];
    id grp2 = [psSpecCls groupSpecifierWithName:@"非 M 芯片台前调度解锁（A10X 等）"];
    WBSpecSetProp(grp2, @"修改设置后手动重启 SpringBoard 生效。M2 iPad 原生已支持台前调度，默认关闭无需 Hook。", @"footerText");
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

    }
    NSArray *copy = [list copy];
    objc_setAssociatedObject(selfObj, kWBSpecsKey, copy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    Ivar iv = class_getInstanceVariable(class_getSuperclass(object_getClass(selfObj)), "_specifiers");
    if (iv) object_setIvar(selfObj, iv, copy);
    return copy;
}

static id WBReadBool(NSString *k, BOOL def) { return WBReadPref(k, @(def)); }
static id WBReadCorners(__unused id s,__unused SEL c,__unused id sp) { return WBReadBool(@"FourCorners", YES); }
static void WBSetCorners(id s,__unused SEL c,id v,__unused id sp) { WBSavePref(@"FourCorners",@([v boolValue]));[s reloadSpecifiers]; }
static id WBReadEnabledVal(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WBReadBool(@"Enabled", YES); }
static void WBSetEnabledVal(id s, SEL c, id v, id sp) { (void)c;(void)sp; WBSavePref(@"Enabled", @([v boolValue])); [s reloadSpecifiers]; }
static id WBReadFreeGridVal(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WBReadBool(@"FreeResizeGrid", YES); }
static id WBReadAdaptiveVal(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WBReadPref(@"AdaptiveResize", WBReadBool(@"NarrowPortrait", YES)); }
static void WBSetFreeGridVal(id s, SEL c, id v, id sp) { (void)c;(void)sp; WBSavePref(@"FreeResizeGrid", @([v boolValue])); [s reloadSpecifiers]; }
static void WBSetAdaptiveVal(id s, SEL c, id v, id sp) { (void)c;(void)sp; WBSavePref(@"AdaptiveResize", @([v boolValue])); [s reloadSpecifiers]; }
static id WBReadHide(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WBReadBool(@"AutoHideControls", YES); }
static void WBSetHide(id s, SEL c, id v, id sp) { (void)c;(void)sp; WBSavePref(@"AutoHideControls", @([v boolValue])); [s reloadSpecifiers]; }
static id WBReadTrafficVal(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WBReadBool(@"LiquidGlassControls", YES); }
static void WBSetTrafficVal(id s, SEL c, id v, id sp) { (void)c;(void)sp; WBSavePref(@"LiquidGlassControls", @([v boolValue])); [s reloadSpecifiers]; }
static id WBReadStripVal(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WBReadBool(@"KeepLeftStrip", YES); }
static void WBSetStripVal(id s, SEL c, id v, id sp) { (void)c;(void)sp; WBSavePref(@"KeepLeftStrip", @([v boolValue])); [s reloadSpecifiers]; }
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
    class_addMethod(cls, sel_registerName("readFreeGridVal:"), (IMP)WBReadFreeGridVal, "@@:@");
    class_addMethod(cls, sel_registerName("readAdaptiveVal:"), (IMP)WBReadAdaptiveVal, "@@:@");
    class_addMethod(cls, sel_registerName("setFreeGridVal:specifier:"), (IMP)WBSetFreeGridVal, "v@:@@");
    class_addMethod(cls, sel_registerName("setAdaptiveVal:specifier:"), (IMP)WBSetAdaptiveVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readHide:"), (IMP)WBReadHide, "@@:@");
    class_addMethod(cls, sel_registerName("setHide:specifier:"), (IMP)WBSetHide, "v@:@@");
    class_addMethod(cls, sel_registerName("readTrafficVal:"), (IMP)WBReadTrafficVal, "@@:@");
    class_addMethod(cls, sel_registerName("setTrafficVal:specifier:"), (IMP)WBSetTrafficVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readStripVal:"), (IMP)WBReadStripVal, "@@:@");
    class_addMethod(cls, sel_registerName("setStripVal:specifier:"), (IMP)WBSetStripVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readUnlockSMVal:"), (IMP)WBReadUnlockSMVal, "@@:@");
    class_addMethod(cls, sel_registerName("setUnlockSMVal:specifier:"), (IMP)WBSetUnlockSMVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readUnlockExtVal:"), (IMP)WBReadUnlockExtVal, "@@:@");
    class_addMethod(cls, sel_registerName("setUnlockExtVal:specifier:"), (IMP)WBSetUnlockExtVal, "v@:@@");

    class_addMethod(cls, sel_registerName("readCorners:"), (IMP)WBReadCorners, "@@:@");
    class_addMethod(cls, sel_registerName("setCorners:specifier:"), (IMP)WBSetCorners, "v@:@@");
    objc_registerClassPair(cls);
}
