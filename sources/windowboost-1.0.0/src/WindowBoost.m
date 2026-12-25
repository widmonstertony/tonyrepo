// WindowBoost.dylib: Unified iPadOS 26/27 Windowing + Always-On Menu Bar + A10X Stage Manager Unlocker.
// Injects into SpringBoard & Preferences (replaces jp.bakera1n.enablestagemanager cleanly).
// Zero hard Substrate link (resolves MSHookFunction dynamically via ElleKit), 100% defensive runtime checks.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import "Release.h"
#import "WindowBoostPolicy.h"

typedef void (*WBHookFn)(void *symbol, void *replace, void **result);
typedef Boolean (*WBMGGetBoolFn)(CFStringRef key);
typedef CFPropertyListRef (*WBMGCopyAnswerFn)(CFStringRef key);

static WBConfig WBState;
static char WBModel[64] = "unknown";
static WBMGGetBoolFn orig_MGGetBoolAnswer = NULL;
static WBMGCopyAnswerFn orig_MGCopyAnswer = NULL;

static NSUInteger (*orig_maxAppsOnStage)(id, SEL) = NULL;
static NSUInteger (*orig_maxAppsOnStageForDisplay)(id, SEL, id) = NULL;
static BOOL (*orig_allowTrueMax)(id, SEL) = NULL;
static BOOL (*orig_rejectDrops)(id, SEL) = NULL;
static void (*orig_setGridWidths)(id, SEL, id) = NULL;
static void (*orig_setGridHeights)(id, SEL, id) = NULL;
static BOOL (*orig_isChamoisSupported)(id, SEL) = NULL;
static BOOL (*orig_isChamoisExtSupported)(id, SEL) = NULL;

static UIWindow *WBMenuBarWindow = nil;
static UIVisualEffectView *WBMenuBarPill = nil;
static UILabel *WBAppNameLabel = nil;
static UIView *WBQuickMenuView = nil;
static NSTimer *WBMenuBarTimer = nil;

static NSDictionary *WBLoadDiskPrefs(void) {
    struct stat stStd, stJb;
    BOOL hasStd = (stat(WB_PREFS_PATH, &stStd) == 0);
    BOOL hasJb  = (stat(WB_PREFS_JB_PATH, &stJb) == 0);
    const char *p = NULL;
    if (hasStd && hasJb) p = (stJb.st_mtime > stStd.st_mtime) ? WB_PREFS_JB_PATH : WB_PREFS_PATH;
    else if (hasStd) p = WB_PREFS_PATH;
    else if (hasJb) p = WB_PREFS_JB_PATH;
    if (!p) return nil;
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:@(p)];
    return [d isKindOfClass:[NSDictionary class]] ? d : nil;
}

static void WBReloadConfig(void) {
    WBConfig cfg = WBDefaultConfig(WBModel);
    CFPreferencesAppSynchronize(WB_DOMAIN);
    NSDictionary *disk = WBLoadDiskPrefs();
    id (^getVal)(NSString *) = ^id(NSString *k) {
        if (disk && disk[k]) return disk[k];
        CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)k, WB_DOMAIN);
        return v ? (__bridge_transfer id)v : nil;
    };
    id v = nil;
    if ((v = getVal(@"Enabled")) && [v respondsToSelector:@selector(boolValue)]) cfg.enabled = [v boolValue];
    if ((v = getVal(@"UnlockStageManager")) && [v respondsToSelector:@selector(boolValue)]) cfg.unlock_stage_manager = [v boolValue];
    if ((v = getVal(@"UnlockExternalDisplay")) && [v respondsToSelector:@selector(boolValue)]) cfg.unlock_external_display = [v boolValue];
    if ((v = getVal(@"AlwaysOnMenuBar")) && [v respondsToSelector:@selector(boolValue)]) cfg.always_on_menubar = [v boolValue];
    if ((v = getVal(@"FreeResizeGrid")) && [v respondsToSelector:@selector(boolValue)]) cfg.free_resize_grid = [v boolValue];
    if ((v = getVal(@"MaxWindows")) && [v respondsToSelector:@selector(intValue)]) cfg.max_windows = [v intValue];
    if ((v = getVal(@"ProtectVirtualMac")) && [v respondsToSelector:@selector(boolValue)]) cfg.protect_virtualmac = [v boolValue];
    WBState = WBNormalizeConfig(cfg);
}

// --- 1. MobileGestalt Stage Manager Unlock (replaces EnableStageManager) ---
static Boolean hook_MGGetBoolAnswer(CFStringRef key) {
    if (WBState.enabled && WBState.unlock_stage_manager && key) {
        char buf[128];
        if (CFStringGetCString(key, buf, sizeof(buf), kCFStringEncodingUTF8)) {
            if (WBIsChamoisCapabilityKey(buf, WBState.unlock_external_display)) {
                return true;
            }
        }
    }
    return orig_MGGetBoolAnswer ? orig_MGGetBoolAnswer(key) : false;
}

static CFPropertyListRef hook_MGCopyAnswer(CFStringRef key) {
    if (WBState.enabled && WBState.unlock_stage_manager && key) {
        char buf[128];
        if (CFStringGetCString(key, buf, sizeof(buf), kCFStringEncodingUTF8)) {
            if (WBIsChamoisCapabilityKey(buf, WBState.unlock_external_display)) {
                return CFRetain(kCFBooleanTrue);
            }
        }
    }
    return orig_MGCopyAnswer ? orig_MGCopyAnswer(key) : NULL;
}

static BOOL hook_isChamoisSupported(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBState.unlock_stage_manager) return YES;
    return orig_isChamoisSupported ? orig_isChamoisSupported(selfObj, _cmd) : NO;
}

static BOOL hook_isChamoisExtSupported(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBState.unlock_stage_manager && WBState.unlock_external_display) return YES;
    return orig_isChamoisExtSupported ? orig_isChamoisExtSupported(selfObj, _cmd) : NO;
}

// --- 2. iPadOS 26/27 Window Count & Free Resize Grid Hooks ---
static NSUInteger hook_maxAppsOnStage(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBState.max_windows > 4) {
        return (NSUInteger)WBState.max_windows;
    }
    return orig_maxAppsOnStage ? orig_maxAppsOnStage(selfObj, _cmd) : 4;
}

static NSUInteger hook_maxAppsOnStageForDisplay(id selfObj, SEL _cmd, id disp) {
    if (WBState.enabled && WBState.max_windows > 4) {
        return (NSUInteger)WBState.max_windows;
    }
    return orig_maxAppsOnStageForDisplay ? orig_maxAppsOnStageForDisplay(selfObj, _cmd, disp) : 4;
}

static BOOL hook_allowTrueMax(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBState.free_resize_grid) return YES;
    return orig_allowTrueMax ? orig_allowTrueMax(selfObj, _cmd) : NO;
}

static BOOL hook_rejectDrops(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBState.max_windows > 4) return NO;
    return orig_rejectDrops ? orig_rejectDrops(selfObj, _cmd) : YES;
}

static NSArray *WBEnrichGridSteps(NSArray *orig) {
    if (!WBState.enabled || !WBState.free_resize_grid || ![orig isKindOfClass:[NSArray class]] || orig.count < 2) {
        return orig;
    }
    double maxVal = 0.0;
    NSMutableSet<NSNumber *> *vals = [NSMutableSet set];
    for (id n in orig) {
        if ([n respondsToSelector:@selector(doubleValue)]) {
            double v = [n doubleValue];
            if (v > maxVal) maxVal = v;
            [vals addObject:@(round(v))];
        }
    }
    if (maxVal < 500.0) return orig;
    // Inject Mac-like fractional snapping steps (33%, 45%, 50%, 60%, 67%, 75%, 85%, 100%) + compact 320pt
    const double ratios[] = { 0.33, 0.45, 0.50, 0.60, 0.67, 0.75, 0.85, 1.0 };
    [vals addObject:@(320.0)];
    for (size_t i = 0; i < sizeof(ratios) / sizeof(ratios[0]); i++) {
        double step = round(maxVal * ratios[i]);
        if (step >= 300.0 && step <= maxVal) [vals addObject:@(step)];
    }
    return [[vals allObjects] sortedArrayUsingSelector:@selector(compare:)];
}

static void hook_setGridWidths(id selfObj, SEL _cmd, id widths) {
    if (orig_setGridWidths) orig_setGridWidths(selfObj, _cmd, WBEnrichGridSteps(widths));
}

static void hook_setGridHeights(id selfObj, SEL _cmd, id heights) {
    if (orig_setGridHeights) orig_setGridHeights(selfObj, _cmd, WBEnrichGridSteps(heights));
}

// --- 3. iPadOS 27 Always-On Top Menu Bar (SpringBoard Overlay) ---
@interface WBMenuBarController : NSObject
+ (instancetype)shared;
- (void)handlePillTap:(UITapGestureRecognizer *)gr;
- (void)actionHome:(id)sender;
- (void)actionSwitcher:(id)sender;
- (void)actionGameMode:(id)sender;
@end

static void WBQueryFrontApp(NSString **outName, NSString **outBundle) {
    if (outName) *outName = @"桌面";
    if (outBundle) *outBundle = @"";
    @try {
        id app = [UIApplication sharedApplication];
        SEL sel = sel_registerName("_accessibilityFrontMostApplication");
        if (app && [app respondsToSelector:sel]) {
            id sbApp = ((id (*)(id, SEL))objc_msgSend)(app, sel);
            if (sbApp) {
                if ([sbApp respondsToSelector:@selector(displayName)]) {
                    NSString *dn = ((id (*)(id, SEL))objc_msgSend)(sbApp, @selector(displayName));
                    if (dn.length > 0 && outName) *outName = dn;
                }
                if ([sbApp respondsToSelector:@selector(bundleIdentifier)]) {
                    NSString *bi = ((id (*)(id, SEL))objc_msgSend)(sbApp, @selector(bundleIdentifier));
                    if (bi.length > 0 && outBundle) *outBundle = bi;
                }
            }
        }
    } @catch (NSException *e) { (void)e; }
}

static BOOL WBIsDeviceLocked(void) {
    @try {
        Class cls = objc_getClass("SBLockScreenManager");
        if (cls && [cls respondsToSelector:sel_registerName("sharedInstanceIfExists")]) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)(cls, sel_registerName("sharedInstanceIfExists"));
            if (mgr && [mgr respondsToSelector:sel_registerName("isUILocked")]) {
                return ((BOOL (*)(id, SEL))objc_msgSend)(mgr, sel_registerName("isUILocked"));
            }
        }
    } @catch (NSException *e) { (void)e; }
    return NO;
}

static void WBUpdateMenuBarLayoutAndText(void) {
    if (!WBMenuBarWindow || !WBMenuBarPill || !WBAppNameLabel) return;
    if (!WBState.enabled || !WBState.always_on_menubar || WBIsDeviceLocked()) {
        WBMenuBarWindow.hidden = YES;
        if (WBQuickMenuView) WBQuickMenuView.hidden = YES;
        return;
    }

    NSString *appName = nil, *bundleId = nil;
    WBQueryFrontApp(&appName, &bundleId);
    if (WBShouldHideMenuBarForBundle(bundleId.UTF8String, WBState.protect_virtualmac)) {
        WBMenuBarWindow.hidden = YES;
        if (WBQuickMenuView) WBQuickMenuView.hidden = YES;
        return;
    }

    CGRect bounds = [UIScreen mainScreen].bounds;
    WBAppNameLabel.text = appName ?: @"桌面";
    [WBAppNameLabel sizeToFit];
    CGFloat pillW = MIN(MAX(WBAppNameLabel.bounds.size.width + 62.0, 106.0), 230.0);
    CGFloat pillH = 22.0;
    // Place in top-center-left safe zone so we never collide with left status clock or right net speed/battery
    CGFloat x = round((bounds.size.width - pillW) * 0.5);
    CGFloat y = 2.0;

    BOOL menuOpen = (WBQuickMenuView && !WBQuickMenuView.hidden);
    CGRect winFrame = menuOpen ? CGRectMake(round((bounds.size.width - 220.0) * 0.5), y, 220.0, 64.0)
                               : CGRectMake(x, y, pillW, pillH);
    WBMenuBarWindow.frame = winFrame;
    WBMenuBarPill.frame = CGRectMake(round((winFrame.size.width - pillW) * 0.5), 0.0, pillW, pillH);
    WBAppNameLabel.frame = CGRectMake(48.0, 0.0, pillW - 56.0, pillH);
    if (WBQuickMenuView) {
        WBQuickMenuView.frame = CGRectMake(0.0, pillH + 6.0, 220.0, 34.0);
    }
    WBMenuBarWindow.hidden = NO;
}

@implementation WBMenuBarController
+ (instancetype)shared {
    static WBMenuBarController *inst = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [WBMenuBarController new]; });
    return inst;
}
- (void)handlePillTap:(UITapGestureRecognizer *)gr {
    (void)gr;
    if (WBQuickMenuView) {
        WBQuickMenuView.hidden = !WBQuickMenuView.hidden;
        WBUpdateMenuBarLayoutAndText();
    }
}
- (void)actionHome:(id)sender {
    (void)sender;
    if (WBQuickMenuView) WBQuickMenuView.hidden = YES;
    WBUpdateMenuBarLayoutAndText();
    @try {
        id app = [UIApplication sharedApplication];
        SEL sel = sel_registerName("clickedMenuButton");
        if ([app respondsToSelector:sel]) ((void (*)(id, SEL))objc_msgSend)(app, sel);
    } @catch (NSException *e) { (void)e; }
}
- (void)actionSwitcher:(id)sender {
    (void)sender;
    if (WBQuickMenuView) WBQuickMenuView.hidden = YES;
    WBUpdateMenuBarLayoutAndText();
    @try {
        Class cls = objc_getClass("SBMainSwitcherControllerCoordinator");
        if (cls && [cls respondsToSelector:sel_registerName("sharedInstanceIfExists")]) {
            id coord = ((id (*)(id, SEL))objc_msgSend)(cls, sel_registerName("sharedInstanceIfExists"));
            SEL toggle = sel_registerName("_toggleSwitcherForReason:");
            if (coord && [coord respondsToSelector:toggle]) {
                ((void (*)(id, SEL, long long))objc_msgSend)(coord, toggle, 1);
            }
        }
    } @catch (NSException *e) { (void)e; }
}
- (void)actionGameMode:(id)sender {
    (void)sender;
    if (WBQuickMenuView) WBQuickMenuView.hidden = YES;
    WBUpdateMenuBarLayoutAndText();
    // Open Game Mode prefs or toggle notification
    notify_post("com.tony.gamemode/preferences.changed");
}
@end

static void WBInstallMenuBarUI(void) {
    if (WBMenuBarWindow) return;
    UIWindowScene *activeScene = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if ([s isKindOfClass:[UIWindowScene class]]) {
            activeScene = (UIWindowScene *)s;
            if (s.activationState == UISceneActivationStateForegroundActive) break;
        }
    }
    if (activeScene) {
        WBMenuBarWindow = [[UIWindow alloc] initWithWindowScene:activeScene];
    } else {
        WBMenuBarWindow = [[UIWindow alloc] initWithFrame:CGRectMake(300, 2, 160, 22)];
    }
    WBMenuBarWindow.windowLevel = UIWindowLevelStatusBar + 2.0;
    WBMenuBarWindow.backgroundColor = [UIColor clearColor];
    WBMenuBarWindow.rootViewController = [UIViewController new];
    WBMenuBarWindow.rootViewController.view.backgroundColor = [UIColor clearColor];

    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial];
    WBMenuBarPill = [[UIVisualEffectView alloc] initWithEffect:blur];
    WBMenuBarPill.layer.cornerRadius = 11.0;
    WBMenuBarPill.clipsToBounds = YES;
    WBMenuBarPill.layer.borderWidth = 0.5;
    WBMenuBarPill.layer.borderColor = [[UIColor labelColor] colorWithAlphaComponent:0.15].CGColor;

    // Classic macOS / iPadOS 27 traffic-light dots (Red / Yellow / Green)
    NSArray<UIColor *> *dots = @[
        [UIColor colorWithRed:1.0 green:0.37 blue:0.34 alpha:1.0],
        [UIColor colorWithRed:1.0 green:0.74 blue:0.18 alpha:1.0],
        [UIColor colorWithRed:0.16 green:0.79 blue:0.25 alpha:1.0],
    ];
    for (NSUInteger i = 0; i < 3; i++) {
        UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(10.0 + i * 11.0, 7.5, 7.0, 7.0)];
        dot.backgroundColor = dots[i];
        dot.layer.cornerRadius = 3.5;
        [WBMenuBarPill.contentView addSubview:dot];
    }

    WBAppNameLabel = [[UILabel alloc] initWithFrame:CGRectMake(48.0, 0.0, 100.0, 22.0)];
    WBAppNameLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    WBAppNameLabel.textColor = [UIColor labelColor];
    WBAppNameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [WBMenuBarPill.contentView addSubview:WBAppNameLabel];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:[WBMenuBarController shared]
                                                                          action:@selector(handlePillTap:)];
    [WBMenuBarPill addGestureRecognizer:tap];
    [WBMenuBarWindow.rootViewController.view addSubview:WBMenuBarPill];

    // Compact quick action bar (revealed when tapping the menu bar pill)
    UIVisualEffectView *qm = [[UIVisualEffectView alloc] initWithEffect:blur];
    qm.layer.cornerRadius = 12.0;
    qm.clipsToBounds = YES;
    qm.hidden = YES;

    UIButton *(^makeBtn)(NSString *, CGRect, SEL) = ^UIButton *(NSString *title, CGRect f, SEL act) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.frame = f;
        [b setTitle:title forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
        [b addTarget:[WBMenuBarController shared] action:act forControlEvents:UIControlEventTouchUpInside];
        return b;
    };
    [qm.contentView addSubview:makeBtn(@"主屏幕", CGRectMake(4, 2, 104, 30), @selector(actionHome:))];
    [qm.contentView addSubview:makeBtn(@"多任务", CGRectMake(112, 2, 104, 30), @selector(actionSwitcher:))];
    WBQuickMenuView = qm;
    [WBMenuBarWindow.rootViewController.view addSubview:qm];

    WBUpdateMenuBarLayoutAndText();
    WBMenuBarTimer = [NSTimer scheduledTimerWithTimeInterval:1.5 repeats:YES block:^(NSTimer *t) {
        (void)t;
        WBUpdateMenuBarLayoutAndText();
    }];
}

static void WBInstallMobileGestaltHooks(void) {
    WBHookFn hookFn = (WBHookFn)dlsym(RTLD_DEFAULT, "MSHookFunction");
    if (!hookFn) {
        void *ek = dlopen("/var/jb/usr/lib/libellekit.dylib", RTLD_LAZY | RTLD_GLOBAL);
        if (ek) hookFn = (WBHookFn)dlsym(ek, "MSHookFunction");
    }
    if (!hookFn) return;
    void *mg = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY | RTLD_LOCAL);
    if (!mg) return;
    void *symBool = dlsym(mg, "MGGetBoolAnswer");
    if (symBool) {
        hookFn(symBool, (void *)hook_MGGetBoolAnswer, (void **)&orig_MGGetBoolAnswer);
    }
    void *symCopy = dlsym(mg, "MGCopyAnswer");
    if (symCopy) {
        hookFn(symCopy, (void *)hook_MGCopyAnswer, (void **)&orig_MGCopyAnswer);
    }
}

static void WBInstallSpringBoardHooks(void) {
    Class plat = objc_getClass("SBPlatformController");
    if (plat) {
        Method m1 = class_getInstanceMethod(plat, sel_registerName("isChamoisSupported"));
        if (m1) orig_isChamoisSupported = (BOOL (*)(id, SEL))method_setImplementation(m1, (IMP)hook_isChamoisSupported);
        Method m2 = class_getInstanceMethod(plat, sel_registerName("isChamoisExternalDisplaySupported"));
        if (m2) orig_isChamoisExtSupported = (BOOL (*)(id, SEL))method_setImplementation(m2, (IMP)hook_isChamoisExtSupported);
    }

    Class chamois = objc_getClass("SBSwitcherChamoisSettings");
    if (chamois) {
        Method mMax = class_getInstanceMethod(chamois, sel_registerName("maximumNumberOfAppsOnStage"));
        if (mMax) orig_maxAppsOnStage = (NSUInteger (*)(id, SEL))method_setImplementation(mMax, (IMP)hook_maxAppsOnStage);
        Method mMaxD = class_getInstanceMethod(chamois, sel_registerName("maximumNumberOfAppsOnStageForDisplay:"));
        if (mMaxD) orig_maxAppsOnStageForDisplay = (NSUInteger (*)(id, SEL, id))method_setImplementation(mMaxD, (IMP)hook_maxAppsOnStageForDisplay);
        Method mTrue = class_getInstanceMethod(chamois, sel_registerName("allowTrueMaximizeForAllApps"));
        if (mTrue) orig_allowTrueMax = (BOOL (*)(id, SEL))method_setImplementation(mTrue, (IMP)hook_allowTrueMax);
        Method mDrop = class_getInstanceMethod(chamois, sel_registerName("rejectDropsWhenStageIsFull"));
        if (mDrop) orig_rejectDrops = (BOOL (*)(id, SEL))method_setImplementation(mDrop, (IMP)hook_rejectDrops);
    }

    Class layout = objc_getClass("SBSwitcherChamoisLayoutAttributes");
    if (layout) {
        Method mW = class_getInstanceMethod(layout, sel_registerName("setGridWidths:"));
        if (mW) orig_setGridWidths = (void (*)(id, SEL, id))method_setImplementation(mW, (IMP)hook_setGridWidths);
        Method mH = class_getInstanceMethod(layout, sel_registerName("setGridHeights:"));
        if (mH) orig_setGridHeights = (void (*)(id, SEL, id))method_setImplementation(mH, (IMP)hook_setGridHeights);
    }

    // Install iPadOS 27 always-on top menu bar once SpringBoard UI has settled
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        WBInstallMenuBarUI();
    });
}

__attribute__((constructor)) static void WBInit(void) {
    @autoreleasepool {
        size_t len = sizeof(WBModel);
        sysctlbyname("hw.machine", WBModel, &len, NULL, 0);
        WBReloadConfig();
        WBInstallMobileGestaltHooks();

        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        if ([bid isEqualToString:@"com.apple.springboard"]) {
            WBInstallSpringBoardHooks();
        }

        int token = -1;
        notify_register_dispatch(WB_PREFS_CHANGED, &token, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            WBReloadConfig();
            WBUpdateMenuBarLayoutAndText();
        });
    }
}
