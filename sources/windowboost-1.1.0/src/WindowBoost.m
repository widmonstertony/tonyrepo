// WindowBoost.dylib 3.0.0: Authentic iPadOS 26/27 Windowing Experience on iPadOS 16 & 17.
// 1. iPadOS 26/27 Top-LEFT Liquid Glass Traffic Light Capsule (Close / Minimize / Maximize + Long-Press Tile Menu)
//    mounted natively inside every window's own header container (ZERO extra UIWindow -> 100% native z-order!),
//    replacing Apple's legacy top-center `...` 3-dot affordance.
// 2. True Freeform Custom Window Resizing + Live Content Reflow:
//    hooks SBDisplayItemLayoutGrid + SBSwitcherChamoisSettings + SBSwitcherChamoisLayoutAttributes (8pt aligned grid,
//    240x220 min) + wantsSceneResizesHostedContextForAppLayout = YES + rasterizeScaledApps = NO.
// 3. Persistent Left Recent-Apps Thumbnail Strip on BOTH M2 (16.1) & A10X (17.7.11):
//    hooks SBFullScreenContinuousExposeSwitcherModifier, SBChamoisOverlappingModel, SBChamoisOverlappingController,
//    SBContinuousExposeWindowDragDestinationSwitcherModifier, SBContinuousExposeWindowDragSwitcherModifier,
//    SBSwitcherChamoisSettings, SBSwitcherChamoisLayoutAttributes, and SBAppSwitcherDefaults.
// 4. Safe Non-M Stage Manager Unlocker (A10X iPadOS 17.7.11):
//    prologue-verified MGGetBoolAnswer / MGGetSInt32Answer / MGCopyAnswerWithError for qeaj75wk3HF4DwQ8qbIi7g.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import "Release.h"
#import "WindowBoostPolicy.h"

typedef void (*WBHookFn)(void *symbol, void *replace, void **result);
typedef Boolean (*WBMGGetBoolFn)(CFStringRef key);
typedef SInt32 (*WBMGGetSInt32Fn)(CFStringRef key, SInt32 defaultVal);
typedef CFPropertyListRef (*WBMGCopyWithErrFn)(CFStringRef key, CFDictionaryRef options, int *error);

static WBConfig WBState;
static BOOL WBLiquidGlassControlsEnabled = YES;
static BOOL WBKeepLeftStripEnabled = YES;
static char WBModel[64] = "unknown";

static const void *kWBPillAssocKey = &kWBPillAssocKey;

// Live telemetry counters
static atomic_int gStatMGBool = 0;
static atomic_int gStatMGInt = 0;
static atomic_int gStatMGCopyErr = 0;
static atomic_int gStatNearestSize = 0;
static atomic_int gStatLayoutGridNearest = 0;
static atomic_int gStatDragHideStrip = 0;
static atomic_int gStatGridW = 0;
static atomic_int gStatGridH = 0;
static atomic_int gStatLayoutAttrs = 0;
static atomic_int gStatStripPref = 0;
static atomic_int gStatStripOverlap = 0;
static atomic_int gStatLiquidPills = 0;

static WBMGGetBoolFn orig_MGGetBoolAnswer = NULL;
static WBMGGetSInt32Fn orig_MGGetSInt32Answer = NULL;
static WBMGCopyWithErrFn orig_MGCopyAnswerWithError = NULL;

// SBSwitcherChamoisSettings hooks
static id (*orig_settingsGridWidths)(id, SEL, double, double, double) = NULL;
static id (*orig_settingsGridHeights)(id, SEL, double, double, double) = NULL;
static CGSize (*orig_settingsNearestSize)(id, SEL, CGSize, id, id, CGRect) = NULL;
static CGSize (*orig_settingsMinDefSize)(id, SEL, CGRect, double) = NULL;
static BOOL (*orig_shouldPreferStripHidden)(id, SEL, id, long long) = NULL;
static id (*orig_layoutAttrsForBounds)(id, SEL, CGRect, CGRect, long long, double, double, BOOL, BOOL, BOOL, BOOL) = NULL;
static BOOL (*orig_rasterizeScaledApps)(id, SEL) = NULL;

// SBDisplayItemLayoutGrid hooks (true 8pt freeform custom resize + native FBSScene reflow!)
static CGSize (*orig_gridNearestProposed)(id, SEL, CGSize, CGRect, long long, id, double, id) = NULL;
static CGSize (*orig_gridMinSize)(id, SEL, CGRect, long long, id, double, id) = NULL;
static id (*orig_gridAllWidths)(id, SEL, CGRect, long long, id, double, id) = NULL;
static id (*orig_gridAllHeights)(id, SEL, CGRect, long long, id, double, id) = NULL;

// ContinuousExpose strip & live reflow hooks
static BOOL (*orig_dragExceedsWidthHideStrip)(id, SEL) = NULL;
static BOOL (*orig_dragWantsSceneResize)(id, SEL, id) = NULL;
static BOOL (*orig_dragMatchMoved)(id, SEL, long long, id) = NULL;
static BOOL (*orig_fsWantsSceneResize)(id, SEL, id) = NULL;
static BOOL (*orig_fsExceedsWidthHideStrip)(id, SEL) = NULL;
static double (*orig_fsStripProgress)(id, SEL) = NULL;
static BOOL (*orig_fsWantsHoverDismissStrip)(id, SEL) = NULL;
static double (*orig_modelWidthThreshold)(id, SEL) = NULL;
static void (*orig_modelSetWidthThreshold)(id, SEL, double) = NULL;
static double (*orig_ctrlWidthThreshold)(id, SEL, id, id, CGRect) = NULL;
static double (*orig_destWidthThreshold)(id, SEL) = NULL;
static atomic_int gStatFsStripProg = 0;

// SBSwitcherChamoisLayoutAttributes hooks
static void (*orig_setGridWidths)(id, SEL, id) = NULL;
static void (*orig_setGridHeights)(id, SEL, id) = NULL;
static id (*orig_gridWidths)(id, SEL) = NULL;
static id (*orig_gridHeights)(id, SEL) = NULL;
static double (*orig_minWindowWidth)(id, SEL) = NULL;
static void (*orig_setMinWindowWidth)(id, SEL, double) = NULL;
static CGSize (*orig_minDefWinSize)(id, SEL) = NULL;
static void (*orig_setMinDefWinSize)(id, SEL, CGSize) = NULL;
static BOOL (*orig_prefersStripHidden)(id, SEL) = NULL;
static void (*orig_setPrefersStripHidden)(id, SEL, BOOL) = NULL;
static BOOL (*orig_usesStripOverlap)(id, SEL) = NULL;
static void (*orig_setUsesStripOverlap)(id, SEL, BOOL) = NULL;
static double (*orig_maxWidthForOverlap)(id, SEL) = NULL;
static void (*orig_setMaxWidthForOverlap)(id, SEL, double) = NULL;

// SBAppSwitcherDefaults hooks
static BOOL (*orig_chamoisHideStrips)(id, SEL) = NULL;
static void (*orig_setChamoisHideStrips)(id, SEL, BOOL) = NULL;

// Top-left Liquid Glass Traffic Lights hooks (ONLY viewDidLoad + async attach; NEVER mutate ancestors in layoutSubviews!)
static void (*orig_topAffordanceViewDidLoad)(id, SEL) = NULL;

// Repair nil _iconController in SBRecentAppLayouts / SBAppSwitcherModel (iPadOS 16.1 M2 bug where
// early boot order leaves _iconController = nil, causing _filterRestrictedUnsupportedAndInvalidAppsFromRecents
// to drop EVERY app layout from Stage Manager left strip & swipe-up App Switcher!).
static void (*orig_recentsAddToFront)(id, SEL, id) = NULL;
static atomic_int gStatIconCtrlRepaired = 0;
static atomic_int gStatRecentsAfterAdd = 0;

static id WBFetchIconController(void) {
    Class icCls = objc_getClass("SBIconController");
    if (!icCls) return nil;
    if ([icCls respondsToSelector:sel_registerName("sharedInstanceIfExists")]) {
        id ic = ((id (*)(id, SEL))objc_msgSend)(icCls, sel_registerName("sharedInstanceIfExists"));
        if (ic) return ic;
    }
    if ([icCls respondsToSelector:sel_registerName("sharedInstance")]) {
        return ((id (*)(id, SEL))objc_msgSend)(icCls, sel_registerName("sharedInstance"));
    }
    return nil;
}

static void WBRepairIconControllerOnObject(id obj) {
    if (!obj) return;
    @try {
        Ivar iv = class_getInstanceVariable([obj class], "_iconController");
        if (!iv) return;
        id cur = object_getIvar(obj, iv);
        if (cur) return;
        id ic = WBFetchIconController();
        if (!ic) return;
        // KVC setValue:forKey: is 100% ARC-safe for both __strong and __weak ivars!
        [obj setValue:ic forKey:@"_iconController"];
        atomic_fetch_add(&gStatIconCtrlRepaired, 1);
    } @catch (NSException *e) { (void)e; }
}

static void WBRepairSwitcherIconControllers(void) {
    @try {
        Class coordCls = objc_getClass("SBMainSwitcherControllerCoordinator");
        id coord = (coordCls && [coordCls respondsToSelector:sel_registerName("sharedInstanceIfExists")])
            ? ((id (*)(id, SEL))objc_msgSend)(coordCls, sel_registerName("sharedInstanceIfExists"))
            : nil;
        if (!coord) return;
        Ivar mIv = class_getInstanceVariable([coord class], "_mainSwitcherModel");
        id model = mIv ? object_getIvar(coord, mIv) : nil;
        if (model) {
            WBRepairIconControllerOnObject(model);
            Ivar rIv = class_getInstanceVariable([model class], "_recents");
            id recents = rIv ? object_getIvar(model, rIv) : nil;
            if (recents) {
                WBRepairIconControllerOnObject(recents);
            }
        }
    } @catch (NSException *e) { (void)e; }
}

static void hook_recentsAddToFront(id selfObj, SEL _cmd, id layout) {
    WBRepairIconControllerOnObject(selfObj);
    if (orig_recentsAddToFront) orig_recentsAddToFront(selfObj, _cmd, layout);
    if ([selfObj respondsToSelector:sel_registerName("recents")]) {
        NSArray *b = ((id (*)(id, SEL))objc_msgSend)(selfObj, sel_registerName("recents"));
        atomic_store(&gStatRecentsAfterAdd, (int)b.count);
    }
}

static BOOL WBClassOwnsSelector(Class cls, SEL sel) {
    if (!cls || !sel) return NO;
    unsigned int n = 0;
    Method *ms = class_copyMethodList(cls, &n);
    BOOL owned = NO;
    for (unsigned int i = 0; i < n; i++) {
        if (method_getName(ms[i]) == sel) { owned = YES; break; }
    }
    free(ms);
    return owned;
}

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
    BOOL liquidGlass = YES;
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
    if ((v = getVal(@"LiquidGlassControls")) && [v respondsToSelector:@selector(boolValue)]) liquidGlass = [v boolValue];
    if ((v = getVal(@"KeepLeftStrip")) && [v respondsToSelector:@selector(boolValue)]) keepStrip = [v boolValue];
    WBState = WBNormalizeConfig(cfg);
    WBLiquidGlassControlsEnabled = liquidGlass;
    WBKeepLeftStripEnabled = keepStrip;
}

static void WBWriteStatsFile(void) {
    WBRepairSwitcherIconControllers();
    NSString *s = [NSString stringWithFormat:
        @"WindowBoost %s model=%s enabled=%d unlockSM=%d freeResize=%d keepStrip=%d liquidGlass=%d\n"
         "mgBool=%d mgInt=%d mgCopyErr=%d iconCtrlRepaired=%d recentsAfterAdd=%d\n"
         "nearestSize=%d layoutGridNearest=%d dragHideStrip=%d fsStripProg=%d gridW=%d gridH=%d layoutAttrs=%d stripPref=%d stripOverlap=%d liquidPills=%d\n",
        WB_VERSION, WBModel, WBState.enabled, WBState.unlock_stage_manager,
        WBState.free_resize_grid, WBKeepLeftStripEnabled, WBLiquidGlassControlsEnabled,
        atomic_load(&gStatMGBool), atomic_load(&gStatMGInt), atomic_load(&gStatMGCopyErr),
        atomic_load(&gStatIconCtrlRepaired), atomic_load(&gStatRecentsAfterAdd),
        atomic_load(&gStatNearestSize), atomic_load(&gStatLayoutGridNearest), atomic_load(&gStatDragHideStrip),
        atomic_load(&gStatFsStripProg),
        atomic_load(&gStatGridW), atomic_load(&gStatGridH),
        atomic_load(&gStatLayoutAttrs), atomic_load(&gStatStripPref), atomic_load(&gStatStripOverlap),
        atomic_load(&gStatLiquidPills)];
    [s writeToFile:@"/tmp/wb_live_stats.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];

    // Lightweight summary of SBMainSwitcherControllerCoordinator & SBRecentAppLayouts
    @try {
        Class coordCls = objc_getClass("SBMainSwitcherControllerCoordinator");
        id coord = (coordCls && [coordCls respondsToSelector:sel_registerName("sharedInstanceIfExists")])
            ? ((id (*)(id, SEL))objc_msgSend)(coordCls, sel_registerName("sharedInstanceIfExists"))
            : nil;
        NSUInteger pubCount = 0;
        if (coord && [coord respondsToSelector:sel_registerName("recentAppLayouts")]) {
            id r = ((id (*)(id, SEL))objc_msgSend)(coord, sel_registerName("recentAppLayouts"));
            if ([r isKindOfClass:[NSArray class]]) pubCount = [(NSArray *)r count];
        }
        id ic = WBFetchIconController();
        NSString *diag = [NSString stringWithFormat:@"model=%s ver=%s iconController=%@ recentAppLayouts=%lu repaired=%d\n",
                          WBModel, WB_VERSION, ic ? NSStringFromClass([ic class]) : @"nil",
                          (unsigned long)pubCount, atomic_load(&gStatIconCtrlRepaired)];
        [diag writeToFile:@"/tmp/wb_recents_diag.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
    } @catch (NSException *e) { (void)e; }
}

// --- 1. Safe Non-M Stage Manager Unlock ---
static Boolean hook_MGGetBoolAnswer(CFStringRef key) {
    if (WBState.enabled && WBState.unlock_stage_manager && key) {
        char buf[128];
        if (CFStringGetCString(key, buf, sizeof(buf), kCFStringEncodingUTF8)) {
            if (WBIsChamoisCapabilityKey(buf, WBState.unlock_external_display)) {
                atomic_fetch_add(&gStatMGBool, 1);
                return true;
            }
        }
    }
    return orig_MGGetBoolAnswer ? orig_MGGetBoolAnswer(key) : false;
}

static SInt32 hook_MGGetSInt32Answer(CFStringRef key, SInt32 defaultVal) {
    if (WBState.enabled && WBState.unlock_stage_manager && key) {
        char buf[128];
        if (CFStringGetCString(key, buf, sizeof(buf), kCFStringEncodingUTF8)) {
            if (WBIsChamoisCapabilityKey(buf, WBState.unlock_external_display)) {
                atomic_fetch_add(&gStatMGInt, 1);
                return 1;
            }
        }
    }
    return orig_MGGetSInt32Answer ? orig_MGGetSInt32Answer(key, defaultVal) : defaultVal;
}

static CFPropertyListRef hook_MGCopyAnswerWithError(CFStringRef key, CFDictionaryRef options, int *error) {
    if (WBState.enabled && WBState.unlock_stage_manager && key) {
        char buf[128];
        if (CFStringGetCString(key, buf, sizeof(buf), kCFStringEncodingUTF8)) {
            if (WBIsChamoisCapabilityKey(buf, WBState.unlock_external_display)) {
                atomic_fetch_add(&gStatMGCopyErr, 1);
                if (error) *error = 0;
                if (strcmp(buf, "qeaj75wk3HF4DwQ8qbIi7g") == 0 ||
                    strcmp(buf, "DeviceSupportsEnhancedMultitasking") == 0) {
                    return CFRetain((__bridge CFTypeRef)@(1));
                }
                return CFRetain(kCFBooleanTrue);
            }
        }
    }
    return orig_MGCopyAnswerWithError ? orig_MGCopyAnswerWithError(key, options, error) : NULL;
}

// --- 2. True Freeform Custom Window Resizing + Live Content Reflow ---
static NSArray<NSNumber *> *WBBuildFreeformSteps(NSArray *orig, double minVal) {
    if (!WBState.enabled || !WBState.free_resize_grid ||
        ![orig isKindOfClass:[NSArray class]] || orig.count < 1) {
        return orig;
    }
    double maxVal = 0.0;
    NSMutableSet<NSNumber *> *vals = [NSMutableSet set];
    for (id n in orig) {
        if ([n respondsToSelector:@selector(doubleValue)]) {
            double v = [n doubleValue];
            if (v > maxVal) maxVal = v;
            if (v >= 180.0) [vals addObject:@(round(v))];
        }
    }
    if (maxVal < 320.0) return orig;

    const double stride = 8.0;
    for (double x = minVal; x < maxVal - 2.0; x += stride) {
        [vals addObject:@(round(x))];
    }
    [vals addObject:@(round(maxVal))];
    return [[vals allObjects] sortedArrayUsingSelector:@selector(compare:)];
}

static id hook_settingsGridWidths(id selfObj, SEL _cmd, double safeW, double minW, double spacing) {
    id orig = orig_settingsGridWidths ? orig_settingsGridWidths(selfObj, _cmd, safeW, minW, spacing) : nil;
    atomic_fetch_add(&gStatGridW, 1);
    return WBBuildFreeformSteps(orig, 240.0);
}

static id hook_settingsGridHeights(id selfObj, SEL _cmd, double safeH, double minH, double spacing) {
    id orig = orig_settingsGridHeights ? orig_settingsGridHeights(selfObj, _cmd, safeH, minH, spacing) : nil;
    atomic_fetch_add(&gStatGridH, 1);
    return WBBuildFreeformSteps(orig, 220.0);
}

static CGSize hook_settingsNearestSize(id selfObj, SEL _cmd, CGSize size, id widths, id heights, CGRect bounds) {
    CGSize orig = orig_settingsNearestSize ? orig_settingsNearestSize(selfObj, _cmd, size, widths, heights, bounds) : size;
    atomic_fetch_add(&gStatNearestSize, 1);
    if (!WBState.enabled || !WBState.free_resize_grid) return orig;

    double maxW = bounds.size.width > 300.0 ? bounds.size.width : orig.width;
    double maxH = bounds.size.height > 300.0 ? bounds.size.height : orig.height;
    if ([widths isKindOfClass:[NSArray class]] && [(NSArray *)widths count] > 0) {
        double lastW = [[(NSArray *)widths lastObject] doubleValue];
        if (lastW > 300.0) maxW = lastW;
    }
    if ([heights isKindOfClass:[NSArray class]] && [(NSArray *)heights count] > 0) {
        double lastH = [[(NSArray *)heights lastObject] doubleValue];
        if (lastH > 300.0) maxH = lastH;
    }
    double w = round(size.width / 8.0) * 8.0;
    double h = round(size.height / 8.0) * 8.0;
    if (w < 240.0) w = 240.0;
    if (w > maxW) w = maxW;
    if (h < 220.0) h = 220.0;
    if (h > maxH) h = maxH;
    return CGSizeMake(w, h);
}

static CGSize hook_settingsMinDefSize(id selfObj, SEL _cmd, CGRect bounds, double stripW) {
    CGSize orig = orig_settingsMinDefSize ? orig_settingsMinDefSize(selfObj, _cmd, bounds, stripW) : CGSizeMake(320, 320);
    if (WBState.enabled && WBState.free_resize_grid) {
        return CGSizeMake(MIN(orig.width, 240.0), MIN(orig.height, 220.0));
    }
    return orig;
}

static CGSize hook_gridNearestProposed(
    id selfObj, SEL _cmd,
    CGSize proposed,
    CGRect bounds,
    long long contentOrientation,
    id restrictionInfo,
    double screenScale,
    id chamoisAttrs
) {
    CGSize orig = orig_gridNearestProposed
        ? orig_gridNearestProposed(selfObj, _cmd, proposed, bounds, contentOrientation, restrictionInfo, screenScale, chamoisAttrs)
        : proposed;
    atomic_fetch_add(&gStatLayoutGridNearest, 1);
    if (!WBState.enabled || !WBState.free_resize_grid) return orig;

    double maxW = bounds.size.width > 300.0 ? bounds.size.width : orig.width;
    double maxH = bounds.size.height > 300.0 ? bounds.size.height : orig.height;
    SEL maxSel = sel_registerName("maxGridSizeForBounds:contentOrientation:layoutRestrictionInfo:screenScale:chamoisLayoutAttributes:");
    if ([selfObj respondsToSelector:maxSel]) {
        CGSize maxSz = ((CGSize (*)(id, SEL, CGRect, long long, id, double, id))objc_msgSend)(
            selfObj, maxSel, bounds, contentOrientation, restrictionInfo, screenScale, chamoisAttrs);
        if (maxSz.width > 300.0) maxW = maxSz.width;
        if (maxSz.height > 260.0) maxH = maxSz.height;
    }
    double w = round(proposed.width / 8.0) * 8.0;
    double h = round(proposed.height / 8.0) * 8.0;
    if (w < 240.0) w = 240.0;
    if (w > maxW) w = maxW;
    if (h < 220.0) h = 220.0;
    if (h > maxH) h = maxH;
    return CGSizeMake(w, h);
}

static CGSize hook_gridMinSize(
    id selfObj, SEL _cmd,
    CGRect bounds,
    long long contentOrientation,
    id restrictionInfo,
    double screenScale,
    id chamoisAttrs
) {
    CGSize orig = orig_gridMinSize
        ? orig_gridMinSize(selfObj, _cmd, bounds, contentOrientation, restrictionInfo, screenScale, chamoisAttrs)
        : CGSizeMake(320, 320);
    if (WBState.enabled && WBState.free_resize_grid) {
        return CGSizeMake(MIN(orig.width, 240.0), MIN(orig.height, 220.0));
    }
    return orig;
}

static id hook_gridAllWidths(
    id selfObj, SEL _cmd,
    CGRect bounds,
    long long contentOrientation,
    id restrictionInfo,
    double screenScale,
    id chamoisAttrs
) {
    id orig = orig_gridAllWidths
        ? orig_gridAllWidths(selfObj, _cmd, bounds, contentOrientation, restrictionInfo, screenScale, chamoisAttrs)
        : nil;
    return WBBuildFreeformSteps(orig, 240.0);
}

static id hook_gridAllHeights(
    id selfObj, SEL _cmd,
    CGRect bounds,
    long long contentOrientation,
    id restrictionInfo,
    double screenScale,
    id chamoisAttrs
) {
    id orig = orig_gridAllHeights
        ? orig_gridAllHeights(selfObj, _cmd, bounds, contentOrientation, restrictionInfo, screenScale, chamoisAttrs)
        : nil;
    return WBBuildFreeformSteps(orig, 220.0);
}

static BOOL hook_dragExceedsWidthHideStrip(id selfObj, SEL _cmd) {
    atomic_fetch_add(&gStatDragHideStrip, 1);
    if (WBState.enabled && WBKeepLeftStripEnabled) return NO;
    return orig_dragExceedsWidthHideStrip ? orig_dragExceedsWidthHideStrip(selfObj, _cmd) : NO;
}

static BOOL hook_dragWantsSceneResize(id selfObj, SEL _cmd, id appLayout) {
    if (WBState.enabled && WBState.free_resize_grid) return YES;
    return orig_dragWantsSceneResize ? orig_dragWantsSceneResize(selfObj, _cmd, appLayout) : YES;
}

static BOOL hook_dragMatchMoved(id selfObj, SEL _cmd, long long role, id appLayout) {
    if (WBState.enabled && WBState.free_resize_grid) return YES;
    return orig_dragMatchMoved ? orig_dragMatchMoved(selfObj, _cmd, role, appLayout) : YES;
}

static BOOL hook_fsWantsSceneResize(id selfObj, SEL _cmd, id appLayout) {
    if (WBState.enabled && WBState.free_resize_grid) return YES;
    return orig_fsWantsSceneResize ? orig_fsWantsSceneResize(selfObj, _cmd, appLayout) : YES;
}

static BOOL hook_rasterizeScaledApps(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBState.free_resize_grid) return NO;
    return orig_rasterizeScaledApps ? orig_rasterizeScaledApps(selfObj, _cmd) : NO;
}

// --- 3. Persistent Left Recent-Apps Thumbnail Strip ---
static BOOL hook_fsExceedsWidthHideStrip(id selfObj, SEL _cmd) {
    atomic_fetch_add(&gStatDragHideStrip, 1);
    if (WBState.enabled && WBKeepLeftStripEnabled) return NO;
    return orig_fsExceedsWidthHideStrip ? orig_fsExceedsWidthHideStrip(selfObj, _cmd) : NO;
}

static double hook_fsStripProgress(id selfObj, SEL _cmd) {
    atomic_fetch_add(&gStatFsStripProg, 1);
    if (WBState.enabled && WBKeepLeftStripEnabled) return 1.0;
    return orig_fsStripProgress ? orig_fsStripProgress(selfObj, _cmd) : 1.0;
}

static BOOL hook_fsWantsHoverDismissStrip(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBKeepLeftStripEnabled) return NO;
    return orig_fsWantsHoverDismissStrip ? orig_fsWantsHoverDismissStrip(selfObj, _cmd) : NO;
}

static double hook_modelWidthThreshold(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBKeepLeftStripEnabled) return 9999.0;
    return orig_modelWidthThreshold ? orig_modelWidthThreshold(selfObj, _cmd) : 9999.0;
}

static void hook_modelSetWidthThreshold(id selfObj, SEL _cmd, double w) {
    if (WBState.enabled && WBKeepLeftStripEnabled) w = 9999.0;
    if (orig_modelSetWidthThreshold) orig_modelSetWidthThreshold(selfObj, _cmd, w);
}

static double hook_ctrlWidthThreshold(id selfObj, SEL _cmd, id model, id attrs, CGRect bounds) {
    if (WBState.enabled && WBKeepLeftStripEnabled) return 9999.0;
    return orig_ctrlWidthThreshold ? orig_ctrlWidthThreshold(selfObj, _cmd, model, attrs, bounds) : 9999.0;
}

static double hook_destWidthThreshold(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBKeepLeftStripEnabled) return 9999.0;
    return orig_destWidthThreshold ? orig_destWidthThreshold(selfObj, _cmd) : 9999.0;
}

static void hook_setGridWidths(id selfObj, SEL _cmd, id widths) {
    if (orig_setGridWidths) orig_setGridWidths(selfObj, _cmd, WBBuildFreeformSteps(widths, 240.0));
}

static void hook_setGridHeights(id selfObj, SEL _cmd, id heights) {
    if (orig_setGridHeights) orig_setGridHeights(selfObj, _cmd, WBBuildFreeformSteps(heights, 220.0));
}

static id hook_gridWidths(id selfObj, SEL _cmd) {
    id orig = orig_gridWidths ? orig_gridWidths(selfObj, _cmd) : nil;
    return WBBuildFreeformSteps(orig, 240.0);
}

static id hook_gridHeights(id selfObj, SEL _cmd) {
    id orig = orig_gridHeights ? orig_gridHeights(selfObj, _cmd) : nil;
    return WBBuildFreeformSteps(orig, 220.0);
}

static double hook_minWindowWidth(id selfObj, SEL _cmd) {
    double orig = orig_minWindowWidth ? orig_minWindowWidth(selfObj, _cmd) : 320.0;
    if (WBState.enabled && WBState.free_resize_grid && orig > 240.0) return 240.0;
    return orig;
}

static void hook_setMinWindowWidth(id selfObj, SEL _cmd, double w) {
    if (WBState.enabled && WBState.free_resize_grid && w > 240.0) w = 240.0;
    if (orig_setMinWindowWidth) orig_setMinWindowWidth(selfObj, _cmd, w);
}

static CGSize hook_minDefWinSize(id selfObj, SEL _cmd) {
    CGSize orig = orig_minDefWinSize ? orig_minDefWinSize(selfObj, _cmd) : CGSizeMake(320, 320);
    if (WBState.enabled && WBState.free_resize_grid) {
        return CGSizeMake(MIN(orig.width, 240.0), MIN(orig.height, 220.0));
    }
    return orig;
}

static void hook_setMinDefWinSize(id selfObj, SEL _cmd, CGSize sz) {
    if (WBState.enabled && WBState.free_resize_grid) {
        sz = CGSizeMake(MIN(sz.width, 240.0), MIN(sz.height, 220.0));
    }
    if (orig_setMinDefWinSize) orig_setMinDefWinSize(selfObj, _cmd, sz);
}

static BOOL hook_chamoisHideStrips(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBKeepLeftStripEnabled) return NO;
    return orig_chamoisHideStrips ? orig_chamoisHideStrips(selfObj, _cmd) : NO;
}

static void hook_setChamoisHideStrips(id selfObj, SEL _cmd, BOOL hide) {
    if (WBState.enabled && WBKeepLeftStripEnabled) hide = NO;
    if (orig_setChamoisHideStrips) orig_setChamoisHideStrips(selfObj, _cmd, hide);
}

static BOOL hook_shouldPreferStripHidden(id selfObj, SEL _cmd, id scene, long long orient) {
    atomic_fetch_add(&gStatStripPref, 1);
    if (WBState.enabled && WBKeepLeftStripEnabled) return NO;
    return orig_shouldPreferStripHidden ? orig_shouldPreferStripHidden(selfObj, _cmd, scene, orient) : NO;
}

static BOOL hook_prefersStripHidden(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBKeepLeftStripEnabled) return NO;
    return orig_prefersStripHidden ? orig_prefersStripHidden(selfObj, _cmd) : NO;
}

static void hook_setPrefersStripHidden(id selfObj, SEL _cmd, BOOL hidden) {
    if (WBState.enabled && WBKeepLeftStripEnabled) hidden = NO;
    if (orig_setPrefersStripHidden) orig_setPrefersStripHidden(selfObj, _cmd, hidden);
}

static BOOL hook_usesStripOverlap(id selfObj, SEL _cmd) {
    atomic_fetch_add(&gStatStripOverlap, 1);
    if (WBState.enabled && WBKeepLeftStripEnabled) return YES;
    return orig_usesStripOverlap ? orig_usesStripOverlap(selfObj, _cmd) : NO;
}

static void hook_setUsesStripOverlap(id selfObj, SEL _cmd, BOOL overlap) {
    if (WBState.enabled && WBKeepLeftStripEnabled) overlap = YES;
    if (orig_setUsesStripOverlap) orig_setUsesStripOverlap(selfObj, _cmd, overlap);
}

static double hook_maxWidthForOverlap(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBKeepLeftStripEnabled) return 9999.0;
    return orig_maxWidthForOverlap ? orig_maxWidthForOverlap(selfObj, _cmd) : 9999.0;
}

static void hook_setMaxWidthForOverlap(id selfObj, SEL _cmd, double w) {
    if (WBState.enabled && WBKeepLeftStripEnabled) w = 9999.0;
    if (orig_setMaxWidthForOverlap) orig_setMaxWidthForOverlap(selfObj, _cmd, w);
}

static id hook_layoutAttrsForBounds(
    id selfObj, SEL _cmd,
    CGRect containerBounds,
    CGRect nativePixelBounds,
    long long orient,
    double dockHeight,
    double statusBarHeight,
    BOOL requiresFullScreen,
    BOOL prefersStripHidden,
    BOOL prefersDockHidden,
    BOOL isEmbeddedDisplay
) {
    atomic_fetch_add(&gStatLayoutAttrs, 1);
    if (WBState.enabled && WBKeepLeftStripEnabled) {
        prefersStripHidden = NO;
    }
    id attrs = orig_layoutAttrsForBounds
        ? orig_layoutAttrsForBounds(selfObj, _cmd, containerBounds, nativePixelBounds, orient,
                                    dockHeight, statusBarHeight, requiresFullScreen,
                                    prefersStripHidden, prefersDockHidden, isEmbeddedDisplay)
        : nil;
    if (attrs && WBState.enabled) {
        @try {
            if (WBKeepLeftStripEnabled) {
                if ([attrs respondsToSelector:@selector(setPrefersStripHidden:)]) {
                    ((void (*)(id, SEL, BOOL))objc_msgSend)(attrs, @selector(setPrefersStripHidden:), NO);
                }
                if ([attrs respondsToSelector:@selector(setUsesStripAreaForOverlapping:)]) {
                    ((void (*)(id, SEL, BOOL))objc_msgSend)(attrs, @selector(setUsesStripAreaForOverlapping:), YES);
                }
                if ([attrs respondsToSelector:@selector(setMaximumWindowWidthForOverlapping:)]) {
                    ((void (*)(id, SEL, double))objc_msgSend)(attrs, @selector(setMaximumWindowWidthForOverlapping:), 9999.0);
                }
            }
            if (WBState.free_resize_grid) {
                if ([attrs respondsToSelector:@selector(setMinimumWindowWidth:)]) {
                    ((void (*)(id, SEL, double))objc_msgSend)(attrs, @selector(setMinimumWindowWidth:), 240.0);
                }
                if ([attrs respondsToSelector:@selector(setMinimumDefaultWindowSize:)]) {
                    ((void (*)(id, SEL, CGSize))objc_msgSend)(attrs, @selector(setMinimumDefaultWindowSize:), CGSizeMake(240.0, 220.0));
                }
                if ([attrs respondsToSelector:@selector(gridWidths)] && [attrs respondsToSelector:@selector(setGridWidths:)]) {
                    id gw = ((id (*)(id, SEL))objc_msgSend)(attrs, @selector(gridWidths));
                    if (gw) ((void (*)(id, SEL, id))objc_msgSend)(attrs, @selector(setGridWidths:), WBBuildFreeformSteps(gw, 240.0));
                }
                if ([attrs respondsToSelector:@selector(gridHeights)] && [attrs respondsToSelector:@selector(setGridHeights:)]) {
                    id gh = ((id (*)(id, SEL))objc_msgSend)(attrs, @selector(gridHeights));
                    if (gh) ((void (*)(id, SEL, id))objc_msgSend)(attrs, @selector(setGridHeights:), WBBuildFreeformSteps(gh, 220.0));
                }
            }
        } @catch (NSException *e) { (void)e; }
    }
    return attrs;
}

// --- 4. Authentic iPadOS 26/27 Top-LEFT Liquid Glass Traffic Light Capsule ---
// Mounted natively inside each window's own header view (ZERO extra UIWindow!),
// replacing the ugly legacy top-center `...` dots with real Red/Yellow/Green macOS controls
// wired directly to SBTopAffordanceViewController's native close/minimize/maximize/split UIActions!
static void WBInvokeAffordanceAction(id vc, const char *selName, id sender) {
    if (!vc || !selName) return;
    @try {
        SEL sel = sel_registerName(selName);
        if (![vc respondsToSelector:sel]) return;
        id action = ((id (*)(id, SEL))objc_msgSend)(vc, sel);
        if ([action isKindOfClass:[UIAction class]]) {
            [(UIAction *)action performWithSender:sender target:nil];
        }
    } @catch (NSException *e) { (void)e; }
}

@interface WBLiquidTrafficPillView : UIView <UIContextMenuInteractionDelegate>
@property (nonatomic, weak) UIViewController *affordanceVC;
@property (nonatomic, strong) UIVisualEffectView *glassView;
@end

@implementation WBLiquidTrafficPillView

- (instancetype)initWithAffordanceVC:(UIViewController *)vc {
    self = [super initWithFrame:CGRectMake(12.0, 8.0, 68.0, 24.0)];
    if (self) {
        _affordanceVC = vc;
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = YES;
        self.autoresizingMask = UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleBottomMargin;

        // Soft Liquid Glass ambient shadow
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.16f;
        self.layer.shadowRadius = 7.0f;
        self.layer.shadowOffset = CGSizeMake(0.0, 2.0);

        // Frosted Liquid Glass capsule
        UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
        UIVisualEffectView *gv = [[UIVisualEffectView alloc] initWithEffect:blur];
        gv.frame = self.bounds;
        gv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        gv.layer.cornerRadius = 12.0;
        gv.layer.masksToBounds = YES;
        gv.layer.borderWidth = 0.65;
        gv.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.38].CGColor;
        gv.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
        [self addSubview:gv];
        _glassView = gv;

        // 3 tactile macOS / iPadOS 26 traffic light circles: Red (Close), Yellow (Minimize), Green (Zoom/Tile)
        NSArray<UIColor *> *fills = @[
            [UIColor colorWithRed:1.00 green:0.37 blue:0.34 alpha:1.0],
            [UIColor colorWithRed:1.00 green:0.74 blue:0.18 alpha:1.0],
            [UIColor colorWithRed:0.16 green:0.79 blue:0.25 alpha:1.0],
        ];
        NSArray<UIColor *> *borders = @[
            [UIColor colorWithRed:0.84 green:0.22 blue:0.19 alpha:0.55],
            [UIColor colorWithRed:0.84 green:0.58 blue:0.06 alpha:0.55],
            [UIColor colorWithRed:0.09 green:0.62 blue:0.16 alpha:0.55],
        ];
        SEL actions[3] = { @selector(onRedTap:), @selector(onYellowTap:), @selector(onGreenTap:) };

        const CGFloat dotSize = 12.0;
        const CGFloat startX = 9.0;
        const CGFloat spacing = 19.0;
        for (NSUInteger i = 0; i < 3; i++) {
            CGFloat cx = startX + i * spacing + dotSize * 0.5;
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
            btn.frame = CGRectMake(cx - 10.0, 0.0, 20.0, 24.0);
            btn.tag = (NSInteger)i;
            [btn addTarget:self action:actions[i] forControlEvents:UIControlEventTouchUpInside];
            [btn addTarget:self action:@selector(onBtnDown:) forControlEvents:UIControlEventTouchDown];
            [btn addTarget:self action:@selector(onBtnUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];

            UIView *circle = [[UIView alloc] initWithFrame:CGRectMake((20.0 - dotSize) * 0.5, (24.0 - dotSize) * 0.5, dotSize, dotSize)];
            circle.userInteractionEnabled = NO;
            circle.backgroundColor = fills[i];
            circle.layer.cornerRadius = dotSize * 0.5;
            circle.layer.borderWidth = 0.55;
            circle.layer.borderColor = borders[i].CGColor;
            circle.tag = 99;
            [btn addSubview:circle];
            [gv.contentView addSubview:btn];
        }

        // Long-press anywhere on the capsule -> iPadOS 26/27 Split & Tile Context Menu!
        UIContextMenuInteraction *menuInteraction = [[UIContextMenuInteraction alloc] initWithDelegate:self];
        [self addInteraction:menuInteraction];
    }
    return self;
}

- (void)onBtnDown:(UIButton *)btn {
    UIView *c = [btn viewWithTag:99];
    [UIView animateWithDuration:0.10 animations:^{
        c.transform = CGAffineTransformMakeScale(0.84, 0.84);
        c.alpha = 0.82;
    }];
}

- (void)onBtnUp:(UIButton *)btn {
    UIView *c = [btn viewWithTag:99];
    [UIView animateWithDuration:0.18 delay:0 usingSpringWithDamping:0.65 initialSpringVelocity:0.5 options:0 animations:^{
        c.transform = CGAffineTransformIdentity;
        c.alpha = 1.0;
    } completion:nil];
}

- (void)onRedTap:(UIButton *)sender {
    WBInvokeAffordanceAction(self.affordanceVC, "closeAction", sender);
}

- (void)onYellowTap:(UIButton *)sender {
    WBInvokeAffordanceAction(self.affordanceVC, "removeFromSetAction", sender);
}

- (void)onGreenTap:(UIButton *)sender {
    id vc = self.affordanceVC;
    if (!vc) return;
    if ([vc respondsToSelector:sel_registerName("maximizationAction")]) {
        id act = ((id (*)(id, SEL))objc_msgSend)(vc, sel_registerName("maximizationAction"));
        if ([act isKindOfClass:[UIAction class]]) {
            [(UIAction *)act performWithSender:sender target:nil];
            return;
        }
    }
    WBInvokeAffordanceAction(vc, "fullScreenAction", sender);
}

- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction
                        configurationForMenuAtLocation:(CGPoint)location {
    (void)interaction; (void)location;
    __weak typeof(self) weakSelf = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
        (void)suggestedActions;
        NSMutableArray<UIAction *> *items = [NSMutableArray array];
        [items addObject:[UIAction actionWithTitle:@"最大化 / 还原"
                                             image:[UIImage systemImageNamed:@"arrow.up.left.and.arrow.down.right"]
                                        identifier:nil
                                           handler:^(__kindof UIAction *a) {
            (void)a;
            [weakSelf onGreenTap:nil];
        }]];
        [items addObject:[UIAction actionWithTitle:@"进入全屏"
                                             image:[UIImage systemImageNamed:@"rectangle.inset.filled"]
                                        identifier:nil
                                           handler:^(__kindof UIAction *a) {
            (void)a;
            WBInvokeAffordanceAction(weakSelf.affordanceVC, "fullScreenAction", nil);
        }]];
        [items addObject:[UIAction actionWithTitle:@"移至左侧分屏"
                                             image:[UIImage systemImageNamed:@"rectangle.lefthalf.inset.filled"]
                                        identifier:nil
                                           handler:^(__kindof UIAction *a) {
            (void)a;
            WBInvokeAffordanceAction(weakSelf.affordanceVC, "primarySplitAction", nil);
        }]];
        [items addObject:[UIAction actionWithTitle:@"移至右侧分屏"
                                             image:[UIImage systemImageNamed:@"rectangle.righthalf.inset.filled"]
                                        identifier:nil
                                           handler:^(__kindof UIAction *a) {
            (void)a;
            WBInvokeAffordanceAction(weakSelf.affordanceVC, "sideSplitAction", nil);
        }]];
        [items addObject:[UIAction actionWithTitle:@"最小化到左侧栏"
                                             image:[UIImage systemImageNamed:@"minus.circle"]
                                        identifier:nil
                                           handler:^(__kindof UIAction *a) {
            (void)a;
            WBInvokeAffordanceAction(weakSelf.affordanceVC, "removeFromSetAction", nil);
        }]];
        UIAction *closeAct = [UIAction actionWithTitle:@"关闭窗口"
                                                 image:[UIImage systemImageNamed:@"xmark.circle"]
                                            identifier:nil
                                               handler:^(__kindof UIAction *a) {
            (void)a;
            WBInvokeAffordanceAction(weakSelf.affordanceVC, "closeAction", nil);
        }];
        closeAct.attributes = UIMenuElementAttributesDestructive;
        [items addObject:closeAct];
        return [UIMenu menuWithTitle:@"窗口控制" children:items];
    }];
}

@end

static void WBAttachLiquidGlassControls(UIViewController *vc, UIView *dotsView) {
    if (!vc || !vc.view) return;
    if (!WBState.enabled || !WBLiquidGlassControlsEnabled) {
        WBLiquidTrafficPillView *old = objc_getAssociatedObject(vc, kWBPillAssocKey);
        if (old) { [old removeFromSuperview]; objc_setAssociatedObject(vc, kWBPillAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        if (dotsView) { dotsView.alpha = 1.0; dotsView.userInteractionEnabled = YES; }
        return;
    }

    @try {
        if (!dotsView && [vc respondsToSelector:sel_registerName("dotsView")]) {
            dotsView = ((id (*)(id, SEL))objc_msgSend)(vc, sel_registerName("dotsView"));
        }
        if (dotsView) {
            dotsView.alpha = 0.0;
            dotsView.userInteractionEnabled = NO;
        }

        // Attach ONCE inside vc.view with high zPosition (ZERO ancestor mutation, ZERO layoutSubviews recursion!)
        UIView *host = vc.view;
        if (!host) return;

        WBLiquidTrafficPillView *pill = objc_getAssociatedObject(vc, kWBPillAssocKey);
        if (!pill) {
            pill = [[WBLiquidTrafficPillView alloc] initWithAffordanceVC:vc];
            pill.layer.zPosition = 999.0;
            objc_setAssociatedObject(vc, kWBPillAssocKey, pill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            atomic_fetch_add(&gStatLiquidPills, 1);
        }
        if (pill.superview != host) {
            [host addSubview:pill];
        }
        // Position cleanly at top-left of vc.view (using safe inset below status bar)
        CGFloat pillY = 10.0;
        if (dotsView && dotsView.superview) {
            CGRect dr = [dotsView.superview convertRect:dotsView.frame toView:host];
            if (dr.size.height > 1.0 && dr.origin.y >= 0.0 && dr.origin.y < 120.0) {
                pillY = MAX(6.0, round(CGRectGetMidY(dr) - 12.0));
            }
        }
        pill.frame = CGRectMake(14.0, pillY, 68.0, 24.0);
        pill.hidden = NO;
        pill.alpha = 1.0;
    } @catch (NSException *e) { (void)e; }
}

static void hook_topAffordanceViewDidLoad(id selfObj, SEL _cmd) {
    if (orig_topAffordanceViewDidLoad) orig_topAffordanceViewDidLoad(selfObj, _cmd);
    __weak UIViewController *weakVC = (UIViewController *)selfObj;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (weakVC) WBAttachLiquidGlassControls(weakVC, nil);
    });
}

static void WBHookMGSymbolSafely(WBHookFn hookFn, void *mg, const char *symName, void *replacement, void **origOut) {
    void *sym = dlsym(mg, symName);
    if (!sym) return;
    uint8_t *target = (uint8_t *)sym;
    for (int hop = 0; hop < 2; hop++) {
        uint32_t i0 = *(const uint32_t *)target;
        int64_t off = WBDecodeARM64BranchOffset(i0);
        if (off == 0) break;
        target += off;
    }
    const uint32_t *insns = (const uint32_t *)target;
    if (WBIsSafeHookPrologue(insns[0], insns[1])) {
        hookFn((void *)target, replacement, origOut);
    }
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
    WBHookMGSymbolSafely(hookFn, mg, "MGGetBoolAnswer", (void *)hook_MGGetBoolAnswer, (void **)&orig_MGGetBoolAnswer);
    WBHookMGSymbolSafely(hookFn, mg, "MGGetSInt32Answer", (void *)hook_MGGetSInt32Answer, (void **)&orig_MGGetSInt32Answer);
    WBHookMGSymbolSafely(hookFn, mg, "MGCopyAnswerWithError", (void *)hook_MGCopyAnswerWithError, (void **)&orig_MGCopyAnswerWithError);
}

static void WBInstallSpringBoardHooks(void) {
    // 1. SBSwitcherChamoisSettings: Freeform 8pt grid + live reflow + keep left strip
    Class chSettings = objc_getClass("SBSwitcherChamoisSettings");
    if (chSettings) {
        Method mGW = class_getInstanceMethod(chSettings, sel_registerName("_gridWidthsForSafeWidth:minimumWidth:stageInterItemSpacing:"));
        if (mGW && method_getNumberOfArguments(mGW) == 5) {
            orig_settingsGridWidths = (id (*)(id, SEL, double, double, double))method_setImplementation(mGW, (IMP)hook_settingsGridWidths);
        }
        Method mGH = class_getInstanceMethod(chSettings, sel_registerName("_gridHeightsForSafeHeight:minimumHeight:stageInterItemSpacing:"));
        if (mGH && method_getNumberOfArguments(mGH) == 5) {
            orig_settingsGridHeights = (id (*)(id, SEL, double, double, double))method_setImplementation(mGH, (IMP)hook_settingsGridHeights);
        }
        Method mNS = class_getInstanceMethod(chSettings, sel_registerName("_nearestGridSizeForSize:gridWidths:gridHeights:bounds:"));
        if (mNS && method_getNumberOfArguments(mNS) == 6) {
            char ret[32] = {0};
            method_getReturnType(mNS, ret, sizeof(ret));
            if (strstr(ret, "CGSize") || strstr(ret, "dd")) {
                orig_settingsNearestSize = (CGSize (*)(id, SEL, CGSize, id, id, CGRect))method_setImplementation(mNS, (IMP)hook_settingsNearestSize);
            }
        }
        Method mMD = class_getInstanceMethod(chSettings, sel_registerName("_minimumDefaultWindowSizeForContainerBounds:stripWidth:"));
        if (mMD && method_getNumberOfArguments(mMD) == 4) {
            char ret[32] = {0};
            method_getReturnType(mMD, ret, sizeof(ret));
            if (strstr(ret, "CGSize") || strstr(ret, "dd")) {
                orig_settingsMinDefSize = (CGSize (*)(id, SEL, CGRect, double))method_setImplementation(mMD, (IMP)hook_settingsMinDefSize);
            }
        }
        Method mSH = class_getInstanceMethod(chSettings, sel_registerName("_shouldPreferStripHiddenForWindowScene:interfaceOrientation:"));
        if (mSH && method_getNumberOfArguments(mSH) == 4) {
            orig_shouldPreferStripHidden = (BOOL (*)(id, SEL, id, long long))method_setImplementation(mSH, (IMP)hook_shouldPreferStripHidden);
        }
        Method mLA = class_getInstanceMethod(chSettings, sel_registerName("layoutAttributesForContainerBounds:nativeContainerReferencePixelBounds:interfaceOrientation:floatingDockHeight:statusBarHeight:requiresFullScreen:prefersStripHidden:prefersDockHidden:isEmbeddedDisplay:"));
        if (mLA && method_getNumberOfArguments(mLA) == 11) {
            char ret[16] = {0};
            method_getReturnType(mLA, ret, sizeof(ret));
            if (ret[0] == '@') {
                orig_layoutAttrsForBounds = (id (*)(id, SEL, CGRect, CGRect, long long, double, double, BOOL, BOOL, BOOL, BOOL))method_setImplementation(mLA, (IMP)hook_layoutAttrsForBounds);
            }
        }
        Method mRS = class_getInstanceMethod(chSettings, sel_registerName("rasterizeScaledApps"));
        if (mRS && method_getNumberOfArguments(mRS) == 2) {
            orig_rasterizeScaledApps = (BOOL (*)(id, SEL))method_setImplementation(mRS, (IMP)hook_rasterizeScaledApps);
        }
    }

    // 2. SBDisplayItemLayoutGrid: True 8pt aligned freeform resize + dense grid for native FBSScene reflow!
    Class layoutGrid = objc_getClass("SBDisplayItemLayoutGrid");
    if (layoutGrid) {
        Method mNP = class_getInstanceMethod(layoutGrid, sel_registerName("nearestGridSizeForProposedSize:inBounds:contentOrientation:layoutRestrictionInfo:screenScale:chamoisLayoutAttributes:"));
        if (mNP && method_getNumberOfArguments(mNP) == 8) {
            char ret[32] = {0};
            method_getReturnType(mNP, ret, sizeof(ret));
            if (strstr(ret, "CGSize") || strstr(ret, "dd")) {
                orig_gridNearestProposed = (CGSize (*)(id, SEL, CGSize, CGRect, long long, id, double, id))method_setImplementation(mNP, (IMP)hook_gridNearestProposed);
            }
        }
        Method mMin = class_getInstanceMethod(layoutGrid, sel_registerName("minGridSizeForBounds:contentOrientation:layoutRestrictionInfo:screenScale:chamoisLayoutAttributes:"));
        if (mMin && method_getNumberOfArguments(mMin) == 7) {
            char ret[32] = {0};
            method_getReturnType(mMin, ret, sizeof(ret));
            if (strstr(ret, "CGSize") || strstr(ret, "dd")) {
                orig_gridMinSize = (CGSize (*)(id, SEL, CGRect, long long, id, double, id))method_setImplementation(mMin, (IMP)hook_gridMinSize);
            }
        }
        Method mAW = class_getInstanceMethod(layoutGrid, sel_registerName("allGridWidthsForBounds:contentOrientation:layoutRestrictionInfo:screenScale:chamoisLayoutAttributes:"));
        if (mAW && method_getNumberOfArguments(mAW) == 7) {
            orig_gridAllWidths = (id (*)(id, SEL, CGRect, long long, id, double, id))method_setImplementation(mAW, (IMP)hook_gridAllWidths);
        }
        Method mAH = class_getInstanceMethod(layoutGrid, sel_registerName("allGridHeightsForBounds:contentOrientation:layoutRestrictionInfo:screenScale:chamoisLayoutAttributes:"));
        if (mAH && method_getNumberOfArguments(mAH) == 7) {
            orig_gridAllHeights = (id (*)(id, SEL, CGRect, long long, id, double, id))method_setImplementation(mAH, (IMP)hook_gridAllHeights);
        }
    }

    // 3. Persistent Left Strip + Live Scene Resize during Drag (M2 16.1 + A10X 17.7.11)
    Class dragMod = objc_getClass("SBContinuousExposeWindowDragSwitcherModifier");
    if (dragMod) {
        Method mHS = class_getInstanceMethod(dragMod, sel_registerName("_anyItemExceedsWidthThresholdToHideStrip"));
        if (mHS && method_getNumberOfArguments(mHS) == 2) orig_dragExceedsWidthHideStrip = (BOOL (*)(id, SEL))method_setImplementation(mHS, (IMP)hook_dragExceedsWidthHideStrip);
        Method mWR = class_getInstanceMethod(dragMod, sel_registerName("wantsSceneResizesHostedContextForAppLayout:"));
        if (mWR && method_getNumberOfArguments(mWR) == 3) orig_dragWantsSceneResize = (BOOL (*)(id, SEL, id))method_setImplementation(mWR, (IMP)hook_dragWantsSceneResize);
        Method mMM = class_getInstanceMethod(dragMod, sel_registerName("isLayoutRoleMatchMovedToScene:inAppLayout:"));
        if (mMM && method_getNumberOfArguments(mMM) == 4) orig_dragMatchMoved = (BOOL (*)(id, SEL, long long, id))method_setImplementation(mMM, (IMP)hook_dragMatchMoved);
    }
    Class fsMod = objc_getClass("SBFullScreenContinuousExposeSwitcherModifier");
    if (fsMod) {
        Method m1 = class_getInstanceMethod(fsMod, sel_registerName("_anyItemExceedsWidthThresholdToHideStrip"));
        if (m1 && method_getNumberOfArguments(m1) == 2) orig_fsExceedsWidthHideStrip = (BOOL (*)(id, SEL))method_setImplementation(m1, (IMP)hook_fsExceedsWidthHideStrip);
        Method m2 = class_getInstanceMethod(fsMod, sel_registerName("continuousExposeStripProgress"));
        if (m2 && method_getNumberOfArguments(m2) == 2) orig_fsStripProgress = (double (*)(id, SEL))method_setImplementation(m2, (IMP)hook_fsStripProgress);
        Method m3 = class_getInstanceMethod(fsMod, sel_registerName("_wantsContinuousExposeHoverGestureForDismissingStrip"));
        if (m3 && method_getNumberOfArguments(m3) == 2) orig_fsWantsHoverDismissStrip = (BOOL (*)(id, SEL))method_setImplementation(m3, (IMP)hook_fsWantsHoverDismissStrip);
        if (WBClassOwnsSelector(fsMod, sel_registerName("wantsSceneResizesHostedContextForAppLayout:"))) {
            Method m4 = class_getInstanceMethod(fsMod, sel_registerName("wantsSceneResizesHostedContextForAppLayout:"));
            if (m4 && method_getNumberOfArguments(m4) == 3) orig_fsWantsSceneResize = (BOOL (*)(id, SEL, id))method_setImplementation(m4, (IMP)hook_fsWantsSceneResize);
        }
    }
    Class ovModel = objc_getClass("SBChamoisOverlappingModel");
    if (ovModel) {
        Method mG = class_getInstanceMethod(ovModel, sel_registerName("widthThresholdToHideStrip"));
        if (mG && method_getNumberOfArguments(mG) == 2) orig_modelWidthThreshold = (double (*)(id, SEL))method_setImplementation(mG, (IMP)hook_modelWidthThreshold);
        Method mS = class_getInstanceMethod(ovModel, sel_registerName("setWidthThresholdToHideStrip:"));
        if (mS && method_getNumberOfArguments(mS) == 3) orig_modelSetWidthThreshold = (void (*)(id, SEL, double))method_setImplementation(mS, (IMP)hook_modelSetWidthThreshold);
    }
    Class ovCtrl = objc_getClass("SBChamoisOverlappingController");
    if (ovCtrl) {
        Method mC = class_getInstanceMethod(ovCtrl, sel_registerName("_widthThresholdToHideContinuousExposeStripForModel:chamoisLayoutAttributes:bounds:"));
        if (mC && method_getNumberOfArguments(mC) == 5) orig_ctrlWidthThreshold = (double (*)(id, SEL, id, id, CGRect))method_setImplementation(mC, (IMP)hook_ctrlWidthThreshold);
    }
    Class destMod = objc_getClass("SBContinuousExposeWindowDragDestinationSwitcherModifier");
    if (destMod) {
        Method mD = class_getInstanceMethod(destMod, sel_registerName("_widthThresholdToHideStrips"));
        if (mD && method_getNumberOfArguments(mD) == 2) orig_destWidthThreshold = (double (*)(id, SEL))method_setImplementation(mD, (IMP)hook_destWidthThreshold);
    }

    // 4. SBSwitcherChamoisLayoutAttributes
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
        Method mMDG = class_getInstanceMethod(layout, sel_registerName("minimumDefaultWindowSize"));
        if (mMDG) orig_minDefWinSize = (CGSize (*)(id, SEL))method_setImplementation(mMDG, (IMP)hook_minDefWinSize);
        Method mMDS = class_getInstanceMethod(layout, sel_registerName("setMinimumDefaultWindowSize:"));
        if (mMDS) orig_setMinDefWinSize = (void (*)(id, SEL, CGSize))method_setImplementation(mMDS, (IMP)hook_setMinDefWinSize);
        Method mPSG = class_getInstanceMethod(layout, sel_registerName("prefersStripHidden"));
        if (mPSG) orig_prefersStripHidden = (BOOL (*)(id, SEL))method_setImplementation(mPSG, (IMP)hook_prefersStripHidden);
        Method mPSS = class_getInstanceMethod(layout, sel_registerName("setPrefersStripHidden:"));
        if (mPSS) orig_setPrefersStripHidden = (void (*)(id, SEL, BOOL))method_setImplementation(mPSS, (IMP)hook_setPrefersStripHidden);
        Method mUOG = class_getInstanceMethod(layout, sel_registerName("usesStripAreaForOverlapping"));
        if (mUOG) orig_usesStripOverlap = (BOOL (*)(id, SEL))method_setImplementation(mUOG, (IMP)hook_usesStripOverlap);
        Method mUOS = class_getInstanceMethod(layout, sel_registerName("setUsesStripAreaForOverlapping:"));
        if (mUOS) orig_setUsesStripOverlap = (void (*)(id, SEL, BOOL))method_setImplementation(mUOS, (IMP)hook_setUsesStripOverlap);
        Method mMWG = class_getInstanceMethod(layout, sel_registerName("maximumWindowWidthForOverlapping"));
        if (mMWG) orig_maxWidthForOverlap = (double (*)(id, SEL))method_setImplementation(mMWG, (IMP)hook_maxWidthForOverlap);
        Method mMWS = class_getInstanceMethod(layout, sel_registerName("setMaximumWindowWidthForOverlapping:"));
        if (mMWS) orig_setMaxWidthForOverlap = (void (*)(id, SEL, double))method_setImplementation(mMWS, (IMP)hook_setMaxWidthForOverlap);
    }

    // 5. SBAppSwitcherDefaults
    Class swDef = objc_getClass("SBAppSwitcherDefaults");
    if (swDef) {
        Method mH1 = class_getInstanceMethod(swDef, sel_registerName("chamoisHideStrips"));
        if (mH1) orig_chamoisHideStrips = (BOOL (*)(id, SEL))method_setImplementation(mH1, (IMP)hook_chamoisHideStrips);
        Method mH2 = class_getInstanceMethod(swDef, sel_registerName("setChamoisHideStrips:"));
        if (mH2) orig_setChamoisHideStrips = (void (*)(id, SEL, BOOL))method_setImplementation(mH2, (IMP)hook_setChamoisHideStrips);
    }

    // 6. iPadOS 26/27 Top-LEFT Liquid Glass Traffic Light Capsule (viewDidLoad only, zero layoutSubviews recursion!)
    Class affCls = objc_getClass("SBTopAffordanceViewController");
    if (affCls && WBClassOwnsSelector(affCls, @selector(viewDidLoad))) {
        Method mV = class_getInstanceMethod(affCls, @selector(viewDidLoad));
        if (mV) orig_topAffordanceViewDidLoad = (void (*)(id, SEL))method_setImplementation(mV, (IMP)hook_topAffordanceViewDidLoad);
    }

    // 7. Repair nil _iconController in SBRecentAppLayouts / SBAppSwitcherModel (fixes M2 empty strip & switcher!)
    Class recCls = objc_getClass("SBRecentAppLayouts");
    if (recCls) {
        Method mAdd = class_getInstanceMethod(recCls, sel_registerName("addToFront:"));
        if (mAdd && WBClassOwnsSelector(recCls, sel_registerName("addToFront:"))) {
            orig_recentsAddToFront = (void (*)(id, SEL, id))method_setImplementation(mAdd, (IMP)hook_recentsAddToFront);
        }
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        WBRepairSwitcherIconControllers();
        WBWriteStatsFile();
        [NSTimer scheduledTimerWithTimeInterval:5.0 repeats:YES block:^(NSTimer *t) {
            (void)t;
            WBWriteStatsFile();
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
            WBWriteStatsFile();
        });
    }
}
