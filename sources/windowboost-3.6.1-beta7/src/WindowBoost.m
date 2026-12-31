// WindowBoost for iPadOS 16 and 17. SpringBoard owns window placement,
// per-app size restrictions, scene transitions and touch routing.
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
#import "WBGeometry.h"

typedef void (*WBHookFn)(void *symbol, void *replace, void **result);
typedef Boolean (*WBMGGetBoolFn)(CFStringRef key);
typedef SInt32 (*WBMGGetSInt32Fn)(CFStringRef key, SInt32 defaultVal);
typedef CFPropertyListRef (*WBMGCopyWithErrFn)(CFStringRef key, CFDictionaryRef options, int *error);

static WBConfig WBState;
static BOOL WBAdaptiveResize;
static char WBKeyboardPose;
static BOOL (*orig_sceneResize)(id,SEL);
static BOOL (*orig_viewResize)(id,SEL);
static BOOL (*orig_mixed)(id,SEL,NSUInteger,id);
static id (*orig_layoutRestriction)(id,SEL,id);
static void (*orig_modify)(id,SEL,id,id,id);
static SEL WBHandleForItem;
static atomic_int gSceneQueries,gViewQueries,gMixedQueries;
static atomic_int gReflow, gWindowW, gWindowH;
static atomic_int gWindowItems,gWindowRestrictions,gHandleQueries,gFlip,gFrameW,gFrameH,gOrient,gDevice;

// The display item and the scene handle refer to the same window. Keep
// resize history on the handle so two windows of one app cannot share it.
@interface WBWindowHistory : NSObject {
@public
    WBSize committed, preset, room, window;
    unsigned generation, hostRevision;
    WBSize lastCanvas;
    BOOL queued;
}
@end
@implementation WBWindowHistory
@end
static unsigned WBHistoryGeneration;
static const void *kWBHistory = &kWBHistory;
static WBWindowHistory *WBHistoryForHandle(id handle) {
    if (!handle || ![NSThread isMainThread]) return nil;
    WBWindowHistory *history = objc_getAssociatedObject(handle,kWBHistory);
    if (!history || history->generation != WBHistoryGeneration) {
        history = [WBWindowHistory new];
        history->generation = WBHistoryGeneration;
        objc_setAssociatedObject(handle,kWBHistory,history,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return history;
}

static id WBGetObject(id obj,const char *name) {
    SEL sel = sel_registerName(name);
    return [obj respondsToSelector:sel] ? ((id(*)(id,SEL))objc_msgSend)(obj,sel) : nil;
}

// Standalone iPad apps only. A prefix match would also opt in hosted
// keyboards, widgets, login sheets and SpringBoard itself.
static BOOL WBAppleWindow(NSString *bid) {
    static NSSet<NSString *> *apps;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        apps = [NSSet setWithArray:@[
            @"com.apple.Preferences", @"com.apple.DocumentsApp", @"com.apple.mobilesafari",
            @"com.apple.mobileslideshow", @"com.apple.mobiletimer", @"com.apple.mobilenotes",
            @"com.apple.mobilemail", @"com.apple.mobilecal", @"com.apple.reminders",
            @"com.apple.MobileAddressBook", @"com.apple.MobileSMS", @"com.apple.facetime",
            @"com.apple.Maps", @"com.apple.findmy", @"com.apple.Home", @"com.apple.weather",
            @"com.apple.AppStore", @"com.apple.MobileStore", @"com.apple.Music",
            @"com.apple.podcasts", @"com.apple.tv", @"com.apple.iBooks", @"com.apple.news",
            @"com.apple.stocks", @"com.apple.tips", @"com.apple.shortcuts", @"com.apple.Translate",
            @"com.apple.VoiceMemos", @"com.apple.camera", @"com.apple.Photo-Booth",
            @"com.apple.Magnifier", @"com.apple.measure", @"com.apple.freeform",
            @"com.apple.Health", @"com.apple.Pages", @"com.apple.Keynote", @"com.apple.Numbers",
            @"com.apple.iMovie", @"com.apple.itunesu", @"com.apple.supportapp"
        ]];
    });
    return [apps containsObject:bid];
}

static BOOL WBAdaptive(id application, BOOL includeAppleWindows) {
    if (!WBState.enabled || !WBState.free_resize_grid || !WBAdaptiveResize ||
        !orig_modify || !orig_sceneResize || !orig_viewResize || !orig_mixed) return NO;
    NSString *bid = WBGetObject(application,"bundleIdentifier");
    if (![bid isKindOfClass:NSString.class] || !bid.length) return NO;
    return ![bid hasPrefix:@"com.apple."] || (includeAppleWindows && WBAppleWindow(bid));
}

static long long WBOrientation(id settings,const char *name) {
    SEL sel = sel_registerName(name);
    if (![settings respondsToSelector:sel]) return 0;
    return ((long long(*)(id,SEL))objc_msgSend)(settings,sel);
}

static void (*WBRefreshHost)(WBWindowHistory *);
static BOOL WBPendingHost(WBWindowHistory *h) {
    return h && h->generation == WBHistoryGeneration && WBState.enabled &&
           WBState.free_resize_grid && WBAdaptiveResize && h->lastCanvas.width > 0 &&
           h->lastCanvas.width == h->window.width && h->lastCanvas.height == h->window.height;
}

// Convert from container coordinates once, at the point where SpringBoard
// prepares the client's scene. Never rewrite arbitrary FBScene updates.
static void hook_modify(id handle,SEL cmd,id settings,id context,id entity) {
    orig_modify(handle,cmd,settings,context,entity);
    if (!WBAdaptiveResize || !WBAdaptive(WBGetObject(handle,"application"),YES) ||
        ![settings respondsToSelector:@selector(frame)]) return;
    CGRect frame = ((CGRect(*)(id,SEL))objc_msgSend)(settings,@selector(frame));
    if (!WBExpandable(0.5,frame.size.width) || !WBExpandable(0.5,frame.size.height)) return;
    long long orientation = WBOrientation(settings,"interfaceOrientation");
    long long device = WBOrientation(settings,"deviceOrientation");
    CGSize screen = UIScreen.mainScreen.bounds.size;
    WBSize input = {frame.size.width,frame.size.height}, output;
    WBWindowHistory *history = WBHistoryForHandle(handle);
    WBSize window = history ? history->window : (WBSize){0};
    BOOL legacy = WBLegacyCanvas(input,window,(WBSize){screen.width,screen.height},orientation,device,&output);
    if ((legacy || WBSceneCanvas(input,MAX(screen.width,screen.height),orientation,device,&output)) &&
        [settings respondsToSelector:@selector(setFrame:)]) {
        frame.size = CGSizeMake(output.width,output.height);
        ((void(*)(id,SEL,CGRect))objc_msgSend)(settings,@selector(setFrame:),frame);
        if (legacy) atomic_fetch_add(&gReflow,1);
        else atomic_fetch_add(&gFlip,1);
    }
    if (history) {
        if (WBRefreshHost) {
            if (legacy && orientation >= 3 && device >= 3 &&
                [settings respondsToSelector:@selector(setFrame:)]) {
                history->lastCanvas = window;
                ++history->hostRevision;
                WBRefreshHost(history);
            } else if (orientation < 3 || device < 3 ||
                       fabs(frame.size.height-window.width)>0.5 ||
                       fabs(frame.size.width-window.height)>0.5) {
                history->lastCanvas = (WBSize){0};
            }
        }
        history->committed = (orientation == 1 || orientation == 2) && (device == 3 || device == 4)
            ? (WBSize){frame.size.width,frame.size.height} : (WBSize){0};
    }
    if (NSThread.isMainThread) {
        id app = WBGetObject(handle, "application");
        if (app) objc_setAssociatedObject(app, &WBKeyboardPose,
            orientation == 1 && (device == 3 || device == 4) ? @(device) : nil,
            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    double scale = UIScreen.mainScreen.scale;
    atomic_store(&gWindowW,(int)round(window.width*scale));
    atomic_store(&gWindowH,(int)round(window.height*scale));
    atomic_fetch_add(&gHandleQueries,1);
    atomic_store(&gFrameW,(int)round(frame.size.width*scale));
    atomic_store(&gFrameH,(int)round(frame.size.height*scale));
    atomic_store(&gOrient,(int)orientation);
    atomic_store(&gDevice,(int)device);
}

static BOOL hook_sceneResize(id app, SEL cmd) {
    BOOL native = orig_sceneResize(app,cmd);
    if (native || !WBAdaptive(app,YES)) return native;
    atomic_fetch_add(&gSceneQueries,1);
    return YES;
}
static BOOL hook_viewResize(id app, SEL cmd) {
    BOOL native = orig_viewResize(app,cmd);
    if (native || !WBAdaptive(app,YES)) return native;
    atomic_fetch_add(&gViewQueries,1);
    return YES;
}
static BOOL hook_mixed(id app, SEL cmd, NSUInteger style, id display) {
    BOOL native = orig_mixed(app,cmd,style,display);
    if (native || !WBAdaptive(app,YES)) return native;
    atomic_fetch_add(&gMixedQueries,1);
    return YES;
}

static _Thread_local BOOL WBResolvingItem;
static id hook_layoutRestriction(id obj,SEL cmd,id item) {
    id result = orig_layoutRestriction(obj,cmd,item);
    if (!result || WBResolvingItem || !WBState.enabled || !WBState.free_resize_grid ||
        ![NSThread isMainThread]) return result;
    // Resolve the associated handle through the same calculator that owns
    // the item's layout. On systems without that accessor skip restoration.
    WBWindowHistory *history = nil;
    if (WBHandleForItem && item) {
        WBResolvingItem = YES;
        @try {
            id handle = ((id(*)(id,SEL,id))objc_msgSend)(obj,WBHandleForItem,item);
            history = WBHistoryForHandle(handle);
        } @finally { WBResolvingItem = NO; }
    }
    if (objc_getAssociatedObject(result,kWBHistory) != history)
        objc_setAssociatedObject(result,kWBHistory,history,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (history) atomic_fetch_add(&gWindowItems,1);
    SEL flags=sel_registerName("layoutRestrictions");
    if ([result respondsToSelector:flags]) atomic_store(&gWindowRestrictions,(int)((NSUInteger(*)(id,SEL))objc_msgSend)(result,flags));
    return result;
}
static BOOL WBLiquidGlassControlsEnabled = YES;
static BOOL WBAutoHide = YES;
static BOOL WBKeepLeftStripEnabled = YES;
static char WBModel[64] = "unknown";

static NSHashTable<UIViewController *> *WBControllers;
static atomic_int gHostScans,gHostMatches,gHostChanges;

// Only inspect the visible Stage Manager windows containing our controls.
// A compatibility host is still laying out 1024x768 points, while its
// transform maps those bounds exactly to the committed scene dimensions.
static void WBInspectStage(UIView *v, WBSize window, NSMutableArray *matches,
                           NSMutableString *trace, unsigned depth, BOOL inScene) {
    if (depth>48 || v.hidden || v.alpha<0.01) return;
    NSString *name=NSStringFromClass(v.class);
    BOOL scene = inScene || [name containsString:@"SceneView"] ||
                 [name containsString:@"SceneHost"] || [name containsString:@"ApplicationScene"];
    CGRect b=v.bounds;
    CGAffineTransform t=v.transform;
    BOOL legacy = b.size.width == 1024 && b.size.height == 768;
    WBSize mapped;
    CGSize screen=UIScreen.mainScreen.bounds.size;
    if (legacy && scene && CATransform3DIsAffine(v.layer.transform) &&
        WBHostReference((WBSize){b.size.width,b.size.height},window,
                        (WBSize){screen.width,screen.height},3,&mapped) &&
        WBStaleMapping(mapped,t.a,t.b,t.c,t.d) &&
        fabs(b.origin.x)<0.5 && fabs(b.origin.y)<0.5 &&
        fabs(t.tx)<0.5 && fabs(t.ty)<0.5) [matches addObject:v];
    if (trace.length < 16000 && b.size.width>220 && b.size.height>180 &&
        (scene || legacy || !CGAffineTransformIsIdentity(t) ||
         [name containsString:@"Container"] || [name containsString:@"Host"])) {
        [trace appendFormat:@"%u %@ bounds=%.1fx%.1f frame=%.1fx%.1f map=%.4f,%.4f,%.4f,%.4f offset=%.1f,%.1f\n",
         depth,name,b.size.width,b.size.height,v.frame.size.width,v.frame.size.height,t.a,t.b,t.c,t.d,t.tx,t.ty];
    }
    for (UIView *sub in v.subviews) WBInspectStage(sub,window,matches,trace,depth+1,scene);
}

static void WBUpdateHost(WBWindowHistory *h) {
    if (!WBPendingHost(h)) return;
    atomic_fetch_add(&gHostScans,1);
    NSMutableSet *windows = [NSMutableSet set];
    for (UIViewController *c in WBControllers.allObjects) {
        UIWindow *w = c.viewIfLoaded.window;
        if (w && !w.hidden) [windows addObject:w];
    }
    if (!windows.count) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (!w.hidden && [NSStringFromClass(w.class) containsString:@"Switcher"])
                    [windows addObject:w];
            }
        }
    }
    WBSize target=h->lastCanvas;
    NSMutableArray<UIView *> *matches=[NSMutableArray array];
    NSMutableString *trace=[NSMutableString stringWithFormat:@"stageWindows=%lu target=%.1fx%.1f\n",
                             (unsigned long)windows.count,target.width,target.height];
    for (UIWindow *w in windows) WBInspectStage(w,target,matches,trace,0,NO);
    atomic_store(&gHostMatches,(int)matches.count);
    if (matches.count==1) {
        UIView *host=matches.firstObject;
        CGRect frame=host.frame;
        [UIView performWithoutAnimation:^{
            host.transform=CGAffineTransformIdentity;
            host.frame=frame;
            [host setNeedsLayout];
        }];
        atomic_fetch_add(&gHostChanges,1);
    }
    for (NSString *name in @[@"SBDeviceApplicationSceneView",@"SBDeviceApplicationSceneHandle",
                             @"SBDeviceApplicationSceneViewController",@"FBSceneHostView"]) {
        Class cls=NSClassFromString(name);
        if (!cls) continue;
        unsigned count=0;
        Method *methods=class_copyMethodList(cls,&count);
        for (unsigned k=0;k<count;k++) {
            NSString *method=NSStringFromSelector(method_getName(methods[k]));
            if ([method localizedCaseInsensitiveContainsString:@"referenceSize"] ||
                [method localizedCaseInsensitiveContainsString:@"hostedContext"] ||
                [method localizedCaseInsensitiveContainsString:@"sceneViewWith"] ||
                [method localizedCaseInsensitiveContainsString:@"scaleMode"])
                [trace appendFormat:@"%@ %@ %s\n",name,method,method_getTypeEncoding(methods[k])];
        }
        free(methods);
    }
    [trace writeToFile:@"/tmp/wb_host_layout.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

// Debounce on the main thread. A changed drag schedules one new check,
// and disabled, replaced, fullscreen or rotated scenes are ignored.
static void WBScheduleHost(WBWindowHistory *h) {
    if (h->queued) return;
    h->queued=YES;
    unsigned revision=h->hostRevision;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,160*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        h->queued=NO;
        if (!WBPendingHost(h)) return;
        if (revision!=h->hostRevision) { WBScheduleHost(h); return; }
        WBUpdateHost(h);
    });
}

static const void *kWBPillAssocKey = &kWBPillAssocKey;

// Live telemetry counters
static atomic_int gStatMGBool = 0;
static atomic_int gStatMGInt = 0;
static atomic_int gStatMGCopyErr = 0;

static atomic_int gAutoLayouts, gDockRestored;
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
static CGSize (*orig_settingsMinDefSize)(id, SEL, CGRect, double) = NULL;
static BOOL (*orig_shouldPreferStripHidden)(id, SEL, id, long long) = NULL;
static id (*orig_layoutAttrsForBounds)(id, SEL, CGRect, CGRect, long long, double, double, BOOL, BOOL, BOOL, BOOL) = NULL;
static BOOL (*orig_rasterizeScaledApps)(id, SEL) = NULL;

static CGSize (*orig_nearest17)(id,SEL,CGSize,NSUInteger,CGRect,long long,id,double,id);
static CGSize (*orig_nearest)(id,SEL,CGSize,CGRect,long long,id,double,id);
static CGSize (*orig_genericNearest)(id,SEL,CGSize,id,id,CGRect);
static _Thread_local BOOL WBInSizeQuery;
static SEL widthList, heightList;
static CGSize (*orig_minGrid)(id,SEL,CGRect,long long,id,double,id);
static atomic_int gRestored;
static atomic_int gMinChecks,gMinPortrait,gExact,gResultW,gResultH;
static atomic_int gPortrait, gPresetW, gPresetH;
static atomic_int gPropW, gPropH, gCountW, gCountH;
static atomic_int gProposals, gAdjusted, gGeneric, gNativeW, gNativeH, gFreeW, gFreeH;
static id (*orig_autoLayout)(id, SEL, id, id, id, id, double, CGRect, double, BOOL, BOOL);
static _Thread_local BOOL WBInDragLayout;
static const void *kWBDockKey = &kWBDockKey;
static CGRect (*orig_stageArea)(id, SEL, id, id, double, CGRect, BOOL, BOOL, double);
static atomic_int gStageQueries, gStageTrimmed, gGridCapped;
static atomic_int gLastDock, gLastStageH, gLastGridLimit;
// ContinuousExpose strip & live reflow hooks
static BOOL (*orig_dragExceedsWidthHideStrip)(id, SEL) = NULL;
static BOOL (*orig_dragWantsSceneResize)(id, SEL, id) = NULL;
static BOOL (*orig_fsWantsSceneResize)(id, SEL, id) = NULL;
static BOOL (*orig_fsExceedsWidthHideStrip)(id, SEL) = NULL;
static BOOL (*orig_fsWantsHoverDismissStrip)(id, SEL) = NULL;
static double (*orig_modelWidthThreshold)(id, SEL) = NULL;
static void (*orig_modelSetWidthThreshold)(id, SEL, double) = NULL;
static double (*orig_ctrlWidthThreshold)(id, SEL, id, id, CGRect) = NULL;
static double (*orig_destWidthThreshold)(id, SEL) = NULL;

// SBSwitcherChamoisLayoutAttributes hooks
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
    if (!WBState.enabled) return;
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
    if (WBState.enabled) WBRepairIconControllerOnObject(selfObj);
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

#import "WBPreferenceRead.h"
#import "WBCorners.h"

// Sandboxed clients may only see an obsolete preferences mirror.
// SpringBoard is the authority for the effective resize policy.
static void WBPublishListPolicy(void) {
    static int token;
    static BOOL available;
    static dispatch_once_t once;
    dispatch_once(&once,^{available=notify_register_check(WB_LIST_POLICY,&token)==NOTIFY_STATUS_OK;});
    if (available) {
        BOOL enabled=WBState.enabled && WBState.free_resize_grid && WBAdaptiveResize;
        if (notify_set_state(token,enabled?1:2)==NOTIFY_STATUS_OK) notify_post(WB_LIST_POLICY);
    }
}

static void WBReloadConfig(void) {
    WBConfig cfg = WBDefaultConfig(WBModel);
    BOOL liquidGlass = YES;
    BOOL keepStrip = YES;
    CFPreferencesAppSynchronize(WB_DOMAIN);
    NSDictionary *disk = WBPrefsSnapshot();
    id (^getVal)(NSString *) = ^id(NSString *k) { return WBPrefValue(disk,k); };
    id v = nil;
    if ((v = getVal(@"Enabled")) && [v respondsToSelector:@selector(boolValue)]) cfg.enabled = [v boolValue];
    if ((v = getVal(@"UnlockStageManager")) && [v respondsToSelector:@selector(boolValue)]) cfg.unlock_stage_manager = [v boolValue];
    if ((v = getVal(@"UnlockExternalDisplay")) && [v respondsToSelector:@selector(boolValue)]) cfg.unlock_external_display = [v boolValue];
    if ((v = getVal(@"FreeResizeGrid")) && [v respondsToSelector:@selector(boolValue)]) cfg.free_resize_grid = [v boolValue];
    if ((v = getVal(@"LiquidGlassControls")) && [v respondsToSelector:@selector(boolValue)]) liquidGlass = [v boolValue];
    if ((v = getVal(@"KeepLeftStrip")) && [v respondsToSelector:@selector(boolValue)]) keepStrip = [v boolValue];
    v = getVal(@"AdaptiveResize") ?: getVal(@"NarrowPortrait");
    WBAdaptiveResize = ![v respondsToSelector:@selector(boolValue)] || [v boolValue];
    ++WBHistoryGeneration;
    WBState = WBNormalizeConfig(cfg);
    WBLiquidGlassControlsEnabled = liquidGlass;
    v=getVal(@"AutoHideControls");
    WBAutoHide=![v respondsToSelector:@selector(boolValue)] || [v boolValue];
    WBKeepLeftStripEnabled = keepStrip;
    v = getVal(@"FourCorners");
    WBFourCorners = ![v respondsToSelector:@selector(boolValue)] || [v boolValue];
}

static void WBWriteStatsFile(void) {
    NSString *s = [NSString stringWithFormat:
        @"WindowBoost %s model=%s enabled=%d unlockSM=%d freeResize=%d keepStrip=%d liquidGlass=%d\n"
         "mgBool=%d mgInt=%d mgCopyErr=%d iconCtrlRepaired=%d recentsAfterAdd=%d\n"
         "autoLayouts=%d dragHideStrip=%d gridW=%d gridH=%d layoutAttrs=%d stripPref=%d stripOverlap=%d liquidPills=%d\n",
        WB_VERSION, WBModel, WBState.enabled, WBState.unlock_stage_manager,
        WBState.free_resize_grid, WBKeepLeftStripEnabled, WBLiquidGlassControlsEnabled,
        atomic_load(&gStatMGBool), atomic_load(&gStatMGInt), atomic_load(&gStatMGCopyErr),
        atomic_load(&gStatIconCtrlRepaired), atomic_load(&gStatRecentsAfterAdd),
        atomic_load(&gAutoLayouts), atomic_load(&gStatDragHideStrip),
        atomic_load(&gStatGridW), atomic_load(&gStatGridH),
        atomic_load(&gStatLayoutAttrs), atomic_load(&gStatStripPref), atomic_load(&gStatStripOverlap),
        atomic_load(&gStatLiquidPills)];
    s = [s stringByAppendingFormat:@"stageQueries=%d trimmed=%d gridCapped=%d dockRestored=%d dock=%d stageHeight=%d heightLimit=%d\n",
         atomic_load(&gStageQueries), atomic_load(&gStageTrimmed), atomic_load(&gGridCapped),
         atomic_load(&gDockRestored), atomic_load(&gLastDock), atomic_load(&gLastStageH), atomic_load(&gLastGridLimit)];
    s = [s stringByAppendingFormat:@"hostAPI=%d scans=%d matched=%d applied=%d\n",
        !!WBRefreshHost,atomic_load(&gHostScans),atomic_load(&gHostMatches),atomic_load(&gHostChanges)];
    s = [s stringByAppendingFormat:@"resize=%d/%d proposals=%d adjusted=%d generic=%d nativePixels=%dx%d freePixels=%dx%d\n",
        !!(orig_nearest || orig_nearest17), !!orig_genericNearest, atomic_load(&gProposals),atomic_load(&gAdjusted),
        atomic_load(&gGeneric),atomic_load(&gNativeW),atomic_load(&gNativeH),atomic_load(&gFreeW),atomic_load(&gFreeH)];
    s = [s stringByAppendingFormat:@"requested=%dx%d anchors=%dx%d portrait=%d lastPreset=%dx%d min=%d/%d exact=%d out=%dx%d adaptive=%d restored=%d item=%d flags=%d scene=%d view=%d mix=%d handle=%d flip=%d frame=%dx%d orient=%d device=%d window=%dx%d reflow=%d\n",
        atomic_load(&gPropW),atomic_load(&gPropH),atomic_load(&gCountW),atomic_load(&gCountH),
        atomic_load(&gPortrait),atomic_load(&gPresetW),atomic_load(&gPresetH),
        atomic_load(&gMinPortrait),atomic_load(&gMinChecks),atomic_load(&gExact),
        atomic_load(&gResultW),atomic_load(&gResultH),WBAdaptiveResize,atomic_load(&gRestored),
        atomic_load(&gWindowItems),atomic_load(&gWindowRestrictions),
        atomic_load(&gSceneQueries),atomic_load(&gViewQueries),atomic_load(&gMixedQueries),
        atomic_load(&gHandleQueries),atomic_load(&gFlip),atomic_load(&gFrameW),
        atomic_load(&gFrameH),atomic_load(&gOrient),atomic_load(&gDevice),atomic_load(&gWindowW),atomic_load(&gWindowH),atomic_load(&gReflow)];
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

// Keep native grid anchors for default placement and for compatibility apps.
// Only the proposed-size resolver interpolates between those anchors.
static NSArray *WBIncludeMinimum(NSArray *orig, double minimum, double available) {
    if (!WBState.enabled || !WBState.free_resize_grid || ![orig isKindOfClass:NSArray.class] ||
        orig.count < 2 || !WBExpandable(minimum, available) ||
        ![orig.firstObject isKindOfClass:NSNumber.class] || [orig.firstObject doubleValue] <= minimum) return orig;
    return [@[@(minimum)] arrayByAddingObjectsFromArray:orig];
}

@interface NSObject (WBLayoutGeometry)
- (BOOL)requiresFullScreen;
- (BOOL)prefersDockHidden;
- (double)maximumWindowHeightWithDock;
@end

static BOOL WBWindowed(id attrs) {
    return [attrs respondsToSelector:@selector(requiresFullScreen)] && ![attrs requiresFullScreen];
}

static double WBDockLimit(id attrs) {
    if (!WBState.enabled || !WBState.free_resize_grid || !WBWindowed(attrs) ||
        ![attrs respondsToSelector:@selector(prefersDockHidden)] || [attrs prefersDockHidden] ||
        ![attrs respondsToSelector:@selector(maximumWindowHeightWithDock)]) return 0;
    double h = [attrs maximumWindowHeightWithDock];
    if (!isfinite(h) || h < 220 || h > 16384) return 0;
    atomic_store(&gLastGridLimit, (int)round(h));
    return h;
}

static double WBGridAxis(double requested, double native, NSArray *stops, double available, double scale) {
    if (![stops isKindOfClass:NSArray.class] || stops.count < 2 ||
        ![stops.firstObject isKindOfClass:NSNumber.class] || ![stops.lastObject isKindOfClass:NSNumber.class]) return native;
    return WBContinuous(requested, native, [stops.firstObject doubleValue],
                        [stops.lastObject doubleValue], available, scale);
}

static CGSize hook_genericNearest(id obj, SEL cmd, CGSize size, id widths, id heights, CGRect bounds) {
    CGSize native = orig_genericNearest(obj,cmd,size,widths,heights,bounds);
    if (WBInSizeQuery || !WBState.enabled || !WBState.free_resize_grid) return native;
    atomic_fetch_add(&gGeneric,1);
    double scale = UIScreen.mainScreen.scale;
    return CGSizeMake(WBGridAxis(size.width,native.width,widths,bounds.size.width,scale),
                      WBGridAxis(size.height,native.height,heights,bounds.size.height,scale));
}

static BOOL WBTwoPresets(id obj,CGRect bounds,long long orientation,id restrictions,double scale,id attrs) {
    if (!widthList || !heightList) return NO;
    typedef NSArray *(*ListFn)(id,SEL,CGRect,long long,id,double,id);
    NSArray *w = ((ListFn)objc_msgSend)(obj,widthList,bounds,orientation,restrictions,scale,attrs);
    NSArray *h = ((ListFn)objc_msgSend)(obj,heightList,bounds,orientation,restrictions,scale,attrs);
    return [w isKindOfClass:NSArray.class] && [h isKindOfClass:NSArray.class] && w.count==2 && h.count==2;
}

// The final placement pass can also query a minimum independently of the drag.
static CGSize hook_minGrid(id obj,SEL cmd,CGRect bounds,long long orientation,id restrictions,double scale,id attrs) {
    CGSize native = orig_minGrid(obj,cmd,bounds,orientation,restrictions,scale,attrs);
    if (WBInSizeQuery || !WBState.enabled || !WBState.free_resize_grid || !WBWindowed(attrs)) return native;
    atomic_fetch_add(&gMinChecks,1);
    if (native.height <= 320 || !WBPortraitPreset((WBSize){native.width,native.height})) return native;
    WBInSizeQuery = YES;
    @try {
        if (WBTwoPresets(obj,bounds,orientation,restrictions,scale,attrs)) {
            atomic_fetch_add(&gMinPortrait,1);
            return CGSizeMake(240,320);
        }
        return native;
    } @finally { WBInSizeQuery = NO; }
}

// Ask the app-specific resolver for the legal range. Do not change the
// grid itself, or build a cross product of thousands of sizes per frame.
static CGSize hook_nearest17(id obj, SEL cmd, CGSize proposed, NSUInteger count, CGRect bounds, long long orientation,
                           id restrictions, double scale, id attrs) {
    if (WBInSizeQuery || !WBState.enabled || !WBState.free_resize_grid || !WBWindowed(attrs) ||
        CGRectIsEmpty(bounds) || !WBExpandable(0.5,bounds.size.width) || !WBExpandable(0.5,bounds.size.height))
        return (orig_nearest17 ? orig_nearest17(obj,cmd,proposed,count,bounds,orientation,restrictions,scale,attrs)
                               : orig_nearest(obj,cmd,proposed,bounds,orientation,restrictions,scale,attrs));
    WBInSizeQuery = YES;
    @try {
        CGSize native = (orig_nearest17 ? orig_nearest17(obj,cmd,proposed,count,bounds,orientation,restrictions,scale,attrs)
                               : orig_nearest(obj,cmd,proposed,bounds,orientation,restrictions,scale,attrs));
        WBWindowHistory *history = restrictions && [NSThread isMainThread]
            ? objc_getAssociatedObject(restrictions,kWBHistory) : nil;
        if (history && history->generation != WBHistoryGeneration) history = nil;
        if (history) history->window = (WBSize){0};
        atomic_fetch_add(&gProposals,1);
        if (CGSizeEqualToSize(proposed,native)) {
            atomic_fetch_add(&gExact,1);
            if (history && isfinite(native.width) && isfinite(native.height) &&
                native.width <= bounds.size.width && native.height < bounds.size.height - 0.5 &&
                native.width >= 240 && native.height >= 220)
                history->window = (WBSize){native.width,native.height};
        }
        if (CGSizeEqualToSize(proposed,native) || !isfinite(scale) || scale < 1 || scale > 8 ||
            proposed.width <= 0 || proposed.height <= 0 || !isfinite(proposed.width) || !isfinite(proposed.height) ||
            WBFullHeight(0,proposed.height,0,bounds.size.height))
            return native;
        if (!widthList || !heightList) return native;
        typedef NSArray *(*ListFn)(id,SEL,CGRect,long long,id,double,id);
        NSArray *widths = ((ListFn)objc_msgSend)(obj,widthList,bounds,orientation,restrictions,scale,attrs);
        NSArray *heights = ((ListFn)objc_msgSend)(obj,heightList,bounds,orientation,restrictions,scale,attrs);
        if (![widths isKindOfClass:NSArray.class] || ![heights isKindOfClass:NSArray.class]) return native;
        atomic_store(&gCountW,(int)widths.count);
        atomic_store(&gCountH,(int)heights.count);
        atomic_store(&gPropW,(int)round(MIN(proposed.width,16384)*scale));
        atomic_store(&gPropH,(int)round(MIN(proposed.height,16384)*scale));
        double limit = WBDockLimit(attrs);
        WBSize committed = history ? history->committed : (WBSize){0};
        if (!orig_nearest17 && WBAdaptiveResize && committed.height > 0 &&
            widths.count > 2 && heights.count > 2 && bounds.size.width > bounds.size.height &&
            committed.height <= bounds.size.height) {
            CGSize display = UIScreen.mainScreen.bounds.size;
            WBSize screen = {MAX(display.width,display.height),MIN(display.width,display.height)};
            if (WBReturnToPortrait(committed,(WBSize){proposed.width,proposed.height},
                                   screen,limit,scale,WBInDragLayout)) {
                atomic_fetch_add(&gRestored,1);
                history->window = committed;
                return CGSizeMake(committed.width,committed.height);
            }
        }
        if (widths.count == 2 && heights.count == 2 && isfinite(native.width) && isfinite(native.height)
            && native.width > 0 && native.height > 0 && native.width <= 16384 && native.height <= 16384) {
            atomic_store(&gPresetW,(int)round(native.width*scale));
            atomic_store(&gPresetH,(int)round(native.height*scale));
            WBSize portrait, request = {proposed.width,proposed.height};
            WBSize room = {bounds.size.width,limit ? MIN(bounds.size.height,limit) : bounds.size.height};
            if (!orig_nearest17 && history && !WBInDragLayout && request.width > request.height &&
                room.width == history->room.width && room.height == history->room.height &&
                WBPortraitPreset((WBSize){native.width,native.height}) && history->preset.height > 0) {
                request = history->preset;
                atomic_fetch_add(&gRestored,1);
            }
            if (WBPortraitResize(request,
                                 (WBSize){native.width, native.height},
                                 room,
                                 scale,&portrait)) {
                if (history && proposed.width < proposed.height && fabs(request.width - portrait.width) <= 1) {
                    history->preset = portrait;
                    history->room = room;
                }
                atomic_store(&gResultW,(int)round(portrait.width*scale));
                atomic_store(&gResultH,(int)round(portrait.height*scale));
                atomic_fetch_add(&gPortrait,1);
                if (history) history->window = portrait;
                return CGSizeMake(portrait.width,portrait.height);
            }
        }
        if (WBFullHeight(0,native.height,0,bounds.size.height)) return native;
        double availableH = (limit && native.height <= limit) ? MIN(bounds.size.height,limit) : bounds.size.height;
        CGSize size = CGSizeMake(WBGridAxis(proposed.width,native.width,widths,bounds.size.width,scale),
                                 WBGridAxis(MIN(proposed.height,availableH),native.height,heights,availableH,scale));
        if (history && widths.count > 2 && heights.count > 2 &&
            size.width <= bounds.size.width && size.height < bounds.size.height - 0.5 &&
            size.width >= 240 && size.height >= 220)
            history->window = (WBSize){size.width,size.height};
        if (!CGSizeEqualToSize(size,native)) {
            atomic_fetch_add(&gAdjusted,1);
            atomic_store(&gNativeW,(int)round(native.width*scale));
            atomic_store(&gNativeH,(int)round(native.height*scale));
            atomic_store(&gFreeW,(int)round(size.width*scale));
            atomic_store(&gFreeH,(int)round(size.height*scale));
        }
        return size;
    } @finally {
        WBInSizeQuery = NO;
    }
}

static CGSize hook_nearest(id obj, SEL cmd, CGSize proposed, CGRect bounds, long long orientation,
                           id restrictions, double scale, id attrs) {
    return hook_nearest17(obj,cmd,proposed,0,bounds,orientation,restrictions,scale,attrs);
}

// Keep oversized stops out of the visible-dock grid. SpringBoard chooses the final app size.
static id hook_gridHeights(id obj, SEL cmd) {
    NSArray *heights = orig_gridHeights(obj, cmd);
    double limit = WBDockLimit(obj);
    if (!limit || ![heights isKindOfClass:NSArray.class] || heights.count < 2 ||
        ![heights.lastObject isKindOfClass:NSNumber.class] || [heights.lastObject doubleValue] <= limit) return heights;
    NSUInteger n = heights.count;
    while (n && [heights[n-1] isKindOfClass:NSNumber.class] && [heights[n-1] doubleValue] > limit) --n;
    if (!n || n == heights.count) return heights;
    atomic_fetch_add(&gGridCapped, 1);
    return [heights subarrayWithRange:NSMakeRange(0, n)];
}

#import "WBPosition16.h"

// SpringBoard recomputes the stage when switching the front window, even
// without a resize gesture. Keep a measurement per controller and display
// geometry. Never carry it into a hidden dock, full screen or a rotation.
static id hook_autoLayout(id obj, SEL cmd, id model, id attrs, id dragging, id before,
                          double dock, CGRect bounds, double scale, BOOL stripHidden, BOOL dockHidden) {
    BOOL previous = WBInDragLayout;
    WBInDragLayout = previous || dragging != nil || before != nil;
    @try {
        if (NSThread.isMainThread) {
            BOOL visible = WBState.enabled && WBState.free_resize_grid && WBWindowed(attrs) &&
                           !dockHidden && [attrs respondsToSelector:@selector(prefersDockHidden)] &&
                           ![attrs prefersDockHidden];
            NSValue *value = objc_getAssociatedObject(obj, kWBDockKey);
            WBDockSample sample = {0};
            if (value) [value getValue:&sample size:sizeof(sample)];
            WBDockSample old = sample;
            double resolved = WBResolveDock(&sample, bounds.size.width, bounds.size.height, scale,
                                            dock, visible, WBInDragLayout);
            if (memcmp(&old, &sample, sizeof(sample)) != 0) {
                NSValue *next = sample.dock ? [NSValue value:&sample withObjCType:@encode(WBDockSample)] : nil;
                objc_setAssociatedObject(obj, kWBDockKey, next, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (resolved > dock) atomic_fetch_add(&gDockRestored, 1);
            dock = resolved;
            if (!WBInDragLayout) atomic_fetch_add(&gAutoLayouts, 1);
        }
        id result=orig_autoLayout(obj, cmd, model, attrs, dragging, before, dock, bounds, scale, stripHidden, dockHidden);
        if (!WBBounds16 || !NSThread.isMainThread || !WBWindowed(attrs)) return result;
        return WBKeepStageY16(model,result,bounds,dockHidden?0:dock);
    } @finally {
        WBInDragLayout = previous;
    }
}

static CGRect hook_stageArea(id obj, SEL cmd, id model, id attrs, double dock, CGRect bounds,
                             BOOL stripHidden, BOOL dockHidden, double threshold) {
    CGRect area = orig_stageArea(obj, cmd, model, attrs, dock, bounds, stripHidden, dockHidden, threshold);
    if (WBInDragLayout || !WBState.enabled || !WBState.free_resize_grid || !WBWindowed(attrs) ||
        dockHidden || ![attrs respondsToSelector:@selector(prefersDockHidden)] || [attrs prefersDockHidden] ||
        CGRectIsEmpty(area) || CGRectIsEmpty(bounds) || !isfinite(dock) || dock <= 0 ||
        dock >= bounds.size.height || bounds.size.height > 16384 || area.size.height > 16384) return area;
    atomic_fetch_add(&gStageQueries, 1);
    BOOL fullHeight = WBFullHeight(CGRectGetMinY(area), area.size.height, CGRectGetMinY(bounds), bounds.size.height);
    double h = WBStageHeight(CGRectGetMinY(area), area.size.height, CGRectGetMaxY(bounds), dock, dockHidden, fullHeight);
    if (h < area.size.height) {
        area.size.height = h;
        atomic_fetch_add(&gStageTrimmed, 1);
    }
    atomic_store(&gLastDock, (int)round(dock));
    atomic_store(&gLastStageH, (int)round(h));
    return area;
}

static id hook_settingsGridWidths(id selfObj, SEL _cmd, double safeW, double minW, double spacing) {
    id orig = orig_settingsGridWidths ? orig_settingsGridWidths(selfObj, _cmd, safeW, minW, spacing) : nil;
    atomic_fetch_add(&gStatGridW, 1);
    return WBIncludeMinimum(orig, 240.0, safeW);
}

static id hook_settingsGridHeights(id selfObj, SEL _cmd, double safeH, double minH, double spacing) {
    id orig = orig_settingsGridHeights ? orig_settingsGridHeights(selfObj, _cmd, safeH, minH, spacing) : nil;
    atomic_fetch_add(&gStatGridH, 1);
    return WBIncludeMinimum(orig, 220.0, safeH);
}

static CGSize hook_settingsMinDefSize(id selfObj, SEL _cmd, CGRect bounds, double stripW) {
    CGSize orig = orig_settingsMinDefSize ? orig_settingsMinDefSize(selfObj, _cmd, bounds, stripW) : CGSizeMake(320, 320);
    if (WBState.enabled && WBState.free_resize_grid) {
        return CGSizeMake(MIN(orig.width, 240.0), MIN(orig.height, 220.0));
    }
    return orig;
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
            if (WBState.free_resize_grid && !requiresFullScreen) {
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

#import "WBWindowCommands.h"

#import "WBChrome.h"
#import "WBFloat.h"
#import "WBDockDrop.h"
#import "WBWindowSupport.h"
#import "WBTrafficView.h"

static const void *WBSizeKey=&WBSizeKey;
static void WBAttachLiquidGlassControls(UIViewController *vc, UIView *dotsView) {
    if (!vc.isViewLoaded) return;
    if (!dotsView && [vc respondsToSelector:sel_registerName("dotsView")])
        dotsView = ((id (*)(id, SEL))objc_msgSend)(vc, sel_registerName("dotsView"));
    WBManageDots(vc,dotsView,WBState.enabled && WBLiquidGlassControlsEnabled);
    if (!WBState.enabled || !WBLiquidGlassControlsEnabled) {
        WBLiquidTrafficPillView *old = objc_getAssociatedObject(vc, kWBPillAssocKey);
        [objc_getAssociatedObject(vc,WBSizeKey) removeFromSuperview];
        objc_setAssociatedObject(vc,WBSizeKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (old) { [old removeFromSuperview]; objc_setAssociatedObject(vc, kWBPillAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }

        return;
    }

    @try {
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
            [objc_getAssociatedObject(vc,WBSizeKey) removeFromSuperview];
            WBSceneSizeObserver *observer=[[WBSceneSizeObserver alloc] initWithFrame:host.bounds];
            observer.userInteractionEnabled=NO;
            observer.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
            observer.pill=pill;
            [host addSubview:observer];
            objc_setAssociatedObject(vc,WBSizeKey,observer,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [host addSubview:pill];
        }
        // Position cleanly at top-left of vc.view (using safe inset below status bar)
        CGFloat pillY = 10.0;
        if (dotsView && dotsView.superview) {
            CGRect dr = [dotsView.superview convertRect:dotsView.frame toView:host];
            if (dr.size.height > 1.0 && dr.origin.y >= 0.0 && dr.origin.y < 120.0) {
                pillY = MAX(6.0, round(CGRectGetMidY(dr) - 14.0));
            }
        }
        pill.anchor = pillY;
        [pill arrange];
        pill.hidden = NO;
        [pill refreshVisibility];
    } @catch (NSException *e) { (void)e; }
}

static void hook_topAffordanceViewDidLoad(id selfObj, SEL _cmd) {
    if (orig_topAffordanceViewDidLoad) orig_topAffordanceViewDidLoad(selfObj, _cmd);
    if (!WBControllers) WBControllers = [NSHashTable weakObjectsHashTable];
    [WBControllers addObject:selfObj];
    __weak UIViewController *weakVC = (UIViewController *)selfObj;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (weakVC) { WBDRemember(weakVC); WBAttachLiquidGlassControls(weakVC, nil); }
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

#include "WBKeyboard.h"
static void WBInstallSpringBoardHooks(void) {
    WBObserveKeyboard();
    WBInstallCorners();
    WBDInstall();
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion == 17)
        WBRefreshHost = WBScheduleHost;
    Class handle=objc_getClass("SBDeviceApplicationSceneHandle");
    SEL modify=sel_registerName("_modifyApplicationSceneSettings:fromRequestContext:entity:");
    if (WBClassOwnsSelector(handle,modify) && !strcmp(method_getTypeEncoding(class_getInstanceMethod(handle,modify)),"v40@0:8@16@24@32"))
        orig_modify=(__typeof__(orig_modify))method_setImplementation(class_getInstanceMethod(handle,modify),(IMP)hook_modify);
    Class app = objc_getClass("SBApplication");
    SEL scene = sel_registerName("supportsChamoisSceneResizing");
    SEL view = sel_registerName("supportsChamoisViewResizing");
    SEL mixed = sel_registerName("supportsMixedOrientationForSwitcherWindowManagementStyle:displayIdentity:");
    if (WBClassOwnsSelector(app,scene) && !strcmp(method_getTypeEncoding(class_getInstanceMethod(app,scene)),"B16@0:8"))
        orig_sceneResize = (__typeof__(orig_sceneResize))method_setImplementation(class_getInstanceMethod(app,scene),(IMP)hook_sceneResize);
    if (WBClassOwnsSelector(app,view) && !strcmp(method_getTypeEncoding(class_getInstanceMethod(app,view)),"B16@0:8"))
        orig_viewResize = (__typeof__(orig_viewResize))method_setImplementation(class_getInstanceMethod(app,view),(IMP)hook_viewResize);
    if (WBClassOwnsSelector(app,mixed) && !strcmp(method_getTypeEncoding(class_getInstanceMethod(app,mixed)),"B32@0:8Q16@24"))
        orig_mixed = (__typeof__(orig_mixed))method_setImplementation(class_getInstanceMethod(app,mixed),(IMP)hook_mixed);
    Class calculator = objc_getClass("SBDisplayItemLayoutAttributesCalculator");
    SEL lookup = sel_registerName("_deviceApplicationSceneHandleForDisplayItem:");
    if (WBClassOwnsSelector(calculator,lookup) &&
        !strcmp(method_getTypeEncoding(class_getInstanceMethod(calculator,lookup)),"@24@0:8@16"))
        WBHandleForItem = lookup;
    SEL restriction = sel_registerName("layoutRestrictionInfoForItem:");
    if (WBClassOwnsSelector(calculator,restriction)) {
        Method method = class_getInstanceMethod(calculator,restriction);
        if (!strcmp(method_getTypeEncoding(method),"@24@0:8@16"))
            orig_layoutRestriction = (__typeof__(orig_layoutRestriction))method_setImplementation(method,(IMP)hook_layoutRestriction);
    }
    // Check the ABI before installing a hook that passes structs by value.
    Class grid = objc_getClass("SBDisplayItemLayoutGrid");
    SEL nearest = sel_registerName("nearestGridSizeForProposedSize:inBounds:contentOrientation:layoutRestrictionInfo:screenScale:chamoisLayoutAttributes:");
    // iPadOS 17 adds countOnStage: and moves all subsequent arguments.
    SEL counted = sel_registerName("nearestGridSizeForProposedSize:countOnStage:inBounds:contentOrientation:layoutRestrictionInfo:screenScale:chamoisLayoutAttributes:");
    if (grid && WBClassOwnsSelector(grid,counted)) nearest = counted;
    if (grid && !WBClassOwnsSelector(grid,nearest)) grid = object_getClass(grid);
    if (grid && WBClassOwnsSelector(grid,nearest)) {
        SEL w = sel_registerName("allGridWidthsForBounds:contentOrientation:layoutRestrictionInfo:screenScale:chamoisLayoutAttributes:");
        SEL h = sel_registerName("allGridHeightsForBounds:contentOrientation:layoutRestrictionInfo:screenScale:chamoisLayoutAttributes:");
        const char *listABI = "@80@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16q48@56d64@72";
        if (WBClassOwnsSelector(grid,w) && WBClassOwnsSelector(grid,h) &&
            !strcmp(method_getTypeEncoding(class_getInstanceMethod(grid,w)),listABI) &&
            !strcmp(method_getTypeEncoding(class_getInstanceMethod(grid,h)),listABI)) {
            widthList = w;
            heightList = h;
        }
        SEL minGrid = sel_registerName("minGridSizeForBounds:contentOrientation:layoutRestrictionInfo:screenScale:chamoisLayoutAttributes:");
        if (WBClassOwnsSelector(grid,minGrid)) {
            Method minimum = class_getInstanceMethod(grid,minGrid);
            if (!strcmp(method_getTypeEncoding(minimum),"{CGSize=dd}80@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16q48@56d64@72"))
                orig_minGrid = (__typeof__(orig_minGrid))method_setImplementation(minimum,(IMP)hook_minGrid);
        }
        Method m = class_getInstanceMethod(grid,nearest);
        if (nearest == counted && !strcmp(method_getTypeEncoding(m), "{CGSize=dd}104@0:8{CGSize=dd}16Q32{CGRect={CGPoint=dd}{CGSize=dd}}40q72@80d88@96"))
            orig_nearest17 = (__typeof__(orig_nearest17))method_setImplementation(m,(IMP)hook_nearest17);
        else if (nearest != counted && !strcmp(method_getTypeEncoding(m), "{CGSize=dd}96@0:8{CGSize=dd}16{CGRect={CGPoint=dd}{CGSize=dd}}32q64@72d80@88"))
            orig_nearest = (__typeof__(orig_nearest))method_setImplementation(m,(IMP)hook_nearest);
    }
    Class chSettings = objc_getClass("SBSwitcherChamoisSettings");
    if (chSettings) {
        SEL generic = sel_registerName("_nearestGridSizeForSize:gridWidths:gridHeights:bounds:");
        if (WBClassOwnsSelector(chSettings,generic)) {
            Method m = class_getInstanceMethod(chSettings,generic);
            if (!strcmp(method_getTypeEncoding(m), "{CGSize=dd}80@0:8{CGSize=dd}16@32@40{CGRect={CGPoint=dd}{CGSize=dd}}48"))
                orig_genericNearest = (__typeof__(orig_genericNearest))method_setImplementation(m,(IMP)hook_genericNearest);
        }
        Method mGW = class_getInstanceMethod(chSettings, sel_registerName("_gridWidthsForSafeWidth:minimumWidth:stageInterItemSpacing:"));
        if (mGW && method_getNumberOfArguments(mGW) == 5) {
            orig_settingsGridWidths = (id (*)(id, SEL, double, double, double))method_setImplementation(mGW, (IMP)hook_settingsGridWidths);
        }
        Method mGH = class_getInstanceMethod(chSettings, sel_registerName("_gridHeightsForSafeHeight:minimumHeight:stageInterItemSpacing:"));
        if (mGH && method_getNumberOfArguments(mGH) == 5) {
            orig_settingsGridHeights = (id (*)(id, SEL, double, double, double))method_setImplementation(mGH, (IMP)hook_settingsGridHeights);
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

    // 3. Persistent Left Strip + Live Scene Resize during Drag (M2 16.1 + A10X 17.7.11)
    Class dragMod = objc_getClass("SBContinuousExposeWindowDragSwitcherModifier");
    if (dragMod) {
        Method mHS = class_getInstanceMethod(dragMod, sel_registerName("_anyItemExceedsWidthThresholdToHideStrip"));
        if (mHS && WBClassOwnsSelector(dragMod, method_getName(mHS)) && method_getNumberOfArguments(mHS) == 2) orig_dragExceedsWidthHideStrip = (BOOL (*)(id, SEL))method_setImplementation(mHS, (IMP)hook_dragExceedsWidthHideStrip);
        Method mWR = class_getInstanceMethod(dragMod, sel_registerName("wantsSceneResizesHostedContextForAppLayout:"));
        if (mWR && WBClassOwnsSelector(dragMod, method_getName(mWR)) && method_getNumberOfArguments(mWR) == 3) orig_dragWantsSceneResize = (BOOL (*)(id, SEL, id))method_setImplementation(mWR, (IMP)hook_dragWantsSceneResize);
    }
    Class fsMod = objc_getClass("SBFullScreenContinuousExposeSwitcherModifier");
    if (fsMod) {
        Method m1 = class_getInstanceMethod(fsMod, sel_registerName("_anyItemExceedsWidthThresholdToHideStrip"));
        if (m1 && WBClassOwnsSelector(fsMod, method_getName(m1)) && method_getNumberOfArguments(m1) == 2) orig_fsExceedsWidthHideStrip = (BOOL (*)(id, SEL))method_setImplementation(m1, (IMP)hook_fsExceedsWidthHideStrip);
        Method m3 = class_getInstanceMethod(fsMod, sel_registerName("_wantsContinuousExposeHoverGestureForDismissingStrip"));
        if (m3 && WBClassOwnsSelector(fsMod, method_getName(m3)) && method_getNumberOfArguments(m3) == 2) orig_fsWantsHoverDismissStrip = (BOOL (*)(id, SEL))method_setImplementation(m3, (IMP)hook_fsWantsHoverDismissStrip);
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
        SEL layoutModel = sel_registerName("modelByPerformingAutoLayoutForModel:chamoisLayoutAttributes:draggingItem:modelBeforeDragging:floatingDockHeight:bounds:screenScale:prefersStripHidden:prefersDockHidden:");
        if (WBClassOwnsSelector(ovCtrl, layoutModel)) {
            Method m = class_getInstanceMethod(ovCtrl, layoutModel);
            if (!strcmp(method_getTypeEncoding(m), "@104@0:8@16@24@32@40d48{CGRect={CGPoint=dd}{CGSize=dd}}56d88B96B100"))
                orig_autoLayout = (__typeof__(orig_autoLayout))method_setImplementation(m, (IMP)hook_autoLayout);
        }
        SEL stage = sel_registerName("_stageAreaForModel:chamoisLayoutAttributes:floatingDockHeight:bounds:prefersStripHidden:prefersDockHidden:widthThresholdToHideContinuousExposeStrip:");
        if (orig_autoLayout && WBClassOwnsSelector(ovCtrl, stage)) {
            Method m = class_getInstanceMethod(ovCtrl, stage);
            if (!strcmp(method_getTypeEncoding(m), "{CGRect={CGPoint=dd}{CGSize=dd}}88@0:8@16@24d32{CGRect={CGPoint=dd}{CGSize=dd}}40B72B76d80"))
                orig_stageArea = (__typeof__(orig_stageArea))method_setImplementation(m, (IMP)hook_stageArea);
        }
        Method mC = class_getInstanceMethod(ovCtrl, sel_registerName("_widthThresholdToHideContinuousExposeStripForModel:chamoisLayoutAttributes:bounds:"));
        if (mC && method_getNumberOfArguments(mC) == 5) orig_ctrlWidthThreshold = (double (*)(id, SEL, id, id, CGRect))method_setImplementation(mC, (IMP)hook_ctrlWidthThreshold);
    }
    Class destMod = objc_getClass("SBContinuousExposeWindowDragDestinationSwitcherModifier");
    if (destMod) {
        Method mD = class_getInstanceMethod(destMod, sel_registerName("_widthThresholdToHideStrips"));
        if (mD && WBClassOwnsSelector(destMod, method_getName(mD)) && method_getNumberOfArguments(mD) == 2) orig_destWidthThreshold = (double (*)(id, SEL))method_setImplementation(mD, (IMP)hook_destWidthThreshold);
    }

    // 4. SBSwitcherChamoisLayoutAttributes
    Class layout = objc_getClass("SBSwitcherChamoisLayoutAttributes");
    if (layout) {
        Method mGH = class_getInstanceMethod(layout, sel_registerName("gridHeights"));
        if (mGH && WBClassOwnsSelector(layout, @selector(gridHeights)) && !strcmp(method_getTypeEncoding(mGH), "@16@0:8")) orig_gridHeights = (id (*)(id, SEL))method_setImplementation(mGH, (IMP)hook_gridHeights);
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
    WBInstallZoom();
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
        if (!strncmp(WBModel,"iPhone",6)) {
            int ticket;
            notify_register_dispatch("com.tony.windowboost.showPinPrompt",&ticket,dispatch_get_main_queue(),^(__unused int t){ WBRequestSlide(); });
        }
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
            WBPublishListPolicy();
            WBInstallSpringBoardHooks();
        }
        int token = -1;
        notify_register_dispatch(WB_PREFS_CHANGED, &token, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            WBReloadConfig();
            if ([bid isEqualToString:@"com.apple.springboard"]) {
                WBPublishListPolicy();
                if (!WBState.enabled || !WBAdaptiveResize || !WBState.free_resize_grid) {
                    ++WBKeyboardSequence;
                    WBRestoreKeyboard();
                }
                for (UIViewController *vc in WBControllers.allObjects) WBAttachLiquidGlassControls(vc, nil);
                WBRepairSwitcherIconControllers();
                WBWriteStatsFile();
            }
        });
    }
}
