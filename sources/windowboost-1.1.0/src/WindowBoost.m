// WindowBoost.dylib 2.1.0: Authentic iPadOS 26/27 Windowing + True Freeform Resize +
// Always-Visible Left Strip + Vivid Traffic Lights + A10X Stage Manager Unlocker.
// Engineering invariants (verified on iPadOS 16.1 M2 arm64e & iPadOS 17.7.11 A10X arm64):
// 1. ZERO extra UIWindow creation inside SpringBoard -> 100% native touch & front/back z-order switching!
// 2. NEVER hooks maximumNumberOfAppsOnStage, rejectDropsWhenStageIsFull, or allowTrueMaximizeForAllApps!
// 3. NEVER passes `(IMP *)&typedFn` (arm64e PAC-safe direct method_setImplementation returns ONLY!).
// 4. True Freeform Custom Window Resizing: hooks SBSwitcherChamoisSettings (_gridWidthsForSafeWidth:...,
//    _gridHeightsForSafeHeight:..., _nearestGridSizeForSize:gridWidths:gridHeights:bounds:) AND
//    SBSwitcherChamoisLayoutAttributes (gridWidths/gridHeights/minimumWindowWidth/minimumDefaultWindowSize).
// 5. Left Recent-Apps Thumbnail Strip always visible: hooks SBAppSwitcherDefaults.chamoisHideStrips,
//    SBSwitcherChamoisSettings._shouldPreferStripHiddenForWindowScene:interfaceOrientation:,
//    layoutAttributesForContainerBounds:..., and SBSwitcherChamoisLayoutAttributes
//    (prefersStripHidden = NO, usesStripAreaForOverlapping = NO).
// 6. Vivid macOS Red/Yellow/Green traffic lights on SBTopAffordanceDotsView that stay crisp in BOTH
//    Light Mode & Dark Mode (resistant to SBTopAffordanceDotView._updateBackdropLayerFilters).
// 7. Safe non-M Stage Manager unlock: SBPlatformController + prologue-verified MGGetBoolAnswer,
//    MGGetSInt32Answer, and MGCopyAnswerWithError for qeaj75wk3HF4DwQ8qbIi7g (DeviceSupportsEnhancedMultitasking).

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
static BOOL WBTrafficLightsEnabled = NO; // Clean native Apple dots by default (zero ugly colored center dots!)
static BOOL WBKeepLeftStripEnabled = YES;
static char WBModel[64] = "unknown";

// Live telemetry counters (written to /tmp/wb_live_stats.txt so every hook can be verified!)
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
static atomic_int gStatTrafficStyled = 0;

static WBMGGetBoolFn orig_MGGetBoolAnswer = NULL;
static WBMGGetSInt32Fn orig_MGGetSInt32Answer = NULL;
static WBMGCopyWithErrFn orig_MGCopyAnswerWithError = NULL;
static BOOL (*orig_isChamoisSupported)(id, SEL) = NULL;
static BOOL (*orig_isChamoisExtSupported)(id, SEL) = NULL;

// SBSwitcherChamoisSettings hooks (true freeform resize + left strip!)
static id (*orig_settingsGridWidths)(id, SEL, double, double, double) = NULL;
static id (*orig_settingsGridHeights)(id, SEL, double, double, double) = NULL;
static CGSize (*orig_settingsNearestSize)(id, SEL, CGSize, id, id, CGRect) = NULL;
static CGSize (*orig_settingsMinDefSize)(id, SEL, CGRect, double) = NULL;
static BOOL (*orig_shouldPreferStripHidden)(id, SEL, id, long long) = NULL;
static id (*orig_layoutAttrsForBounds)(id, SEL, CGRect, CGRect, long long, double, double, BOOL, BOOL, BOOL, BOOL) = NULL;

// SBDisplayItemLayoutGrid hooks (THE real Stage Manager resize engine!)
static CGSize (*orig_gridNearestProposed)(id, SEL, CGSize, CGRect, long long, id, double, id) = NULL;
static CGSize (*orig_gridMinSize)(id, SEL, CGRect, long long, id, double, id) = NULL;
static id (*orig_gridAllWidths)(id, SEL, CGRect, long long, id, double, id) = NULL;
static id (*orig_gridAllHeights)(id, SEL, CGRect, long long, id, double, id) = NULL;

// SBContinuousExposeWindowDragSwitcherModifier hooks
static BOOL (*orig_dragExceedsWidthHideStrip)(id, SEL) = NULL;
static BOOL (*orig_dragWantsSceneResize)(id, SEL, id) = NULL;
static double (*orig_dragStripProgress)(id, SEL) = NULL;
static BOOL (*orig_rasterizeScaledApps)(id, SEL) = NULL;

// Smoking-gun persistent left thumbnail strip hooks (M2 iPadOS 16.1 + A10X iPadOS 17.7.11!)
static BOOL (*orig_fsExceedsWidthHideStrip)(id, SEL) = NULL;
static double (*orig_fsStripProgress)(id, SEL) = NULL;
static BOOL (*orig_fsWantsHoverDismissStrip)(id, SEL) = NULL;
static double (*orig_modelWidthThreshold)(id, SEL) = NULL;
static void (*orig_modelSetWidthThreshold)(id, SEL, double) = NULL;
static double (*orig_ctrlWidthThreshold)(id, SEL, id, id, CGRect) = NULL;
static double (*orig_destWidthThreshold)(id, SEL) = NULL;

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

// Traffic Lights hooks
static void (*orig_dotsLayoutSubviews)(id, SEL) = NULL;
static void (*orig_dotsDidMoveToWindow)(id, SEL) = NULL;
static void (*orig_dotUpdateBackdrop)(id, SEL) = NULL;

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
    BOOL traffic = NO; // Pure native Apple window dots by default!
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

static void WBWriteStatsFile(void) {
    NSString *s = [NSString stringWithFormat:
        @"WindowBoost %s model=%s enabled=%d unlockSM=%d freeResize=%d keepStrip=%d traffic=%d\n"
         "mgBool=%d mgInt=%d mgCopyErr=%d\n"
         "nearestSize=%d layoutGridNearest=%d dragHideStrip=%d gridW=%d gridH=%d layoutAttrs=%d stripPref=%d stripOverlap=%d trafficStyled=%d\n",
        WB_VERSION, WBModel, WBState.enabled, WBState.unlock_stage_manager,
        WBState.free_resize_grid, WBKeepLeftStripEnabled, WBTrafficLightsEnabled,
        atomic_load(&gStatMGBool), atomic_load(&gStatMGInt), atomic_load(&gStatMGCopyErr),
        atomic_load(&gStatNearestSize), atomic_load(&gStatLayoutGridNearest), atomic_load(&gStatDragHideStrip),
        atomic_load(&gStatGridW), atomic_load(&gStatGridH),
        atomic_load(&gStatLayoutAttrs), atomic_load(&gStatStripPref), atomic_load(&gStatStripOverlap),
        atomic_load(&gStatTrafficStyled)];
    [s writeToFile:@"/tmp/wb_live_stats.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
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

static BOOL hook_isChamoisSupported(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBState.unlock_stage_manager) return YES;
    return orig_isChamoisSupported ? orig_isChamoisSupported(selfObj, _cmd) : NO;
}

static BOOL hook_isChamoisExtSupported(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBState.unlock_stage_manager && WBState.unlock_external_display) return YES;
    return orig_isChamoisExtSupported ? orig_isChamoisExtSupported(selfObj, _cmd) : NO;
}

// --- 2. True Freeform Custom Window Resizing ---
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

    // Dense 8pt continuous steps from minVal (240pt/220pt) up to Apple's exact legal maxVal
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

// SBDisplayItemLayoutGrid: TRUE freeform pixel-smooth window resizing!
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
    // Quantize cleanly to the exact 8pt grid returned by gridWidths/allGridWidthsForBounds
    // so SpringBoard dispatches a real FBSScene resize instead of scaling a cached snapshot!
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

static double hook_dragStripProgress(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBKeepLeftStripEnabled) return 1.0;
    return orig_dragStripProgress ? orig_dragStripProgress(selfObj, _cmd) : 1.0;
}

static BOOL hook_rasterizeScaledApps(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBState.free_resize_grid) return NO;
    return orig_rasterizeScaledApps ? orig_rasterizeScaledApps(selfObj, _cmd) : NO;
}

static BOOL hook_fsExceedsWidthHideStrip(id selfObj, SEL _cmd) {
    atomic_fetch_add(&gStatDragHideStrip, 1);
    if (WBState.enabled && WBKeepLeftStripEnabled) return NO;
    return orig_fsExceedsWidthHideStrip ? orig_fsExceedsWidthHideStrip(selfObj, _cmd) : NO;
}

static double hook_fsStripProgress(id selfObj, SEL _cmd) {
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

// --- 3. Left Recent-Apps Thumbnail Strip Always Visible ---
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
    // Return YES when KeepLeftStrip is ON so wide windows overlap the strip area
    // instead of triggering Stage Manager to auto-hide the left thumbnail strip!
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
            }
        } @catch (NSException *e) { (void)e; }
    }
    return attrs;
}

// --- 4. Vivid iPadOS 26/27 macOS Traffic Lights (Light & Dark Mode Safe!) ---
static void WBApplyVividDotColor(UIView *dot, NSUInteger idx) {
    static const CGFloat kFillR[3] = {1.00, 1.00, 0.16};
    static const CGFloat kFillG[3] = {0.37, 0.74, 0.79};
    static const CGFloat kFillB[3] = {0.34, 0.18, 0.25};
    static const CGFloat kStrR[3]  = {0.86, 0.85, 0.09};
    static const CGFloat kStrG[3]  = {0.22, 0.58, 0.63};
    static const CGFloat kStrB[3]  = {0.19, 0.06, 0.16};
    if (idx >= 3 || !dot) return;

    // Hide Apple's gray CABackdropLayer filters so light-mode apps NEVER turn dots gray!
    for (CALayer *sub in dot.layer.sublayers) {
        if (![sub.name isEqualToString:@"WBTrafficDot"]) {
            sub.hidden = YES;
        }
    }
    dot.layer.compositingFilter = nil;
    dot.backgroundColor = [UIColor clearColor];
    dot.alpha = 1.0;

    CGFloat sz = MAX(dot.bounds.size.width, 8.0);
    if (fabs(dot.bounds.size.width - sz) > 0.2 || fabs(dot.bounds.size.height - sz) > 0.2) {
        CGPoint c = dot.center;
        dot.bounds = CGRectMake(0, 0, sz, sz);
        dot.center = c;
    }

    CALayer *badge = nil;
    for (CALayer *sub in dot.layer.sublayers) {
        if ([sub.name isEqualToString:@"WBTrafficDot"]) { badge = sub; break; }
    }
    if (!badge) {
        badge = [CALayer layer];
        badge.name = @"WBTrafficDot";
        [dot.layer addSublayer:badge];
    }
    badge.hidden = NO;
    badge.frame = dot.bounds;
    badge.cornerRadius = sz * 0.5;
    badge.backgroundColor = [UIColor colorWithRed:kFillR[idx] green:kFillG[idx] blue:kFillB[idx] alpha:1.0].CGColor;
    badge.borderWidth = 0.6;
    badge.borderColor = [UIColor colorWithRed:kStrR[idx] green:kStrG[idx] blue:kStrB[idx] alpha:0.95].CGColor;
    badge.masksToBounds = YES;
}

static void WBStyleTrafficLights(UIView *dotsView) {
    if (!dotsView || ![dotsView isKindOfClass:[UIView class]]) return;
    if (!WBState.enabled || !WBTrafficLightsEnabled) return;

    @try {
        NSMutableArray<UIView *> *dots = [NSMutableArray array];
        SEL dvSel = sel_registerName("_dotViews");
        if ([dotsView respondsToSelector:dvSel]) {
            id arr = ((id (*)(id, SEL))objc_msgSend)(dotsView, dvSel);
            if ([arr isKindOfClass:[NSArray class]]) {
                for (id item in (NSArray *)arr) {
                    if ([item isKindOfClass:[UIView class]]) [dots addObject:item];
                }
            }
        }
        if (dots.count != 3) {
            [dots removeAllObjects];
            Class dotCls = objc_getClass("SBTopAffordanceDotView");
            for (UIView *sub in dotsView.subviews) {
                if (dotCls && [sub isKindOfClass:dotCls]) [dots addObject:sub];
                else {
                    for (UIView *s2 in sub.subviews) {
                        if (dotCls && [s2 isKindOfClass:dotCls]) [dots addObject:s2];
                    }
                }
            }
        }
        if (dots.count != 3) return;

        [dots sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
            CGFloat ax = [a convertPoint:CGPointZero toView:dotsView].x;
            CGFloat bx = [b convertPoint:CGPointZero toView:dotsView].x;
            if (ax < bx) return NSOrderedAscending;
            if (ax > bx) return NSOrderedDescending;
            return NSOrderedSame;
        }];

        for (NSUInteger i = 0; i < 3; i++) {
            WBApplyVividDotColor(dots[i], i);
        }
        atomic_fetch_add(&gStatTrafficStyled, 1);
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

static void hook_dotUpdateBackdrop(id selfObj, SEL _cmd) {
    if (orig_dotUpdateBackdrop) orig_dotUpdateBackdrop(selfObj, _cmd);
    if (!WBState.enabled || !WBTrafficLightsEnabled) return;
    UIView *dot = (UIView *)selfObj;
    for (CALayer *sub in dot.layer.sublayers) {
        if (![sub.name isEqualToString:@"WBTrafficDot"]) {
            sub.hidden = YES;
        }
    }
}

// Diagnostic dump of runtime classes + MobileGestalt prologue checks
static void WBDumpRuntimeOnce(void) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSMutableString *out = [NSMutableString stringWithFormat:@"WindowBoost %s on %s\n", WB_VERSION, WBModel];
        const char *classes[] = {
            "SBPlatformController",
            "SBDisplayItemLayoutGrid",
            "SBContinuousExposeAutoLayoutController",
            "SBContinuousExposeWindowDragSwitcherModifier",
            "SBContinuousExposeStripRevealSwitcherModifier",
            "SBSwitcherChamoisSettings",
            "SBSwitcherChamoisLayoutAttributes",
        };
        for (size_t i = 0; i < sizeof(classes) / sizeof(classes[0]); i++) {
            Class cls = objc_getClass(classes[i]);
            [out appendFormat:@"\n[%s] %s\n", classes[i], cls ? "OK" : "MISSING"];
            if (!cls) continue;
            unsigned int n = 0;
            Method *ms = class_copyMethodList(cls, &n);
            for (unsigned int j = 0; j < n; j++) {
                [out appendFormat:@"  - %s  (%s)\n", sel_getName(method_getName(ms[j])), method_getTypeEncoding(ms[j]) ?: ""];
            }
            free(ms);
        }
        [out writeToFile:@"/tmp/wb_runtime_dump.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];

        // Scan ALL ContinuousExpose / Strip / DisplayItemLayoutRestriction classes in SpringBoard
        NSMutableString *exp = [NSMutableString stringWithFormat:@"Expose scan on %s\n", WBModel];
        unsigned int numCls = 0;
        Class *allCls = objc_copyClassList(&numCls);
        for (unsigned int i = 0; i < numCls; i++) {
            const char *name = class_getName(allCls[i]);
            if (!name) continue;
            if (strstr(name, "ContinuousExpose") || strstr(name, "DisplayItemLayoutRestriction") ||
                strstr(name, "DisplayItemLayoutGrid") || strstr(name, "Chamois")) {
                [exp appendFormat:@"\n[%s]\n", name];
                unsigned int mc = 0;
                Method *ms = class_copyMethodList(allCls[i], &mc);
                for (unsigned int j = 0; j < mc; j++) {
                    const char *sn = sel_getName(method_getName(ms[j]));
                    if (strstr(sn, "strip") || strstr(sn, "Strip") || strstr(sn, "resize") ||
                        strstr(sn, "Resize") || strstr(sn, "scale") || strstr(sn, "Scale") ||
                        strstr(sn, "grid") || strstr(sn, "Grid") || strstr(sn, "restrict") ||
                        strstr(sn, "Restrict") || strstr(sn, "Size") || strstr(sn, "Frame") ||
                        strstr(sn, "frame") || strstr(sn, "Scene") || strstr(sn, "scene") ||
                        strstr(sn, "Hidden") || strstr(sn, "Visible") || strstr(sn, "Progress")) {
                        [exp appendFormat:@"  - %s (%s)\n", sn, method_getTypeEncoding(ms[j]) ?: ""];
                    }
                }
                free(ms);
            }
        }
        free(allCls);
        [exp writeToFile:@"/tmp/wb_expose_dump.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
        WBWriteStatsFile();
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

    // 2. SBSwitcherChamoisSettings: True Freeform Resize + Always-Visible Left Strip!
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

    // 3. SBDisplayItemLayoutGrid: TRUE Freeform Resize during window drag!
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

    // 3b. SBContinuousExposeWindowDragSwitcherModifier: live scene resize + keep left strip!
    Class dragMod = objc_getClass("SBContinuousExposeWindowDragSwitcherModifier");
    if (dragMod) {
        Method mHS = class_getInstanceMethod(dragMod, sel_registerName("_anyItemExceedsWidthThresholdToHideStrip"));
        if (mHS && method_getNumberOfArguments(mHS) == 2) {
            orig_dragExceedsWidthHideStrip = (BOOL (*)(id, SEL))method_setImplementation(mHS, (IMP)hook_dragExceedsWidthHideStrip);
        }
        Method mWR = class_getInstanceMethod(dragMod, sel_registerName("wantsSceneResizesHostedContextForAppLayout:"));
        if (mWR && method_getNumberOfArguments(mWR) == 3) {
            orig_dragWantsSceneResize = (BOOL (*)(id, SEL, id))method_setImplementation(mWR, (IMP)hook_dragWantsSceneResize);
        }
        Method mSP = class_getInstanceMethod(dragMod, sel_registerName("continuousExposeStripProgress"));
        if (mSP && method_getNumberOfArguments(mSP) == 2) {
            orig_dragStripProgress = (double (*)(id, SEL))method_setImplementation(mSP, (IMP)hook_dragStripProgress);
        }
    }

    // 3c. Persistent Left Recent-Apps Thumbnail Strip on BOTH M2 (16.1) & A10X (17.7.11)!
    Class fsMod = objc_getClass("SBFullScreenContinuousExposeSwitcherModifier");
    if (fsMod) {
        Method m1 = class_getInstanceMethod(fsMod, sel_registerName("_anyItemExceedsWidthThresholdToHideStrip"));
        if (m1 && method_getNumberOfArguments(m1) == 2) {
            orig_fsExceedsWidthHideStrip = (BOOL (*)(id, SEL))method_setImplementation(m1, (IMP)hook_fsExceedsWidthHideStrip);
        }
        Method m2 = class_getInstanceMethod(fsMod, sel_registerName("continuousExposeStripProgress"));
        if (m2 && method_getNumberOfArguments(m2) == 2) {
            orig_fsStripProgress = (double (*)(id, SEL))method_setImplementation(m2, (IMP)hook_fsStripProgress);
        }
        Method m3 = class_getInstanceMethod(fsMod, sel_registerName("_wantsContinuousExposeHoverGestureForDismissingStrip"));
        if (m3 && method_getNumberOfArguments(m3) == 2) {
            orig_fsWantsHoverDismissStrip = (BOOL (*)(id, SEL))method_setImplementation(m3, (IMP)hook_fsWantsHoverDismissStrip);
        }
    }
    Class ovModel = objc_getClass("SBChamoisOverlappingModel");
    if (ovModel) {
        Method mG = class_getInstanceMethod(ovModel, sel_registerName("widthThresholdToHideStrip"));
        if (mG && method_getNumberOfArguments(mG) == 2) {
            orig_modelWidthThreshold = (double (*)(id, SEL))method_setImplementation(mG, (IMP)hook_modelWidthThreshold);
        }
        Method mS = class_getInstanceMethod(ovModel, sel_registerName("setWidthThresholdToHideStrip:"));
        if (mS && method_getNumberOfArguments(mS) == 3) {
            orig_modelSetWidthThreshold = (void (*)(id, SEL, double))method_setImplementation(mS, (IMP)hook_modelSetWidthThreshold);
        }
    }
    Class ovCtrl = objc_getClass("SBChamoisOverlappingController");
    if (ovCtrl) {
        Method mC = class_getInstanceMethod(ovCtrl, sel_registerName("_widthThresholdToHideContinuousExposeStripForModel:chamoisLayoutAttributes:bounds:"));
        if (mC && method_getNumberOfArguments(mC) == 5) {
            orig_ctrlWidthThreshold = (double (*)(id, SEL, id, id, CGRect))method_setImplementation(mC, (IMP)hook_ctrlWidthThreshold);
        }
    }
    Class destMod = objc_getClass("SBContinuousExposeWindowDragDestinationSwitcherModifier");
    if (destMod) {
        Method mD = class_getInstanceMethod(destMod, sel_registerName("_widthThresholdToHideStrips"));
        if (mD && method_getNumberOfArguments(mD) == 2) {
            orig_destWidthThreshold = (double (*)(id, SEL))method_setImplementation(mD, (IMP)hook_destWidthThreshold);
        }
    }

    // 4. SBSwitcherChamoisLayoutAttributes: Dense 8pt Grid + 240pt Min + Keep Left Strip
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

    // 4. SBAppSwitcherDefaults: Left Recent-Apps Thumbnail Strip Preservation
    Class swDef = objc_getClass("SBAppSwitcherDefaults");
    if (swDef) {
        Method mH1 = class_getInstanceMethod(swDef, sel_registerName("chamoisHideStrips"));
        if (mH1) orig_chamoisHideStrips = (BOOL (*)(id, SEL))method_setImplementation(mH1, (IMP)hook_chamoisHideStrips);
        Method mH2 = class_getInstanceMethod(swDef, sel_registerName("setChamoisHideStrips:"));
        if (mH2) orig_setChamoisHideStrips = (void (*)(id, SEL, BOOL))method_setImplementation(mH2, (IMP)hook_setChamoisHideStrips);
    }

    // 5. Vivid iPadOS 26/27 macOS Traffic Lights (Light & Dark Mode resistant!)
    Class dotsCls = objc_getClass("SBTopAffordanceDotsView");
    if (dotsCls) {
        Method mL = class_getInstanceMethod(dotsCls, @selector(layoutSubviews));
        if (mL) orig_dotsLayoutSubviews = (void (*)(id, SEL))method_setImplementation(mL, (IMP)hook_dotsLayoutSubviews);
        Method mW = class_getInstanceMethod(dotsCls, @selector(didMoveToWindow));
        if (mW) orig_dotsDidMoveToWindow = (void (*)(id, SEL))method_setImplementation(mW, (IMP)hook_dotsDidMoveToWindow);
    }
    Class dotCls = objc_getClass("SBTopAffordanceDotView");
    if (dotCls) {
        Method mB = class_getInstanceMethod(dotCls, sel_registerName("_updateBackdropLayerFilters"));
        if (mB) orig_dotUpdateBackdrop = (void (*)(id, SEL))method_setImplementation(mB, (IMP)hook_dotUpdateBackdrop);
    }

    WBDumpRuntimeOnce();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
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
