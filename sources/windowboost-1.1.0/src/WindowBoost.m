// WindowBoost.dylib 1.1.0: Native Apple-look iPadOS 26/27 Windowing + A10X Stage Manager Unlocker.
// Fixes iPadOS 17.7.11 arm64 SafeMode crash (NEVER hooks MGCopyAnswer tail-call stub; uses
// prologue-verified MGGetBoolAnswer + pure ObjC SpringBoard/Chamois hooks).
// Removes the clunky floating pill in favor of 100% native Apple window chrome (optional
// minimal status-bar-matched active-app text label, OFF by default).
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

typedef void (*WBHookFn)(void *symbol, void *replace, void **result);
typedef Boolean (*WBMGGetBoolFn)(CFStringRef key);

static WBConfig WBState;
static char WBModel[64] = "unknown";
static WBMGGetBoolFn orig_MGGetBoolAnswer = NULL;

static NSUInteger (*orig_maxAppsOnStage)(id, SEL) = NULL;
static NSUInteger (*orig_maxAppsOnStageForDisplay)(id, SEL, id) = NULL;
static BOOL (*orig_allowTrueMax)(id, SEL) = NULL;
static BOOL (*orig_rejectDrops)(id, SEL) = NULL;
static void (*orig_setGridWidths)(id, SEL, id) = NULL;
static void (*orig_setGridHeights)(id, SEL, id) = NULL;
static BOOL (*orig_isChamoisSupported)(id, SEL) = NULL;
static BOOL (*orig_isChamoisExtSupported)(id, SEL) = NULL;

static UIWindow *WBStatusLabelWindow = nil;
static UILabel *WBStatusLabel = nil;
static NSTimer *WBStatusTimer = nil;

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
    if ((v = getVal(@"StatusAppLabel")) && [v respondsToSelector:@selector(boolValue)]) cfg.status_app_label = [v boolValue];
    if ((v = getVal(@"FreeResizeGrid")) && [v respondsToSelector:@selector(boolValue)]) cfg.free_resize_grid = [v boolValue];
    if ((v = getVal(@"MaxWindows")) && [v respondsToSelector:@selector(intValue)]) cfg.max_windows = [v intValue];
    if ((v = getVal(@"ProtectVirtualMac")) && [v respondsToSelector:@selector(boolValue)]) cfg.protect_virtualmac = [v boolValue];
    WBState = WBNormalizeConfig(cfg);
}

// --- 1. Safe Stage Manager Unlock (NO MGCopyAnswer stub hooking!) ---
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

static BOOL hook_isChamoisSupported(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBState.unlock_stage_manager) return YES;
    return orig_isChamoisSupported ? orig_isChamoisSupported(selfObj, _cmd) : NO;
}

static BOOL hook_isChamoisExtSupported(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBState.unlock_stage_manager && WBState.unlock_external_display) return YES;
    return orig_isChamoisExtSupported ? orig_isChamoisExtSupported(selfObj, _cmd) : NO;
}

// --- 2. Native Stage Manager Window Count & Finer Resize Grid ---
static NSUInteger hook_maxAppsOnStage(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBState.max_windows > 4) return (NSUInteger)WBState.max_windows;
    return orig_maxAppsOnStage ? orig_maxAppsOnStage(selfObj, _cmd) : 4;
}

static NSUInteger hook_maxAppsOnStageForDisplay(id selfObj, SEL _cmd, id disp) {
    if (WBState.enabled && WBState.max_windows > 4) return (NSUInteger)WBState.max_windows;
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

// --- 3. Optional Minimal Native Status-Bar Active App Label (OFF by default, ZERO fake pill) ---
static void WBUpdateStatusAppLabel(void) {
    if (!WBState.enabled || !WBState.status_app_label) {
        if (WBStatusLabelWindow) WBStatusLabelWindow.hidden = YES;
        return;
    }
    @try {
        Class lsm = objc_getClass("SBLockScreenManager");
        if (lsm && [lsm respondsToSelector:sel_registerName("sharedInstanceIfExists")]) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)(lsm, sel_registerName("sharedInstanceIfExists"));
            if (mgr && [mgr respondsToSelector:sel_registerName("isUILocked")] &&
                ((BOOL (*)(id, SEL))objc_msgSend)(mgr, sel_registerName("isUILocked"))) {
                if (WBStatusLabelWindow) WBStatusLabelWindow.hidden = YES;
                return;
            }
        }
        NSString *name = nil, *bid = nil;
        id app = [UIApplication sharedApplication];
        SEL sel = sel_registerName("_accessibilityFrontMostApplication");
        if (app && [app respondsToSelector:sel]) {
            id sbApp = ((id (*)(id, SEL))objc_msgSend)(app, sel);
            if (sbApp) {
                if ([sbApp respondsToSelector:@selector(displayName)])
                    name = ((id (*)(id, SEL))objc_msgSend)(sbApp, @selector(displayName));
                if ([sbApp respondsToSelector:@selector(bundleIdentifier)])
                    bid = ((id (*)(id, SEL))objc_msgSend)(sbApp, @selector(bundleIdentifier));
            }
        }
        if (!name.length || WBShouldHideOverlayForBundle(bid.UTF8String, WBState.protect_virtualmac)) {
            if (WBStatusLabelWindow) WBStatusLabelWindow.hidden = YES;
            return;
        }
        if (!WBStatusLabelWindow) {
            UIWindowScene *scene = nil;
            for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
                if ([s isKindOfClass:[UIWindowScene class]]) {
                    scene = (UIWindowScene *)s;
                    if (s.activationState == UISceneActivationStateForegroundActive) break;
                }
            }
            WBStatusLabelWindow = scene ? [[UIWindow alloc] initWithWindowScene:scene]
                                        : [[UIWindow alloc] initWithFrame:CGRectMake(0, 0, 200, 20)];
            WBStatusLabelWindow.windowLevel = UIWindowLevelStatusBar + 1.0;
            WBStatusLabelWindow.backgroundColor = [UIColor clearColor];
            WBStatusLabelWindow.userInteractionEnabled = NO;
            WBStatusLabelWindow.rootViewController = [UIViewController new];
            WBStatusLabelWindow.rootViewController.view.backgroundColor = [UIColor clearColor];

            WBStatusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
            WBStatusLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
            WBStatusLabel.textColor = [UIColor labelColor];
            WBStatusLabel.textAlignment = NSTextAlignmentCenter;
            WBStatusLabel.backgroundColor = [UIColor clearColor];
            [WBStatusLabelWindow.rootViewController.view addSubview:WBStatusLabel];
        }
        CGRect sb = [UIScreen mainScreen].bounds;
        WBStatusLabel.text = name;
        WBStatusLabelWindow.frame = CGRectMake(round((sb.size.width - 200.0) * 0.5), 3.0, 200.0, 18.0);
        WBStatusLabel.frame = WBStatusLabelWindow.bounds;
        WBStatusLabelWindow.hidden = NO;
    } @catch (NSException *e) { (void)e; }
}

static void WBInstallSafeMobileGestaltHook(void) {
    if (!WBState.unlock_stage_manager) return;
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
        const uint32_t *insns = (const uint32_t *)symBool;
        if (WBIsSafeHookPrologue(insns[0], insns[1])) {
            hookFn(symBool, (void *)hook_MGGetBoolAnswer, (void **)&orig_MGGetBoolAnswer);
        }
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
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        WBUpdateStatusAppLabel();
        WBStatusTimer = [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer *t) {
            (void)t;
            WBUpdateStatusAppLabel();
        }];
    });
}

__attribute__((constructor)) static void WBInit(void) {
    @autoreleasepool {
        size_t len = sizeof(WBModel);
        sysctlbyname("hw.machine", WBModel, &len, NULL, 0);
        WBReloadConfig();
        WBInstallSafeMobileGestaltHook();

        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        if ([bid isEqualToString:@"com.apple.springboard"]) {
            WBInstallSpringBoardHooks();
        }
        int token = -1;
        notify_register_dispatch(WB_PREFS_CHANGED, &token, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            WBReloadConfig();
            WBUpdateStatusAppLabel();
        });
    }
}
