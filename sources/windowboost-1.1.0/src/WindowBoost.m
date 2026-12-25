// WindowBoost.dylib 2.0.0: Authentic iPadOS 26/27 Windowing + Freeform Resize + Left Strip + A10X Stage Manager.
// Engineering invariants (live-verified on iPadOS 16.1 M2 & iPadOS 17.7.11 A10X):
// 1. ZERO extra UIWindow creation inside SpringBoard -> 100% native touch & window z-order switching!
// 2. NEVER hooks maximumNumberOfAppsOnStage, rejectDropsWhenStageIsFull, or allowTrueMaximizeForAllApps ->
//    Stage Manager z-order stacking (bringing any background window to front) and left strip layout stay 100% intact!
// 3. True freeform custom window resizing: replaces coarse 4-step gridWidths / gridHeights with a silky
//    16pt continuous grid (clamped strictly to Apple's legal maxWidth/maxHeight so the left thumbnail strip
//    is never swallowed!) and lowers minimumWindowWidth to 260pt.
// 4. Preserves Stage Manager Left Recent-Apps Thumbnail Strip (chamoisHideStrips = NO when KeepLeftStrip is ON).
// 5. Authentic iPadOS 26/27 macOS Red/Yellow/Green Traffic Light window controls styled directly onto
//    every window's native SBTopAffordanceDotsView (moves, scales, and z-orders natively with each window!).
// 6. Safe non-M iPad Stage Manager & External Display unlock (SBPlatformController + ARM64 prologue-verified
//    MGGetBoolAnswer; NEVER hooks MGCopyAnswer tail-call stub).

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

static WBConfig WBState;
static BOOL WBTrafficLightsEnabled = YES;
static BOOL WBKeepLeftStripEnabled = YES;
static char WBModel[64] = "unknown";

static WBMGGetBoolFn orig_MGGetBoolAnswer = NULL;
static BOOL (*orig_isChamoisSupported)(id, SEL) = NULL;
static BOOL (*orig_isChamoisExtSupported)(id, SEL) = NULL;

// Freeform continuous resize grid (SBSwitcherChamoisLayoutAttributes)
static void (*orig_setGridWidths)(id, SEL, id) = NULL;
static void (*orig_setGridHeights)(id, SEL, id) = NULL;
static id (*orig_gridWidths)(id, SEL) = NULL;
static id (*orig_gridHeights)(id, SEL) = NULL;
static double (*orig_minWindowWidth)(id, SEL) = NULL;
static void (*orig_setMinWindowWidth)(id, SEL, double) = NULL;

// Left Recent-Apps Thumbnail Strip preservation (SBAppSwitcherDefaults)
static BOOL (*orig_chamoisHideStrips)(id, SEL) = NULL;
static BOOL (*orig_isChamoisHideStripsEnabled)(id, SEL) = NULL;

// Native Traffic Light styling on each window's SBTopAffordanceDotsView
static void (*orig_dotsLayoutSubviews)(id, SEL) = NULL;
static void (*orig_dotsDidMoveToWindow)(id, SEL) = NULL;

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
    BOOL traffic = YES;
    BOOL keepStrip = YES;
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
    if ((v = getVal(@"FreeResizeGrid")) && [v respondsToSelector:@selector(boolValue)]) cfg.free_resize_grid = [v boolValue];
    if ((v = getVal(@"TrafficLights")) && [v respondsToSelector:@selector(boolValue)]) traffic = [v boolValue];
    if ((v = getVal(@"KeepLeftStrip")) && [v respondsToSelector:@selector(boolValue)]) keepStrip = [v boolValue];
    WBState = WBNormalizeConfig(cfg);
    WBTrafficLightsEnabled = traffic;
    WBKeepLeftStripEnabled = keepStrip;
}

// --- 1. Safe Non-M Stage Manager Unlock (NO MGCopyAnswer stub hooking!) ---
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

// --- 2. Silky 16pt Freeform Custom Window Resizing (NEVER exceeds Apple's legal maxVal!) ---
static NSArray<NSNumber *> *WBBuildFreeformSteps(NSArray *orig) {
    if (!WBState.enabled || !WBState.free_resize_grid ||
        ![orig isKindOfClass:[NSArray class]] || orig.count < 2) {
        return orig;
    }
    double maxVal = 0.0;
    NSMutableSet<NSNumber *> *vals = [NSMutableSet set];
    for (id n in orig) {
        if ([n respondsToSelector:@selector(doubleValue)]) {
            double v = [n doubleValue];
            if (v > maxVal) maxVal = v;
            if (v >= 200.0) [vals addObject:@(round(v))];
        }
    }
    if (maxVal < 360.0) return orig;

    // Dense 16pt continuous snap points from 260pt up to Apple's exact original maxVal:
    // feels indistinguishable from continuous freeform macOS / iPadOS 26/27 resizing,
    // while strictly honoring Apple's stage bounds & left-strip clearance!
    const double minStep = 260.0;
    const double stride = 16.0;
    for (double x = minStep; x < maxVal - 4.0; x += stride) {
        [vals addObject:@(round(x))];
    }
    [vals addObject:@(round(maxVal))];
    return [[vals allObjects] sortedArrayUsingSelector:@selector(compare:)];
}

static void hook_setGridWidths(id selfObj, SEL _cmd, id widths) {
    if (orig_setGridWidths) orig_setGridWidths(selfObj, _cmd, WBBuildFreeformSteps(widths));
}

static void hook_setGridHeights(id selfObj, SEL _cmd, id heights) {
    if (orig_setGridHeights) orig_setGridHeights(selfObj, _cmd, WBBuildFreeformSteps(heights));
}

static id hook_gridWidths(id selfObj, SEL _cmd) {
    id orig = orig_gridWidths ? orig_gridWidths(selfObj, _cmd) : nil;
    return WBBuildFreeformSteps(orig);
}

static id hook_gridHeights(id selfObj, SEL _cmd) {
    id orig = orig_gridHeights ? orig_gridHeights(selfObj, _cmd) : nil;
    return WBBuildFreeformSteps(orig);
}

static double hook_minWindowWidth(id selfObj, SEL _cmd) {
    double orig = orig_minWindowWidth ? orig_minWindowWidth(selfObj, _cmd) : 320.0;
    if (WBState.enabled && WBState.free_resize_grid && orig > 260.0) {
        return 260.0;
    }
    return orig;
}

static void hook_setMinWindowWidth(id selfObj, SEL _cmd, double w) {
    if (WBState.enabled && WBState.free_resize_grid && w > 260.0) {
        w = 260.0;
    }
    if (orig_setMinWindowWidth) orig_setMinWindowWidth(selfObj, _cmd, w);
}

// --- 3. Left Recent-Apps Thumbnail Strip Preservation ---
static BOOL hook_chamoisHideStrips(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBKeepLeftStripEnabled) return NO;
    return orig_chamoisHideStrips ? orig_chamoisHideStrips(selfObj, _cmd) : NO;
}

static BOOL hook_isChamoisHideStripsEnabled(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBKeepLeftStripEnabled) return NO;
    return orig_isChamoisHideStripsEnabled ? orig_isChamoisHideStripsEnabled(selfObj, _cmd) : NO;
}

// --- 4. Authentic iPadOS 26/27 macOS Red/Yellow/Green Traffic Light Window Controls ---
// Styles the 3 native SBTopAffordanceDotView circles directly inside each window's own
// SBTopAffordanceDotsView (zero extra UIWindow, zero touch/z-order interference!).
static void WBStyleTrafficLights(UIView *dotsView) {
    if (!dotsView || ![dotsView isKindOfClass:[UIView class]]) return;
    if (!WBState.enabled || !WBTrafficLightsEnabled) return;

    @try {
        NSMutableArray<UIView *> *dots = [NSMutableArray array];
        // Collect direct or nested SBTopAffordanceDotView instances, sorted left-to-right by frame.origin.x
        Class dotCls = objc_getClass("SBTopAffordanceDotView");
        void (^collect)(UIView *, int) = nil;
        __block void (^weakCollect)(UIView *, int) = nil;
        collect = ^(UIView *v, int depth) {
            if (depth > 3) return;
            for (UIView *sub in v.subviews) {
                if ((dotCls && [sub isKindOfClass:dotCls]) ||
                    (sub.bounds.size.width > 1.5 && sub.bounds.size.width <= 14.0 &&
                     fabs(sub.bounds.size.width - sub.bounds.size.height) < 1.5)) {
                    [dots addObject:sub];
                } else {
                    weakCollect(sub, depth + 1);
                }
            }
        };
        weakCollect = collect;
        collect(dotsView, 0);

        if (dots.count != 3) return;

        [dots sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
            CGFloat ax = [a convertPoint:CGPointZero toView:dotsView].x;
            CGFloat bx = [b convertPoint:CGPointZero toView:dotsView].x;
            if (ax < bx) return NSOrderedAscending;
            if (ax > bx) return NSOrderedDescending;
            return NSOrderedSame;
        }];

        NSArray<UIColor *> *fills = @[
            [UIColor colorWithRed:1.00 green:0.37 blue:0.34 alpha:1.0], // Red (Close)
            [UIColor colorWithRed:1.00 green:0.74 blue:0.18 alpha:1.0], // Yellow (Minimize)
            [UIColor colorWithRed:0.16 green:0.79 blue:0.25 alpha:1.0], // Green (Full Screen / Tile)
        ];
        NSArray<UIColor *> *strokes = @[
            [UIColor colorWithRed:0.88 green:0.24 blue:0.21 alpha:0.9],
            [UIColor colorWithRed:0.87 green:0.60 blue:0.08 alpha:0.9],
            [UIColor colorWithRed:0.09 green:0.65 blue:0.17 alpha:0.9],
        ];

        for (NSUInteger i = 0; i < 3; i++) {
            UIView *d = dots[i];
            d.backgroundColor = fills[i];
            d.alpha = 1.0;
            d.tintColor = fills[i];
            CGFloat sz = MAX(d.bounds.size.width, 7.5);
            if (d.bounds.size.width < 7.5) {
                CGPoint c = d.center;
                d.bounds = CGRectMake(0, 0, sz, sz);
                d.center = c;
            }
            d.layer.cornerRadius = d.bounds.size.width * 0.5;
            d.layer.borderWidth = 0.5;
            d.layer.borderColor = strokes[i].CGColor;
            d.layer.masksToBounds = YES;
            // Remove any gray compositing filter Apple sets on dots so traffic lights stay vivid
            d.layer.compositingFilter = nil;
        }
    } @catch (NSException *e) { (void)e; }
}

static void hook_dotsLayoutSubviews(id selfObj, SEL _cmd) {
    if (orig_dotsLayoutSubviews) orig_dotsLayoutSubviews(selfObj, _cmd);
    WBStyleTrafficLights((UIView *)selfObj);
}

static void hook_dotsDidMoveToWindow(id selfObj, SEL _cmd) {
    if (orig_dotsDidMoveToWindow) orig_dotsDidMoveToWindow(selfObj, _cmd);
    WBStyleTrafficLights((UIView *)selfObj);
}

// One-time diagnostic dump of live SpringBoard Chamois & TopAffordance selectors for verification
static void WBDumpRuntimeOnce(void) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSMutableString *out = [NSMutableString stringWithFormat:@"WindowBoost %s on %s\n", WB_VERSION, WBModel];
        const char *classes[] = {
            "SBSwitcherChamoisLayoutAttributes",
            "SBSwitcherChamoisSettings",
            "SBAppSwitcherDefaults",
            "SBTopAffordanceViewController",
            "SBTopAffordanceDotsView",
            "SBTopAffordanceDotView",
        };
        for (size_t i = 0; i < sizeof(classes) / sizeof(classes[0]); i++) {
            Class cls = objc_getClass(classes[i]);
            [out appendFormat:@"\n[%s] %s\n", classes[i], cls ? "OK" : "MISSING"];
            if (!cls) continue;
            unsigned int n = 0;
            Method *ms = class_copyMethodList(cls, &n);
            for (unsigned int j = 0; j < n; j++) {
                [out appendFormat:@"  - %s\n", sel_getName(method_getName(ms[j]))];
            }
            free(ms);
        }
        [out writeToFile:@"/tmp/wb_runtime_dump.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
    });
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
        uint8_t *target = (uint8_t *)symBool;
        // Safely follow up to 2 unconditional ARM64 `b` tail-call hops (e.g. iOS 17 MGGetBoolAnswer stub)
        for (int hop = 0; hop < 2; hop++) {
            uint32_t i0 = *(const uint32_t *)target;
            int64_t off = WBDecodeARM64BranchOffset(i0);
            if (off == 0) break;
            target += off;
        }
        const uint32_t *insns = (const uint32_t *)target;
        if (WBIsSafeHookPrologue(insns[0], insns[1])) {
            hookFn((void *)target, (void *)hook_MGGetBoolAnswer, (void **)&orig_MGGetBoolAnswer);
        }
    }
}

static void WBInstallSpringBoardHooks(void) {
    // 1. Safe non-M Stage Manager unlock
    if (WBState.unlock_stage_manager) {
        Class plat = objc_getClass("SBPlatformController");
        if (plat) {
            Method m1 = class_getInstanceMethod(plat, sel_registerName("isChamoisSupported"));
            if (m1) orig_isChamoisSupported = (BOOL (*)(id, SEL))method_setImplementation(m1, (IMP)hook_isChamoisSupported);
            Method m2 = class_getInstanceMethod(plat, sel_registerName("isChamoisExternalDisplaySupported"));
            if (m2) orig_isChamoisExtSupported = (BOOL (*)(id, SEL))method_setImplementation(m2, (IMP)hook_isChamoisExtSupported);
        }
    }

    // 2. Silky 16pt Freeform Custom Window Resizing (strictly bounded by Apple's legal maxVal!)
    Class layout = objc_getClass("SBSwitcherChamoisLayoutAttributes");
    if (layout) {
        Method mSW = class_getInstanceMethod(layout, sel_registerName("setGridWidths:"));
        if (mSW) orig_setGridWidths = (void (*)(id, SEL, id))method_setImplementation(mSW, (IMP)hook_setGridWidths);
        Method mSH = class_getInstanceMethod(layout, sel_registerName("setGridHeights:"));
        if (mSH) orig_setGridHeights = (void (*)(id, SEL, id))method_setImplementation(mSH, (IMP)hook_setGridHeights);
        Method mGW = class_getInstanceMethod(layout, sel_registerName("gridWidths"));
        if (mGW) orig_gridWidths = (id (*)(id, SEL))method_setImplementation(mGW, (IMP)hook_gridWidths);
        Method mGH = class_getInstanceMethod(layout, sel_registerName("gridHeights"));
        if (mGH) orig_gridHeights = (id (*)(id, SEL))method_setImplementation(mGH, (IMP)hook_gridHeights);
        Method mMinG = class_getInstanceMethod(layout, sel_registerName("minimumWindowWidth"));
        if (mMinG) orig_minWindowWidth = (double (*)(id, SEL))method_setImplementation(mMinG, (IMP)hook_minWindowWidth);
        Method mMinS = class_getInstanceMethod(layout, sel_registerName("setMinimumWindowWidth:"));
        if (mMinS) orig_setMinWindowWidth = (void (*)(id, SEL, double))method_setImplementation(mMinS, (IMP)hook_setMinWindowWidth);
    }

    // 3. Preserve Stage Manager Left Recent-Apps Thumbnail Strip
    Class swDef = objc_getClass("SBAppSwitcherDefaults");
    if (swDef) {
        Method mH1 = class_getInstanceMethod(swDef, sel_registerName("chamoisHideStrips"));
        if (mH1) orig_chamoisHideStrips = (BOOL (*)(id, SEL))method_setImplementation(mH1, (IMP)hook_chamoisHideStrips);
        Method mH2 = class_getInstanceMethod(swDef, sel_registerName("isChamoisHideStripsEnabled"));
        if (mH2) orig_isChamoisHideStripsEnabled = (BOOL (*)(id, SEL))method_setImplementation(mH2, (IMP)hook_isChamoisHideStripsEnabled);
    }

    // 4. Native iPadOS 26/27 macOS Traffic Lights inside every window's SBTopAffordanceDotsView
    Class dotsCls = objc_getClass("SBTopAffordanceDotsView");
    if (dotsCls) {
        Method mL = class_getInstanceMethod(dotsCls, @selector(layoutSubviews));
        if (mL) orig_dotsLayoutSubviews = (void (*)(id, SEL))method_setImplementation(mL, (IMP)hook_dotsLayoutSubviews);
        Method mW = class_getInstanceMethod(dotsCls, @selector(didMoveToWindow));
        if (mW) orig_dotsDidMoveToWindow = (void (*)(id, SEL))method_setImplementation(mW, (IMP)hook_dotsDidMoveToWindow);
    }

    WBDumpRuntimeOnce();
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
        });
    }
}
