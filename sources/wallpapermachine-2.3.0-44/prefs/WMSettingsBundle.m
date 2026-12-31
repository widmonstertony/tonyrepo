// WallpaperMachineSettings.bundle (2.0.0): Pure two-level dyld4-safe Settings bundle.
// Launches the full standalone WallpaperMachine.app (Steam QR Login, Workshop, Metal Scene Engine)
// and offers quick desktop toggles.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const kWMPrefsPath = @"/var/mobile/Library/Preferences/com.tony.wallpapermachine.plist";
static const char *kWMNotifChanged  = "com.tony.wallpapermachine/preferences.changed";
static const char *kWMNotifReload   = "com.tony.wallpapermachine/scene.reload";

static id WMCreateSpec(NSString *name, id target, SEL setSel, SEL getSel, int cellType) {
    Class cls = objc_getClass("PSSpecifier");
    if (!cls) return nil;
    return ((id (*)(id, SEL, NSString *, id, SEL, SEL, Class, int, Class))objc_msgSend)(
        cls,
        sel_registerName("preferenceSpecifierNamed:target:set:get:detail:cell:edit:"),
        name, target, setSel, getSel, Nil, cellType, Nil
    );
}

static void WMSetProp(id spec, id val, NSString *key) {
    if (!spec || !key) return;
    ((void (*)(id, SEL, id, NSString *))objc_msgSend)(spec, sel_registerName("setProperty:forKey:"), val, key);
}

static NSMutableDictionary *WMLoadPrefs(void) {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:kWMPrefsPath];
    return [d isKindOfClass:[NSDictionary class]] ? [d mutableCopy] : [NSMutableDictionary dictionary];
}

static void WMSavePref(NSString *key, id val) {
    NSMutableDictionary *d = WMLoadPrefs();
    d[key] = val;
    if ([key isEqualToString:@"muted"]) {
        d[@"muteAudio"] = val;
        if (![val boolValue]) {
            float curVol = d[@"volume"] ? [d[@"volume"] floatValue] : 0.0f;
            if (curVol <= 0) d[@"volume"] = @(0.20);
        }
    }
    if (![d writeToFile:kWMPrefsPath atomically:YES]) return;
    BOOL reload = [key isEqualToString:@"enabled"] || [key isEqualToString:@"showOnHomeScreen"] ||
                  [key isEqualToString:@"showOnLockScreen"];
    notify_post(reload ? kWMNotifReload : kWMNotifChanged);
}

static id wm_readPref(id selfObj, SEL _cmd, id spec) {
    (void)selfObj; (void)_cmd;
    NSString *key = ((id (*)(id, SEL, NSString *))objc_msgSend)(spec, sel_registerName("propertyForKey:"), @"key");
    id defVal = ((id (*)(id, SEL, NSString *))objc_msgSend)(spec, sel_registerName("propertyForKey:"), @"default");
    NSDictionary *d = WMLoadPrefs();
    return d[key] ?: defVal;
}

static void wm_writePref(id selfObj, SEL _cmd, id val, id spec) {
    (void)selfObj; (void)_cmd;
    NSString *key = ((id (*)(id, SEL, NSString *))objc_msgSend)(spec, sel_registerName("propertyForKey:"), @"key");
    if (key) WMSavePref(key, val);
}

static void wm_openApp(id selfObj, SEL _cmd) {
    (void)selfObj; (void)_cmd;
    Class wsCls = objc_getClass("LSApplicationWorkspace");
    if (wsCls) {
        id ws = ((id (*)(id, SEL))objc_msgSend)(wsCls, sel_registerName("defaultWorkspace"));
        if (ws && [ws respondsToSelector:sel_registerName("openApplicationWithBundleID:")]) {
            ((BOOL (*)(id, SEL, NSString *))objc_msgSend)(ws, sel_registerName("openApplicationWithBundleID:"), @"com.tony.wallpapermachine");
        }
    }
}

static void wm_reloadNow(id selfObj, SEL _cmd) {
    (void)selfObj; (void)_cmd;
    notify_post(kWMNotifReload);
}

static NSArray *wm_specifiers(id selfObj, SEL _cmd) {
    (void)_cmd;
    Ivar iv = class_getInstanceVariable([selfObj class], "_specifiers");
    NSArray *cached = iv ? object_getIvar(selfObj, iv) : nil;
    if (cached) return cached;

    NSDictionary *prefs = WMLoadPrefs();
    NSString *curName = [prefs[@"activeWallpaperName"] isKindOfClass:[NSString class]] ? prefs[@"activeWallpaperName"] : @"未选择";
    NSString *curType = [prefs[@"activeWallpaperType"] isKindOfClass:[NSString class]] ? [prefs[@"activeWallpaperType"] uppercaseString] : @"-";

    NSMutableArray *list = [NSMutableArray array];

    id g0 = ((id (*)(id, SEL, NSString *))objc_msgSend)(objc_getClass("PSSpecifier"), sel_registerName("groupSpecifierWithName:"), @"WallpaperMachine");
    WMSetProp(g0, [NSString stringWithFormat:@"当前壁纸：%@ (%@)\n在 WallpaperMachine 的「设置」中打开「屏幕保护程序」，可选择常亮锁屏或沉浸式屏保。", curName, curType], @"footerText");
    [list addObject:g0];

    id btnOpen = WMCreateSpec(@"打开壁纸库", selfObj, NULL, NULL, 13);
    ((void (*)(id, SEL, SEL))objc_msgSend)(btnOpen, sel_registerName("setButtonAction:"), sel_registerName("wmOpenApp"));
    [list addObject:btnOpen];

    id g1 = ((id (*)(id, SEL, NSString *))objc_msgSend)(objc_getClass("PSSpecifier"), sel_registerName("groupSpecifierWithName:"), @"显示与声音");
    [list addObject:g1];

    SEL getS = sel_registerName("wmReadPref:");
    SEL setS = sel_registerName("wmWritePref:specifier:");

    NSArray *toggles = @[
        @[@"启用动态壁纸", @"enabled", @YES],
        @[@"在主屏幕显示", @"showOnHomeScreen", @YES],
        @[@"在锁屏显示", @"showOnLockScreen", @YES],
        @[@"静音播放", @"muted", @YES],
        @[@"打开全屏应用时自动暂停", @"pauseWhenAppOpen", @YES],
        @[@"运行 VirtualMac 时暂停", @"pauseDuringVirtualMac", @YES],
        @[@"游戏模式下暂停", @"pauseDuringGameMode", @YES],
    ];
    for (NSArray *row in toggles) {
        if ([row[1] isEqualToString:@"pauseWhenAppOpen"]) {
            id pauseGroup = ((id (*)(id, SEL, NSString *))objc_msgSend)(
                objc_getClass("PSSpecifier"), sel_registerName("groupSpecifierWithName:"), @"自动暂停");
            WMSetProp(pauseGroup, @"仅暂停动态壁纸。全屏、VirtualMac 和游戏模式可分别设置。", @"footerText");
            [list addObject:pauseGroup];
        }
        id sp = WMCreateSpec(row[0], selfObj, setS, getS, 6);
        WMSetProp(sp, row[1], @"key");
        WMSetProp(sp, row[2], @"default");
        [list addObject:sp];
    }

    id btnReload = WMCreateSpec(@"刷新壁纸", selfObj, NULL, NULL, 13);
    ((void (*)(id, SEL, SEL))objc_msgSend)(btnReload, sel_registerName("setButtonAction:"), sel_registerName("wmReloadNow"));
    [list addObject:btnReload];

    if (iv) object_setIvar(selfObj, iv, list);
    return list;
}

__attribute__((constructor)) static void WMRegisterPrefsController(void) {
    Class superCls = objc_getClass("PSListController");
    if (!superCls || objc_getClass("WMSettingsListController")) return;
    Class cls = objc_allocateClassPair(superCls, "WMSettingsListController", 0);
    if (!cls) return;
    class_addMethod(cls, sel_registerName("specifiers"), (IMP)wm_specifiers, "@@:");
    class_addMethod(cls, sel_registerName("wmReadPref:"), (IMP)wm_readPref, "@@:@");
    class_addMethod(cls, sel_registerName("wmWritePref:specifier:"), (IMP)wm_writePref, "v@:@@");
    class_addMethod(cls, sel_registerName("wmOpenApp"), (IMP)wm_openApp, "v@:");
    class_addMethod(cls, sel_registerName("wmReloadNow"), (IMP)wm_reloadNow, "v@:");
    objc_registerClassPair(cls);
}
