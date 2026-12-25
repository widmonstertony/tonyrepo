// Native PreferenceBundle for Tony ProTools 1.0.0 (pure two-level dyld4-safe Mach-O).
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <math.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <sys/stat.h>
#import "ProToolsPolicy.h"
#import "Release.h"

typedef NS_ENUM(NSInteger, PTPSCellType) {
    PTPSGroupCell      = 0,
    PTPSTitleValueCell = 4,
    PTPSSliderCell     = 5,
    PTPSSwitchCell     = 6,
    PTPSSegmentCell    = 9,
};

@interface NSObject (PTPreferencesRuntime)
+ (id)groupSpecifierWithName:(NSString *)name;
+ (id)preferenceSpecifierNamed:(NSString *)name
                        target:(id)target
                           set:(SEL)setter
                           get:(SEL)getter
                        detail:(Class)detail
                          cell:(NSInteger)cellType
                          edit:(Class)edit;
- (void)setValues:(NSArray *)values titles:(NSArray *)titles;
- (void)reloadSpecifiers;
@end

static inline void PTSpecSetProp(id spec, id val, NSString *key) {
    ((void (*)(id, SEL, id, id))objc_msgSend)(spec, sel_registerName("setProperty:forKey:"), val, key);
}

static const void *kPTSpecsKey = &kPTSpecsKey;

static id PTReadPref(NSString *k, id def) {
    CFPreferencesAppSynchronize(PT_DOMAIN);
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:@PT_PREFS_PATH];
    if ([d isKindOfClass:[NSDictionary class]] && d[k]) return d[k];
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)k, PT_DOMAIN);
    return v ? (__bridge_transfer id)v : def;
}

static void PTSavePref(NSString *k, id val) {
    CFPreferencesSetAppValue((__bridge CFStringRef)k, (__bridge CFPropertyListRef)val, PT_DOMAIN);
    CFPreferencesAppSynchronize(PT_DOMAIN);
    NSMutableDictionary *d = [[NSDictionary dictionaryWithContentsOfFile:@PT_PREFS_PATH] mutableCopy]
                             ?: [NSMutableDictionary dictionary];
    d[k] = val;
    if ([d writeToFile:@PT_PREFS_PATH atomically:YES]) chmod(PT_PREFS_PATH, 0644);
    notify_post(PT_PREFS_CHANGED);
}

static void PTViewDidLoad(id selfObj, SEL _cmd) {
    struct objc_super sup = { selfObj, class_getSuperclass(object_getClass(selfObj)) };
    ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, _cmd);
    [(UIViewController *)selfObj setTitle:@"Pro Tools / 效率增强"];
}

static id PTSpecifiers(id selfObj, SEL _cmd) {
    (void)_cmd;
    Class psSpecCls = objc_getClass("PSSpecifier");
    if (!psSpecCls) return @[];
    NSMutableArray *list = [NSMutableArray array];

    id g1 = [psSpecCls groupSpecifierWithName:@"iPadOS 26/27 效率工具箱 / Pro Tools"];
    PTSpecSetProp(g1, @"整合后台任务保活（网盘/Filza/Sileo/终端切后台不断线）、ProMotion 60/120Hz 刷新率策略、麦克风输入源锁定与动画加速，全程自动避开 VirtualMac。", @"footerText");
    [list addObject:g1];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"开启 Pro Tools 总开关"
                                                 target:selfObj
                                                    set:sel_registerName("setEnabledVal:specifier:")
                                                    get:sel_registerName("readEnabledVal:")
                                                 detail:Nil cell:PTPSSwitchCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"后台任务保活（iPadOS 26/27）"
                                                 target:selfObj
                                                    set:sel_registerName("setBgVal:specifier:")
                                                    get:sel_registerName("readBgVal:")
                                                 detail:Nil cell:PTPSSwitchCell edit:Nil]];

    id g2 = [psSpecCls groupSpecifierWithName:@"ProMotion 刷新率策略 / Refresh Rate"];
    PTSpecSetProp(g2, @"可单独给 B 站/YouTube/优酷等视频 App 锁定 60Hz 省电降温，同时保持系统或其他应用 120Hz 丝滑。", @"footerText");
    [list addObject:g2];

    id fpsSpec = [psSpecCls preferenceSpecifierNamed:@"全局刷新率策略"
                                              target:selfObj
                                                 set:sel_registerName("setFpsVal:specifier:")
                                                 get:sel_registerName("readFpsVal:")
                                              detail:Nil cell:PTPSSegmentCell edit:Nil];
    [fpsSpec setValues:@[@(0), @(1), @(2)] titles:@[@"自动", @"省电 60Hz", @"满血 120Hz"]];
    [list addObject:fpsSpec];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"视频 App 自动锁 60Hz 省电"
                                                 target:selfObj
                                                    set:sel_registerName("setVid60Val:specifier:")
                                                    get:sel_registerName("readVid60Val:")
                                                 detail:Nil cell:PTPSSwitchCell edit:Nil]];

    id g3 = [psSpecCls groupSpecifierWithName:@"音频输入源锁定（iPadOS 26/27 Audio Picker）"];
    PTSpecSetProp(g3, @"插拔 USB 扩展坞或蓝牙设备时锁定首选麦克风，防止系统自动抢麦。", @"footerText");
    [list addObject:g3];

    id micSpec = [psSpecCls preferenceSpecifierNamed:@"首选麦克风"
                                              target:selfObj
                                                 set:sel_registerName("setMicVal:specifier:")
                                                 get:sel_registerName("readMicVal:")
                                              detail:Nil cell:PTPSSegmentCell edit:Nil];
    [micSpec setValues:@[@(0), @(1), @(2), @(3)] titles:@[@"自动", @"内置麦", @"蓝牙/耳机", @"USB"]];
    [list addObject:micSpec];

    id g4 = [psSpecCls groupSpecifierWithName:@"iPadOS 27 过渡动画加速 / Transition Speed"];
    PTSpecSetProp(g4, @"仅加速系统界面与普通 App 过渡动画（自动跳过游戏、视频播放与 VirtualMac）。", @"footerText");
    [list addObject:g4];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"当前界面动画速度"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readAnimText:")
                                                 detail:Nil cell:PTPSTitleValueCell edit:Nil]];

    id animSlider = [psSpecCls preferenceSpecifierNamed:@"动画速度"
                                                 target:selfObj
                                                    set:sel_registerName("setAnimVal:specifier:")
                                                    get:sel_registerName("readAnimVal:")
                                                 detail:Nil cell:PTPSSliderCell edit:Nil];
    PTSpecSetProp(animSlider, @(1.0), @"min");
    PTSpecSetProp(animSlider, @(1.6), @"max");
    PTSpecSetProp(animSlider, @NO, @"isContinuous");
    [list addObject:animSlider];

    NSArray *copy = [list copy];
    objc_setAssociatedObject(selfObj, kPTSpecsKey, copy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    Ivar iv = class_getInstanceVariable(class_getSuperclass(object_getClass(selfObj)), "_specifiers");
    if (iv) object_setIvar(selfObj, iv, copy);
    return copy;
}

static id PTReadEn(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return PTReadPref(@"Enabled", @YES); }
static void PTSetEn(id s, SEL c, id v, id sp) { (void)c;(void)sp; PTSavePref(@"Enabled", @([v boolValue])); [s reloadSpecifiers]; }
static id PTReadBg(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return PTReadPref(@"BgKeepAlive", @YES); }
static void PTSetBg(id s, SEL c, id v, id sp) { (void)c;(void)sp; PTSavePref(@"BgKeepAlive", @([v boolValue])); [s reloadSpecifiers]; }
static id PTReadFps(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return PTReadPref(@"FPSMode", @(0)); }
static void PTSetFps(id s, SEL c, id v, id sp) { (void)c;(void)sp; PTSavePref(@"FPSMode", @([v intValue])); [s reloadSpecifiers]; }
static id PTReadVid(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return PTReadPref(@"VideoApps60Hz", @YES); }
static void PTSetVid(id s, SEL c, id v, id sp) { (void)c;(void)sp; PTSavePref(@"VideoApps60Hz", @([v boolValue])); [s reloadSpecifiers]; }
static id PTReadMic(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return PTReadPref(@"MicMode", @(0)); }
static void PTSetMic(id s, SEL c, id v, id sp) { (void)c;(void)sp; PTSavePref(@"MicMode", @([v intValue])); [s reloadSpecifiers]; }
static id PTReadAnim(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return PTReadPref(@"AnimSpeed", @(1.25)); }
static void PTSetAnim(id s, SEL c, id v, id sp) {
    (void)c;(void)sp;
    double d = round([v doubleValue] * 20.0) / 20.0;
    if (d < 1.0) d = 1.0;
    if (d > 1.6) d = 1.6;
    PTSavePref(@"AnimSpeed", @(d));
    [s reloadSpecifiers];
}
static id PTReadAnimText(id s, SEL c, id sp) {
    (void)s;(void)c;(void)sp;
    return [NSString stringWithFormat:@"%.2fx", [PTReadPref(@"AnimSpeed", @(1.25)) doubleValue]];
}

__attribute__((constructor)) static void PTRegisterSettingsController(void) {
    if (objc_getClass("PTSettingsController")) return;
    Class superCls = objc_getClass("PSListController");
    if (!superCls) {
        dlopen("/System/Library/PrivateFrameworks/Preferences.framework/Preferences", RTLD_NOW | RTLD_GLOBAL);
        superCls = objc_getClass("PSListController");
    }
    if (!superCls) return;
    Class cls = objc_allocateClassPair(superCls, "PTSettingsController", 0);
    if (!cls) return;

    class_addMethod(cls, @selector(viewDidLoad), (IMP)PTViewDidLoad, "v@:");
    class_addMethod(cls, sel_registerName("specifiers"), (IMP)PTSpecifiers, "@@:");
    class_addMethod(cls, sel_registerName("readEnabledVal:"), (IMP)PTReadEn, "@@:@");
    class_addMethod(cls, sel_registerName("setEnabledVal:specifier:"), (IMP)PTSetEn, "v@:@@");
    class_addMethod(cls, sel_registerName("readBgVal:"), (IMP)PTReadBg, "@@:@");
    class_addMethod(cls, sel_registerName("setBgVal:specifier:"), (IMP)PTSetBg, "v@:@@");
    class_addMethod(cls, sel_registerName("readFpsVal:"), (IMP)PTReadFps, "@@:@");
    class_addMethod(cls, sel_registerName("setFpsVal:specifier:"), (IMP)PTSetFps, "v@:@@");
    class_addMethod(cls, sel_registerName("readVid60Val:"), (IMP)PTReadVid, "@@:@");
    class_addMethod(cls, sel_registerName("setVid60Val:specifier:"), (IMP)PTSetVid, "v@:@@");
    class_addMethod(cls, sel_registerName("readMicVal:"), (IMP)PTReadMic, "@@:@");
    class_addMethod(cls, sel_registerName("setMicVal:specifier:"), (IMP)PTSetMic, "v@:@@");
    class_addMethod(cls, sel_registerName("readAnimVal:"), (IMP)PTReadAnim, "@@:@");
    class_addMethod(cls, sel_registerName("setAnimVal:specifier:"), (IMP)PTSetAnim, "v@:@@");
    class_addMethod(cls, sel_registerName("readAnimText:"), (IMP)PTReadAnimText, "@@:@");

    objc_registerClassPair(cls);
}
