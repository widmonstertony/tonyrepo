// Native PreferenceBundle for Tony MacPointer 1.0.0 (pure two-level dyld4-safe Mach-O).
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <math.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <sys/stat.h>
#import "Release.h"

typedef NS_ENUM(NSInteger, MPPSCellType) {
    MPPSGroupCell      = 0,
    MPPSTitleValueCell = 4,
    MPPSSliderCell     = 5,
    MPPSSwitchCell     = 6,
    MPPSSegmentCell    = 9,
};

@interface NSObject (MPPreferencesRuntime)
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

static inline void MPSpecSetProp(id spec, id val, NSString *key) {
    ((void (*)(id, SEL, id, id))objc_msgSend)(spec, sel_registerName("setProperty:forKey:"), val, key);
}

static const void *kMPSpecsKey = &kMPSpecsKey;

static id MPReadPref(NSString *key, id fallback) {
    CFPreferencesAppSynchronize(MP_DOMAIN);
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:@MP_PREFS_PATH];
    if ([d isKindOfClass:[NSDictionary class]] && d[key]) return d[key];
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, MP_DOMAIN);
    if (v) return (__bridge_transfer id)v;
    return fallback;
}

static void MPSavePref(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, MP_DOMAIN);
    CFPreferencesAppSynchronize(MP_DOMAIN);
    NSMutableDictionary *d = [[NSDictionary dictionaryWithContentsOfFile:@MP_PREFS_PATH] mutableCopy]
                             ?: [NSMutableDictionary dictionary];
    d[key] = value;
    if ([d writeToFile:@MP_PREFS_PATH atomically:YES]) {
        chmod(MP_PREFS_PATH, 0644);
    }
    notify_post(MP_PREFS_CHANGED);
}

static void MPViewDidLoad(id selfObj, SEL _cmd) {
    struct objc_super sup = { selfObj, class_getSuperclass(object_getClass(selfObj)) };
    ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, _cmd);
    [(UIViewController *)selfObj setTitle:@"Mac Pointer / 箭头指针"];
}

static id MPSpecifiers(id selfObj, SEL _cmd) {
    (void)_cmd;
    Class psSpecCls = objc_getClass("PSSpecifier");
    if (!psSpecCls) return @[];

    NSMutableArray *list = [NSMutableArray array];

    id grp = [psSpecCls groupSpecifierWithName:@"iPadOS 26 风格箭头指针 / Mac Arrow Pointer"];
    MPSpecSetProp(grp,
        @"仅注入系统 pointeruid 指针服务（绝不注入 SpringBoard / VirtualMac）。将空白处圆点替换为精准箭尖对齐的 macOS 风格箭头，同时 100% 保留原生文本 I-Beam、按钮磁吸与自动隐藏。修改后即时生效；若鼠标早已连接，断开重连或轻晃唤醒即可。",
        @"footerText");
    [list addObject:grp];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"开启 Mac 箭头指针"
                                                 target:selfObj
                                                    set:sel_registerName("setEnabledVal:specifier:")
                                                    get:sel_registerName("readEnabledVal:")
                                                 detail:Nil cell:MPPSSwitchCell edit:Nil]];

    id styleSpec = [psSpecCls preferenceSpecifierNamed:@"指针配色"
                                                target:selfObj
                                                   set:sel_registerName("setStyleVal:specifier:")
                                                   get:sel_registerName("readStyleVal:")
                                                detail:Nil cell:MPPSSegmentCell edit:Nil];
    [styleSpec setValues:@[@(0), @(1)] titles:@[@"黑底白边 (Mac默认)", @"白底黑边"]];
    [list addObject:styleSpec];
    id rotation = [psSpecCls preferenceSpecifierNamed:@"箭头方向"
        target:selfObj set:sel_registerName("setRotation:specifier:")
        get:sel_registerName("readRotation:") detail:Nil cell:MPPSSegmentCell edit:Nil];
    [rotation setValues:@[@0,@1,@2,@3,@4] titles:@[@"自动",@"原始",@"右转",@"左转",@"倒转"]];
    [list addObject:rotation];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"当前箭头缩放"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readScaleText:")
                                                 detail:Nil cell:MPPSTitleValueCell edit:Nil]];

    id scaleSlider = [psSpecCls preferenceSpecifierNamed:@"箭头大小"
                                                  target:selfObj
                                                     set:sel_registerName("setScaleVal:specifier:")
                                                     get:sel_registerName("readScaleVal:")
                                                  detail:Nil cell:MPPSSliderCell edit:Nil];
    MPSpecSetProp(scaleSlider, @(0.8), @"min");
    MPSpecSetProp(scaleSlider, @(1.6), @"max");
    MPSpecSetProp(scaleSlider, @NO, @"isContinuous");
    [list addObject:scaleSlider];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"隐藏箭头阴影"
                                                 target:selfObj
                                                    set:sel_registerName("setShadowVal:specifier:")
                                                    get:sel_registerName("readShadowVal:")
                                                 detail:Nil cell:MPPSSwitchCell edit:Nil]];

    NSArray *copy = [list copy];
    objc_setAssociatedObject(selfObj, kMPSpecsKey, copy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    Ivar iv = class_getInstanceVariable(class_getSuperclass(object_getClass(selfObj)), "_specifiers");
    if (iv) object_setIvar(selfObj, iv, copy);
    return copy;
}

static id MPReadEnabledVal(id s, SEL _c, id sp) { (void)s; (void)_c; (void)sp; return MPReadPref(@"Enabled", @YES); }
static void MPSetEnabledVal(id s, SEL _c, id v, id sp) { (void)_c; (void)sp; MPSavePref(@"Enabled", @([v boolValue])); [s reloadSpecifiers]; }

static id MPReadRotation(id s, SEL c, id sp) {
    (void)s; (void)c; (void)sp; return MPReadPref(@"ArrowRotation", @0);
}
static void MPSetRotation(id s, SEL c, id v, id sp) {
    (void)c; (void)sp; MPSavePref(@"ArrowRotation", @([v intValue])); [s reloadSpecifiers];
}

static id MPReadStyleVal(id s, SEL _c, id sp) { (void)s; (void)_c; (void)sp; return MPReadPref(@"Style", @(0)); }
static void MPSetStyleVal(id s, SEL _c, id v, id sp) { (void)_c; (void)sp; MPSavePref(@"Style", @([v intValue])); [s reloadSpecifiers]; }

static id MPReadScaleVal(id s, SEL _c, id sp) { (void)s; (void)_c; (void)sp; return MPReadPref(@"Scale", @(1.05)); }
static void MPSetScaleVal(id s, SEL _c, id v, id sp) {
    (void)_c; (void)sp;
    double d = round([v doubleValue] * 20.0) / 20.0;
    if (d < 0.8) d = 0.8;
    if (d > 1.6) d = 1.6;
    MPSavePref(@"Scale", @(d));
    [s reloadSpecifiers];
}
static id MPReadScaleText(id s, SEL _c, id sp) {
    (void)s; (void)_c; (void)sp;
    double d = [MPReadPref(@"Scale", @(1.05)) doubleValue];
    return [NSString stringWithFormat:@"%.2fx", d];
}

static id MPReadShadowVal(id s, SEL _c, id sp) { (void)s; (void)_c; (void)sp; return MPReadPref(@"HideShadow", @NO); }
static void MPSetShadowVal(id s, SEL _c, id v, id sp) { (void)_c; (void)sp; MPSavePref(@"HideShadow", @([v boolValue])); [s reloadSpecifiers]; }

__attribute__((constructor)) static void MPRegisterSettingsController(void) {
    if (objc_getClass("MPSettingsController")) return;
    Class superCls = objc_getClass("PSListController");
    if (!superCls) {
        dlopen("/System/Library/PrivateFrameworks/Preferences.framework/Preferences", RTLD_NOW | RTLD_GLOBAL);
        superCls = objc_getClass("PSListController");
    }
    if (!superCls) return;
    Class cls = objc_allocateClassPair(superCls, "MPSettingsController", 0);
    if (!cls) return;

    class_addMethod(cls, @selector(viewDidLoad), (IMP)MPViewDidLoad, "v@:");
    class_addMethod(cls, sel_registerName("specifiers"), (IMP)MPSpecifiers, "@@:");
    class_addMethod(cls, sel_registerName("readEnabledVal:"), (IMP)MPReadEnabledVal, "@@:@");
    class_addMethod(cls, sel_registerName("setEnabledVal:specifier:"), (IMP)MPSetEnabledVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readStyleVal:"), (IMP)MPReadStyleVal, "@@:@");
    class_addMethod(cls, sel_registerName("setStyleVal:specifier:"), (IMP)MPSetStyleVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readScaleVal:"), (IMP)MPReadScaleVal, "@@:@");
    class_addMethod(cls, sel_registerName("setScaleVal:specifier:"), (IMP)MPSetScaleVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readScaleText:"), (IMP)MPReadScaleText, "@@:@");
    class_addMethod(cls, sel_registerName("readShadowVal:"), (IMP)MPReadShadowVal, "@@:@");
    class_addMethod(cls, sel_registerName("setShadowVal:specifier:"), (IMP)MPSetShadowVal, "v@:@@");

    class_addMethod(cls, sel_registerName("readRotation:"), (IMP)MPReadRotation, "@@:@");
    class_addMethod(cls, sel_registerName("setRotation:specifier:"), (IMP)MPSetRotation, "v@:@@");
    objc_registerClassPair(cls);
}
