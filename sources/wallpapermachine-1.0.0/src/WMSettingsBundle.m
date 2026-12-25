// Native PreferenceBundle for Tony WallpaperMachine 1.0.0 (pure two-level dyld4-safe Mach-O).
// Scans /var/mobile/Media/WallpaperMachine/ live (same Workshop folder format as Mac WallpaperMachine)
// and allows 1-tap wallpaper switching with zero respring.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <sys/stat.h>
#import "Release.h"
#import "WMPkgParser.h"

typedef NS_ENUM(NSInteger, WMPSCellType) {
    WMPSGroupCell      = 0,
    WMPSTitleValueCell = 4,
    WMPSSwitchCell     = 6,
    WMPSSegmentCell    = 9,
    WMPSButtonCell     = 13,
};

@interface NSObject (WMPreferencesRuntime)
+ (id)groupSpecifierWithName:(NSString *)name;
+ (id)preferenceSpecifierNamed:(NSString *)name
                        target:(id)target
                           set:(SEL)setter
                           get:(SEL)getter
                        detail:(Class)detail
                          cell:(NSInteger)cellType
                          edit:(Class)edit;
- (void)setButtonAction:(SEL)action;
- (void)setValues:(NSArray *)values titles:(NSArray *)titles;
- (void)reloadSpecifiers;
@end

static inline void WMSpecSetProp(id spec, id val, NSString *key) {
    ((void (*)(id, SEL, id, id))objc_msgSend)(spec, sel_registerName("setProperty:forKey:"), val, key);
}

static const void *kWMSpecsKey = &kWMSpecsKey;

static id WMReadPref(NSString *k, id def) {
    CFPreferencesAppSynchronize(WM_DOMAIN);
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:@WM_PREFS_PATH];
    if ([d isKindOfClass:[NSDictionary class]] && d[k]) return d[k];
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)k, WM_DOMAIN);
    return v ? (__bridge_transfer id)v : def;
}

static void WMSavePref(NSString *k, id val) {
    CFPreferencesSetAppValue((__bridge CFStringRef)k, (__bridge CFPropertyListRef)val, WM_DOMAIN);
    CFPreferencesAppSynchronize(WM_DOMAIN);
    NSMutableDictionary *d = [[NSDictionary dictionaryWithContentsOfFile:@WM_PREFS_PATH] mutableCopy]
                             ?: [NSMutableDictionary dictionary];
    d[k] = val;
    if ([d writeToFile:@WM_PREFS_PATH atomically:YES]) chmod(WM_PREFS_PATH, 0644);
    notify_post(WM_PREFS_CHANGED);
}

static NSArray<NSDictionary *> *WMScanLibraryItems(void) {
    NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *entries = [[fm contentsOfDirectoryAtPath:@WM_LIBRARY_DIR error:nil]
                                    sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    for (NSString *name in entries) {
        if ([name hasPrefix:@"."]) continue;
        NSString *full = [@WM_LIBRARY_DIR stringByAppendingPathComponent:name];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:full isDirectory:&isDir]) continue;

        NSString *title = name;
        WMProjectType kind = WM_TYPE_UNKNOWN;
        if (isDir) {
            NSData *pd = [NSData dataWithContentsOfFile:[full stringByAppendingPathComponent:@"project.json"]];
            if (pd) {
                NSDictionary *proj = [NSJSONSerialization JSONObjectWithData:pd options:0 error:nil];
                if ([proj isKindOfClass:[NSDictionary class]]) {
                    if ([proj[@"title"] isKindOfClass:[NSString class]] && [(NSString *)proj[@"title"] length] > 0) {
                        title = proj[@"title"];
                    }
                    NSString *ts = [proj[@"type"] isKindOfClass:[NSString class]] ? proj[@"type"] : nil;
                    NSString *fl = [proj[@"file"] isKindOfClass:[NSString class]] ? proj[@"file"] : nil;
                    kind = WMClassifyProjectType(ts.UTF8String, fl.UTF8String);
                }
            }
            if (kind == WM_TYPE_UNKNOWN) {
                for (NSString *f in [fm contentsOfDirectoryAtPath:full error:nil]) {
                    WMProjectType t = WMClassifyProjectType(NULL, f.UTF8String);
                    if (t != WM_TYPE_UNKNOWN) { kind = t; break; }
                }
            }
        } else {
            kind = WMClassifyProjectType(NULL, name.UTF8String);
        }
        if (kind == WM_TYPE_UNKNOWN) continue;
        [result addObject:@{ @"item": name, @"title": title, @"badge": @(WMTypeBadge(kind)) }];
    }
    return result;
}

static void WMViewDidLoad(id selfObj, SEL _cmd) {
    struct objc_super sup = { selfObj, class_getSuperclass(object_getClass(selfObj)) };
    ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, _cmd);
    [(UIViewController *)selfObj setTitle:@"WallpaperMachine / 动态壁纸"];
}

static void WMViewWillAppear(id selfObj, SEL _cmd, BOOL animated) {
    struct objc_super sup = { selfObj, class_getSuperclass(object_getClass(selfObj)) };
    ((void (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&sup, _cmd, animated);
    [selfObj reloadSpecifiers];
}

static id WMSpecifiers(id selfObj, SEL _cmd) {
    (void)_cmd;
    Class psSpecCls = objc_getClass("PSSpecifier");
    if (!psSpecCls) return @[];
    NSMutableArray *list = [NSMutableArray array];

    NSString *selected = WMReadPref(@"SelectedWallpaper", @WM_DEFAULT_WALLPAPER);
    NSArray<NSDictionary *> *items = WMScanLibraryItems();

    id g1 = [psSpecCls groupSpecifierWithName:@"WallpaperMachine iOS · 兼容 Mac 创意工坊"];
    WMSpecSetProp(g1,
        @"把 Mac 版 WallpaperMachine 或 Steam 创意工坊壁纸文件夹（含 project.json 的视频/网页/场景包）或单个 .mp4/.mov/.html 文件放入「/var/mobile/Media/WallpaperMachine/」，点下方列表即可免重启实时切换！支持与 Stella 下雪共存。",
        @"footerText");
    [list addObject:g1];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"开启 WallpaperMachine"
                                                 target:selfObj
                                                    set:sel_registerName("setEnabledVal:specifier:")
                                                    get:sel_registerName("readEnabledVal:")
                                                 detail:Nil cell:WMPSSwitchCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"主屏幕动态壁纸"
                                                 target:selfObj
                                                    set:sel_registerName("setHomeVal:specifier:")
                                                    get:sel_registerName("readHomeVal:")
                                                 detail:Nil cell:WMPSSwitchCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"锁屏动态壁纸"
                                                 target:selfObj
                                                    set:sel_registerName("setLockVal:specifier:")
                                                    get:sel_registerName("readLockVal:")
                                                 detail:Nil cell:WMPSSwitchCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"静音播放"
                                                 target:selfObj
                                                    set:sel_registerName("setMutedVal:specifier:")
                                                    get:sel_registerName("readMutedVal:")
                                                 detail:Nil cell:WMPSSwitchCell edit:Nil]];

    id fillSpec = [psSpecCls preferenceSpecifierNamed:@"画面填充"
                                               target:selfObj
                                                  set:sel_registerName("setFillVal:specifier:")
                                                  get:sel_registerName("readFillVal:")
                                               detail:Nil cell:WMPSSegmentCell edit:Nil];
    [fillSpec setValues:@[@(0), @(1)] titles:@[@"满屏铺满", @"完整适应"]];
    [list addObject:fillSpec];

    id g2 = [psSpecCls groupSpecifierWithName:@"省电与自动暂停 / Auto-Pause"];
    WMSpecSetProp(g2, @"打开任意 App、VirtualMac 或游戏模式激活时自动暂停渲染，锁屏熄屏 0 耗电。", @"footerText");
    [list addObject:g2];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"打开 App / 游戏时自动暂停"
                                                 target:selfObj
                                                    set:sel_registerName("setPauseAppVal:specifier:")
                                                    get:sel_registerName("readPauseAppVal:")
                                                 detail:Nil cell:WMPSSwitchCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"低电量模式自动暂停"
                                                 target:selfObj
                                                    set:sel_registerName("setPauseLpmVal:specifier:")
                                                    get:sel_registerName("readPauseLpmVal:")
                                                 detail:Nil cell:WMPSSwitchCell edit:Nil]];

    NSString *libHeader = [NSString stringWithFormat:@"壁纸库（已发现 %lu 个）", (unsigned long)items.count];
    id g3 = [psSpecCls groupSpecifierWithName:libHeader];
    WMSpecSetProp(g3, @"壁纸目录：/var/mobile/Media/WallpaperMachine/（用 Filza 或隔空投送导入后点刷新）。", @"footerText");
    [list addObject:g3];

    for (NSDictionary *entry in items) {
        NSString *itemName = entry[@"item"];
        BOOL isCur = [selected isEqualToString:itemName];
        NSString *label = [NSString stringWithFormat:@"%@[%@] %@",
                           isCur ? @"✓ " : @"", entry[@"badge"], entry[@"title"]];
        id btn = [psSpecCls preferenceSpecifierNamed:label
                                              target:selfObj set:NULL get:NULL
                                              detail:Nil cell:WMPSButtonCell edit:Nil];
        WMSpecSetProp(btn, itemName, @"wmItemName");
        [btn setButtonAction:sel_registerName("actionSelectWallpaper:")];
        [list addObject:btn];
    }

    id refBtn = [psSpecCls preferenceSpecifierNamed:@"刷新壁纸目录"
                                             target:selfObj set:NULL get:NULL
                                             detail:Nil cell:WMPSButtonCell edit:Nil];
    [refBtn setButtonAction:sel_registerName("actionRefreshLib:")];
    [list addObject:refBtn];

    NSArray *copy = [list copy];
    objc_setAssociatedObject(selfObj, kWMSpecsKey, copy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    Ivar iv = class_getInstanceVariable(class_getSuperclass(object_getClass(selfObj)), "_specifiers");
    if (iv) object_setIvar(selfObj, iv, copy);
    return copy;
}

static id WMReadEn(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WMReadPref(@"Enabled", @YES); }
static void WMSetEn(id s, SEL c, id v, id sp) { (void)c;(void)sp; WMSavePref(@"Enabled", @([v boolValue])); [s reloadSpecifiers]; }
static id WMReadHome(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WMReadPref(@"ShowHome", @YES); }
static void WMSetHome(id s, SEL c, id v, id sp) { (void)c;(void)sp; WMSavePref(@"ShowHome", @([v boolValue])); [s reloadSpecifiers]; }
static id WMReadLock(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WMReadPref(@"ShowLock", @YES); }
static void WMSetLock(id s, SEL c, id v, id sp) { (void)c;(void)sp; WMSavePref(@"ShowLock", @([v boolValue])); [s reloadSpecifiers]; }
static id WMReadMuted(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WMReadPref(@"Muted", @YES); }
static void WMSetMuted(id s, SEL c, id v, id sp) { (void)c;(void)sp; WMSavePref(@"Muted", @([v boolValue])); [s reloadSpecifiers]; }
static id WMReadFill(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WMReadPref(@"FillMode", @(0)); }
static void WMSetFill(id s, SEL c, id v, id sp) { (void)c;(void)sp; WMSavePref(@"FillMode", @([v intValue])); [s reloadSpecifiers]; }
static id WMReadPauseApp(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WMReadPref(@"PauseOnApp", @YES); }
static void WMSetPauseApp(id s, SEL c, id v, id sp) { (void)c;(void)sp; WMSavePref(@"PauseOnApp", @([v boolValue])); [s reloadSpecifiers]; }
static id WMReadPauseLpm(id s, SEL c, id sp) { (void)s;(void)c;(void)sp; return WMReadPref(@"PauseOnLowPower", @YES); }
static void WMSetPauseLpm(id s, SEL c, id v, id sp) { (void)c;(void)sp; WMSavePref(@"PauseOnLowPower", @([v boolValue])); [s reloadSpecifiers]; }

static void WMActionSelect(id selfObj, SEL _cmd, id spec) {
    (void)_cmd;
    id item = ((id (*)(id, SEL, id))objc_msgSend)(spec, sel_registerName("propertyForKey:"), @"wmItemName");
    if ([item isKindOfClass:[NSString class]]) {
        WMSavePref(@"SelectedWallpaper", item);
        [selfObj reloadSpecifiers];
    }
}
static void WMActionRefresh(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    [selfObj reloadSpecifiers];
}

__attribute__((constructor)) static void WMRegisterSettingsController(void) {
    if (objc_getClass("WMSettingsController")) return;
    Class superCls = objc_getClass("PSListController");
    if (!superCls) {
        dlopen("/System/Library/PrivateFrameworks/Preferences.framework/Preferences", RTLD_NOW | RTLD_GLOBAL);
        superCls = objc_getClass("PSListController");
    }
    if (!superCls) return;
    Class cls = objc_allocateClassPair(superCls, "WMSettingsController", 0);
    if (!cls) return;

    class_addMethod(cls, @selector(viewDidLoad), (IMP)WMViewDidLoad, "v@:");
    class_addMethod(cls, @selector(viewWillAppear:), (IMP)WMViewWillAppear, "v@:B");
    class_addMethod(cls, sel_registerName("specifiers"), (IMP)WMSpecifiers, "@@:");
    class_addMethod(cls, sel_registerName("readEnabledVal:"), (IMP)WMReadEn, "@@:@");
    class_addMethod(cls, sel_registerName("setEnabledVal:specifier:"), (IMP)WMSetEn, "v@:@@");
    class_addMethod(cls, sel_registerName("readHomeVal:"), (IMP)WMReadHome, "@@:@");
    class_addMethod(cls, sel_registerName("setHomeVal:specifier:"), (IMP)WMSetHome, "v@:@@");
    class_addMethod(cls, sel_registerName("readLockVal:"), (IMP)WMReadLock, "@@:@");
    class_addMethod(cls, sel_registerName("setLockVal:specifier:"), (IMP)WMSetLock, "v@:@@");
    class_addMethod(cls, sel_registerName("readMutedVal:"), (IMP)WMReadMuted, "@@:@");
    class_addMethod(cls, sel_registerName("setMutedVal:specifier:"), (IMP)WMSetMuted, "v@:@@");
    class_addMethod(cls, sel_registerName("readFillVal:"), (IMP)WMReadFill, "@@:@");
    class_addMethod(cls, sel_registerName("setFillVal:specifier:"), (IMP)WMSetFill, "v@:@@");
    class_addMethod(cls, sel_registerName("readPauseAppVal:"), (IMP)WMReadPauseApp, "@@:@");
    class_addMethod(cls, sel_registerName("setPauseAppVal:specifier:"), (IMP)WMSetPauseApp, "v@:@@");
    class_addMethod(cls, sel_registerName("readPauseLpmVal:"), (IMP)WMReadPauseLpm, "@@:@");
    class_addMethod(cls, sel_registerName("setPauseLpmVal:specifier:"), (IMP)WMSetPauseLpm, "v@:@@");
    class_addMethod(cls, sel_registerName("actionSelectWallpaper:"), (IMP)WMActionSelect, "v@:@");
    class_addMethod(cls, sel_registerName("actionRefreshLib:"), (IMP)WMActionRefresh, "v@:@");

    objc_registerClassPair(cls);
}
