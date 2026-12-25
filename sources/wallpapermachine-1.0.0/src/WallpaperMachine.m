// WallpaperMachine.dylib: Native iPadOS 16-17 Wallpaper Engine runtime based on
// widmonstertony/WallpaperMachine (supports Steam Workshop video, web, and scene .pkg folders).
// Attaches behind Home Screen icons (SBRootFolderController) and Lock Screen
// (CSMainPageContentViewController), coexists cleanly with Stella snowflakes, and auto-pauses
// immediately when screen turns off, an app/VirtualMac covers Home Screen, or GameMode engages.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <WebKit/WebKit.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <sys/stat.h>
#import "Release.h"
#import "WMPkgParser.h"

@interface WMWallpaperSurfaceView : UIView
@property (nonatomic, assign) BOOL isLockScreen;
@property (nonatomic, copy) NSString *loadedKey;
@property (nonatomic, strong) AVQueuePlayer *player;
@property (nonatomic, strong) AVPlayerLooper *looper;
@property (nonatomic, strong) AVPlayerLayer *playerLayer;
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) UIImageView *sceneImageView;
@property (nonatomic, assign) BOOL isPaused;
- (void)loadSelectedWallpaper:(NSString *)itemName config:(WMConfig)cfg;
- (void)setPlaybackPaused:(BOOL)paused;
- (void)teardown;
@end

static WMConfig WMState;
static NSString *WMSelectedItem = @WM_DEFAULT_WALLPAPER;
static __weak WMWallpaperSurfaceView *WMHomeSurface = nil;
static __weak WMWallpaperSurfaceView *WMLockSurface = nil;
static BOOL WMScreenOn = YES;
static NSTimer *WMAutoPauseTimer = nil;

static void (*orig_homeViewDidLoad)(id, SEL) = NULL;
static void (*orig_homeLayout)(id, SEL) = NULL;
static void (*orig_lockViewDidLoad)(id, SEL) = NULL;
static void (*orig_lockLayout)(id, SEL) = NULL;
static void (*orig_setBacklight)(id, SEL, float, long long, BOOL, id) = NULL;

static NSDictionary *WMLoadDiskPrefs(void) {
    struct stat stStd, stJb;
    BOOL hasStd = (stat(WM_PREFS_PATH, &stStd) == 0);
    BOOL hasJb  = (stat(WM_PREFS_JB_PATH, &stJb) == 0);
    const char *p = NULL;
    if (hasStd && hasJb) p = (stJb.st_mtime > stStd.st_mtime) ? WM_PREFS_JB_PATH : WM_PREFS_PATH;
    else if (hasStd) p = WM_PREFS_PATH;
    else if (hasJb) p = WM_PREFS_JB_PATH;
    if (!p) return nil;
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:@(p)];
    return [d isKindOfClass:[NSDictionary class]] ? d : nil;
}

static void WMReloadConfig(void) {
    WMConfig cfg = WMDefaultConfig();
    NSString *sel = @WM_DEFAULT_WALLPAPER;
    CFPreferencesAppSynchronize(WM_DOMAIN);
    NSDictionary *disk = WMLoadDiskPrefs();
    id (^getVal)(NSString *) = ^id(NSString *k) {
        if (disk && disk[k]) return disk[k];
        CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)k, WM_DOMAIN);
        return v ? (__bridge_transfer id)v : nil;
    };
    id v = nil;
    if ((v = getVal(@"Enabled")) && [v respondsToSelector:@selector(boolValue)]) cfg.enabled = [v boolValue];
    if ((v = getVal(@"ShowHome")) && [v respondsToSelector:@selector(boolValue)]) cfg.show_home = [v boolValue];
    if ((v = getVal(@"ShowLock")) && [v respondsToSelector:@selector(boolValue)]) cfg.show_lock = [v boolValue];
    if ((v = getVal(@"Muted")) && [v respondsToSelector:@selector(boolValue)]) cfg.muted = [v boolValue];
    if ((v = getVal(@"PauseOnApp")) && [v respondsToSelector:@selector(boolValue)]) cfg.pause_on_app_or_game = [v boolValue];
    if ((v = getVal(@"PauseOnLowPower")) && [v respondsToSelector:@selector(boolValue)]) cfg.pause_on_low_power = [v boolValue];
    if ((v = getVal(@"FillMode")) && [v respondsToSelector:@selector(intValue)]) {
        cfg.fill_mode = ([v intValue] == WM_FILL_ASPECT_FIT) ? WM_FILL_ASPECT_FIT : WM_FILL_ASPECT_FILL;
    }
    if ((v = getVal(@"SelectedWallpaper")) && [v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) {
        sel = (NSString *)v;
    }
    WMState = cfg;
    WMSelectedItem = sel;
}

// WallpaperMachine WebWallpaperProtocol JS bridge (adapted directly from widmonstertony/WallpaperMachine)
static NSString *WMBuildWebHostScript(NSDictionary *propsDict) {
    NSString *propsJSON = @"{}";
    if ([propsDict isKindOfClass:[NSDictionary class]] && propsDict.count > 0) {
        NSData *jd = [NSJSONSerialization dataWithJSONObject:propsDict options:0 error:nil];
        if (jd) propsJSON = [[NSString alloc] initWithData:jd encoding:NSUTF8StringEncoding] ?: @"{}";
    }
    return [NSString stringWithFormat:
        @"(function(){"
         "window.addEventListener('dragstart',function(e){e.preventDefault();},true);"
         "if(typeof window.requestIdleCallback!=='function'){"
         "  window.requestIdleCallback=function(cb){return setTimeout(function(){cb({didTimeout:false,timeRemaining:function(){return 16;}});},16);};"
         "  window.cancelIdleCallback=function(id){clearTimeout(id);};"
         "}"
         "window.wallpaperRegisterAudioListener=window.wallpaperRegisterAudioListener||function(){};"
         "window.wallpaperRegisterMediaPropertiesListener=window.wallpaperRegisterMediaPropertiesListener||function(){};"
         "window.wallpaperRegisterMediaStatusListener=window.wallpaperRegisterMediaStatusListener||function(){};"
         "window.wallpaperRegisterMediaPlaybackListener=window.wallpaperRegisterMediaPlaybackListener||function(){};"
         "var _initProps=%@;"
         "window.__mweWallpaperHost={"
         "  setPaused:function(p){"
         "    window.__mwePaused=!!p;"
         "    if(window.wallpaperPropertyListener&&typeof window.wallpaperPropertyListener.setPaused==='function'){"
         "      try{window.wallpaperPropertyListener.setPaused(!!p);}catch(_){}"
         "    }"
         "  },"
         "  applyUserProperties:function(pr){"
         "    if(window.wallpaperPropertyListener&&typeof window.wallpaperPropertyListener.applyUserProperties==='function'){"
         "      try{window.wallpaperPropertyListener.applyUserProperties(pr||{});}catch(_){}"
         "    }"
         "  }"
         "};"
         "window.addEventListener('DOMContentLoaded',function(){"
         "  window.__mweWallpaperHost.applyUserProperties(_initProps);"
         "  if(window.wallpaperPropertyListener&&typeof window.wallpaperPropertyListener.applyGeneralProperties==='function'){"
         "    try{window.wallpaperPropertyListener.applyGeneralProperties({fps:60});}catch(_){}"
         "  }"
         "});"
         "})();", propsJSON];
}

// Extract the largest embedded preview/background image (JPG/PNG) from a scene.pkg archive if present.
static UIImage *WMExtractBestImageFromPkg(NSString *pkgPath) {
    NSData *data = [NSData dataWithContentsOfFile:pkgPath options:NSDataReadingMappedIfSafe error:nil];
    if (!data || data.length < 32 || data.length > 128 * 1024 * 1024) return nil;
    WMPkgEntry entries[256];
    size_t dataBase = 0;
    int count = WMParsePkgHeader((const uint8_t *)data.bytes, data.length, entries, 256, &dataBase);
    if (count <= 0) return nil;

    const WMPkgEntry *best = NULL;
    for (int i = 0; i < count; i++) {
        NSString *nm = [@(entries[i].name) lowercaseString];
        if ([nm hasSuffix:@".jpg"] || [nm hasSuffix:@".jpeg"] || [nm hasSuffix:@".png"]) {
            if (!best || entries[i].length > best->length) {
                best = &entries[i];
            }
        }
    }
    if (!best || best->length < 64) return nil;
    NSData *imgData = [data subdataWithRange:NSMakeRange(dataBase + best->offset, best->length)];
    return [UIImage imageWithData:imgData];
}

@implementation WMWallpaperSurfaceView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];
        self.clipsToBounds = YES;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.playerLayer) self.playerLayer.frame = self.bounds;
    if (self.webView) self.webView.frame = self.bounds;
    if (self.sceneImageView) self.sceneImageView.frame = self.bounds;
}

- (void)teardown {
    if (self.player) {
        [self.player pause];
        self.player = nil;
    }
    self.looper = nil;
    if (self.playerLayer) {
        [self.playerLayer removeFromSuperlayer];
        self.playerLayer = nil;
    }
    if (self.webView) {
        [self.webView stopLoading];
        [self.webView removeFromSuperview];
        self.webView = nil;
    }
    if (self.sceneImageView) {
        [self.sceneImageView.layer removeAllAnimations];
        [self.sceneImageView removeFromSuperview];
        self.sceneImageView = nil;
    }
    self.loadedKey = nil;
}

- (void)setPlaybackPaused:(BOOL)paused {
    self.isPaused = paused;
    if (self.player) {
        if (paused) [self.player pause];
        else [self.player play];
    }
    if (self.webView) {
        NSString *js = paused ? @"window.__mweWallpaperHost&&window.__mweWallpaperHost.setPaused(true);"
                              : @"window.__mweWallpaperHost&&window.__mweWallpaperHost.setPaused(false);";
        [self.webView evaluateJavaScript:js completionHandler:nil];
    }
    if (self.sceneImageView) {
        self.sceneImageView.layer.speed = paused ? 0.0f : 1.0f;
    }
}

- (void)loadSelectedWallpaper:(NSString *)itemName config:(WMConfig)cfg {
    BOOL wantShow = cfg.enabled && (self.isLockScreen ? cfg.show_lock : cfg.show_home);
    if (!wantShow || !itemName.length) {
        self.hidden = YES;
        [self teardown];
        return;
    }
    self.hidden = NO;

    NSString *key = [NSString stringWithFormat:@"%@|%d|%d", itemName, cfg.muted ? 1 : 0, (int)cfg.fill_mode];
    if ([self.loadedKey isEqualToString:key]) {
        if (self.player) self.player.muted = cfg.muted;
        if (self.playerLayer) {
            self.playerLayer.videoGravity = (cfg.fill_mode == WM_FILL_ASPECT_FIT)
                ? AVLayerVideoGravityResizeAspect : AVLayerVideoGravityResizeAspectFill;
        }
        return;
    }

    [self teardown];
    NSString *fullPath = [@WM_LIBRARY_DIR stringByAppendingPathComponent:itemName];
    BOOL isDir = NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:fullPath isDirectory:&isDir]) {
        self.hidden = YES;
        return;
    }

    WMProjectType kind = WM_TYPE_UNKNOWN;
    NSString *entryPath = nil;
    NSString *previewPath = nil;
    NSDictionary *userProps = nil;

    if (isDir) {
        NSString *projPath = [fullPath stringByAppendingPathComponent:@"project.json"];
        NSData *projData = [NSData dataWithContentsOfFile:projPath];
        if (projData) {
            NSDictionary *proj = [NSJSONSerialization JSONObjectWithData:projData options:0 error:nil];
            if ([proj isKindOfClass:[NSDictionary class]]) {
                NSString *typeStr = [proj[@"type"] isKindOfClass:[NSString class]] ? proj[@"type"] : nil;
                NSString *fileRel = [proj[@"file"] isKindOfClass:[NSString class]] ? proj[@"file"] : nil;
                NSString *prevRel = [proj[@"preview"] isKindOfClass:[NSString class]] ? proj[@"preview"] : nil;
                kind = WMClassifyProjectType(typeStr.UTF8String, fileRel.UTF8String);
                if (fileRel && WMIsSafeRelativeEntry(fileRel.UTF8String)) {
                    entryPath = [fullPath stringByAppendingPathComponent:fileRel];
                }
                if (prevRel && WMIsSafeRelativeEntry(prevRel.UTF8String)) {
                    previewPath = [fullPath stringByAppendingPathComponent:prevRel];
                }
                id gen = proj[@"general"];
                if ([gen isKindOfClass:[NSDictionary class]] && [gen[@"properties"] isKindOfClass:[NSDictionary class]]) {
                    userProps = gen[@"properties"];
                }
            }
        }
        if (!entryPath) {
            // Fallback scan inside folder for index.html or first .mp4/.mov/.pkg
            NSArray<NSString *> *items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:fullPath error:nil];
            for (NSString *fn in items) {
                WMProjectType t = WMClassifyProjectType(NULL, fn.UTF8String);
                if (t != WM_TYPE_UNKNOWN) {
                    kind = t;
                    entryPath = [fullPath stringByAppendingPathComponent:fn];
                    break;
                }
            }
        }
    } else {
        kind = WMClassifyProjectType(NULL, itemName.UTF8String);
        entryPath = fullPath;
    }

    self.loadedKey = key;

    if (kind == WM_TYPE_VIDEO && entryPath && [[NSFileManager defaultManager] fileExistsAtPath:entryPath]) {
        NSURL *url = [NSURL fileURLWithPath:entryPath];
        AVPlayerItem *item = [AVPlayerItem playerItemWithURL:url];
        AVQueuePlayer *qp = [AVQueuePlayer queuePlayerWithItems:@[]];
        qp.muted = cfg.muted;
        qp.preventsDisplaySleepDuringVideoPlayback = NO;
        qp.actionAtItemEnd = AVPlayerActionAtItemEndNone;
        AVPlayerLooper *lp = [AVPlayerLooper playerLooperWithPlayer:qp templateItem:item];

        AVPlayerLayer *layer = [AVPlayerLayer playerLayerWithPlayer:qp];
        layer.frame = self.bounds;
        layer.videoGravity = (cfg.fill_mode == WM_FILL_ASPECT_FIT)
            ? AVLayerVideoGravityResizeAspect : AVLayerVideoGravityResizeAspectFill;
        [self.layer addSublayer:layer];

        self.player = qp;
        self.looper = lp;
        self.playerLayer = layer;
        if (!self.isPaused) [qp play];
        return;
    }

    if (kind == WM_TYPE_WEB && entryPath && [[NSFileManager defaultManager] fileExistsAtPath:entryPath]) {
        WKWebViewConfiguration *wc = [WKWebViewConfiguration new];
        wc.allowsInlineMediaPlayback = YES;
        wc.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
        WKUserScript *hostScript = [[WKUserScript alloc] initWithSource:WMBuildWebHostScript(userProps)
                                                          injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                       forMainFrameOnly:YES];
        [wc.userContentController addUserScript:hostScript];

        WKWebView *wv = [[WKWebView alloc] initWithFrame:self.bounds configuration:wc];
        wv.opaque = NO;
        wv.backgroundColor = [UIColor blackColor];
        wv.scrollView.scrollEnabled = NO;
        wv.userInteractionEnabled = NO;
        wv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:wv];
        self.webView = wv;

        NSURL *entryURL = [NSURL fileURLWithPath:entryPath];
        NSURL *readDir = [NSURL fileURLWithPath:(isDir ? fullPath : [entryPath stringByDeletingLastPathComponent])];
        [wv loadFileURL:entryURL allowingReadAccessToURL:readDir];
        return;
    }

    // Scene (.pkg) or image fallback: unpack embedded image from scene.pkg or preview image with subtle motion
    UIImage *img = nil;
    if (entryPath && [[entryPath lowercaseString] hasSuffix:@".pkg"]) {
        img = WMExtractBestImageFromPkg(entryPath);
    }
    if (!img && previewPath) {
        img = [UIImage imageWithContentsOfFile:previewPath];
    }
    if (img) {
        UIImageView *iv = [[UIImageView alloc] initWithFrame:self.bounds];
        iv.image = img;
        iv.contentMode = (cfg.fill_mode == WM_FILL_ASPECT_FIT)
            ? UIViewContentModeScaleAspectFit : UIViewContentModeScaleAspectFill;
        iv.clipsToBounds = YES;
        iv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:iv];

        // Gentle breathing Ken-Burns ambient scale animation (pauses cleanly when covered)
        CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        anim.fromValue = @(1.0);
        anim.toValue = @(1.06);
        anim.duration = 12.0;
        anim.autoreverses = YES;
        anim.repeatCount = HUGE_VALF;
        anim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [iv.layer addAnimation:anim forKey:@"wmAmbientBreath"];
        self.sceneImageView = iv;
    }
}

@end

static BOOL WMIsDeviceLocked(void) {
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

static BOOL WMHasForegroundApp(void) {
    @try {
        id app = [UIApplication sharedApplication];
        SEL sel = sel_registerName("_accessibilityFrontMostApplication");
        if (app && [app respondsToSelector:sel]) {
            return ((id (*)(id, SEL))objc_msgSend)(app, sel) != nil;
        }
    } @catch (NSException *e) { (void)e; }
    return NO;
}

static BOOL WMIsGameModeEngaged(void) {
    int token = -1;
    uint64_t v = 0;
    if (notify_register_check("com.tony.gamemode.daemon.state", &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &v);
        notify_cancel(token);
    }
    return (v & (1ULL << 1)) != 0;
}

static void WMReconcilePlayback(void) {
    BOOL locked = WMIsDeviceLocked();
    BOOL fgApp = WMHasForegroundApp();
    BOOL gm = WMIsGameModeEngaged();
    BOOL lpm = [NSProcessInfo processInfo].lowPowerModeEnabled;

    if (WMHomeSurface) {
        BOOL pauseHome = locked || WMShouldPausePlayback(WMState, WMScreenOn, NO, fgApp, gm, lpm);
        [WMHomeSurface setPlaybackPaused:pauseHome];
    }
    if (WMLockSurface) {
        BOOL pauseLock = !locked || WMShouldPausePlayback(WMState, WMScreenOn, YES, NO, gm, lpm);
        [WMLockSurface setPlaybackPaused:pauseLock];
    }
}

static void WMAttachSurfaceToVC(UIViewController *vc, BOOL isLock) {
    if (!vc || !vc.view) return;
    WMWallpaperSurfaceView *existing = isLock ? WMLockSurface : WMHomeSurface;
    if (!existing || existing.superview != vc.view) {
        WMWallpaperSurfaceView *surf = [[WMWallpaperSurfaceView alloc] initWithFrame:vc.view.bounds];
        surf.isLockScreen = isLock;
        [vc.view insertSubview:surf atIndex:0];
        if (isLock) WMLockSurface = surf;
        else WMHomeSurface = surf;
        existing = surf;
    }
    existing.frame = vc.view.bounds;
    [existing loadSelectedWallpaper:WMSelectedItem config:WMState];
    WMReconcilePlayback();
}

static void hook_homeViewDidLoad(id selfObj, SEL _cmd) {
    if (orig_homeViewDidLoad) orig_homeViewDidLoad(selfObj, _cmd);
    WMAttachSurfaceToVC((UIViewController *)selfObj, NO);
}
static void hook_homeLayout(id selfObj, SEL _cmd) {
    if (orig_homeLayout) orig_homeLayout(selfObj, _cmd);
    if (WMHomeSurface && WMHomeSurface.superview == ((UIViewController *)selfObj).view) {
        WMHomeSurface.frame = ((UIViewController *)selfObj).view.bounds;
    }
}
static void hook_lockViewDidLoad(id selfObj, SEL _cmd) {
    if (orig_lockViewDidLoad) orig_lockViewDidLoad(selfObj, _cmd);
    WMAttachSurfaceToVC((UIViewController *)selfObj, YES);
}
static void hook_lockLayout(id selfObj, SEL _cmd) {
    if (orig_lockLayout) orig_lockLayout(selfObj, _cmd);
    if (WMLockSurface && WMLockSurface.superview == ((UIViewController *)selfObj).view) {
        WMLockSurface.frame = ((UIViewController *)selfObj).view.bounds;
    }
}
static void hook_setBacklight(id selfObj, SEL _cmd, float factor, long long source, BOOL animated, id comp) {
    if (orig_setBacklight) orig_setBacklight(selfObj, _cmd, factor, source, animated, comp);
    WMScreenOn = (factor > 0.001f);
    dispatch_async(dispatch_get_main_queue(), ^{ WMReconcilePlayback(); });
}

__attribute__((constructor)) static void WMInit(void) {
    @autoreleasepool {
        if (![[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.springboard"]) return;
        WMReloadConfig();

        Class homeCls = objc_getClass("SBRootFolderController");
        if (homeCls) {
            Method m1 = class_getInstanceMethod(homeCls, @selector(viewDidLoad));
            if (m1) orig_homeViewDidLoad = (void (*)(id, SEL))method_setImplementation(m1, (IMP)hook_homeViewDidLoad);
            Method m2 = class_getInstanceMethod(homeCls, @selector(viewWillLayoutSubviews));
            if (m2) orig_homeLayout = (void (*)(id, SEL))method_setImplementation(m2, (IMP)hook_homeLayout);
        }

        Class lockCls = objc_getClass("CSMainPageContentViewController");
        if (lockCls) {
            Method m1 = class_getInstanceMethod(lockCls, @selector(viewDidLoad));
            if (m1) orig_lockViewDidLoad = (void (*)(id, SEL))method_setImplementation(m1, (IMP)hook_lockViewDidLoad);
            Method m2 = class_getInstanceMethod(lockCls, @selector(viewWillLayoutSubviews));
            if (m2) orig_lockLayout = (void (*)(id, SEL))method_setImplementation(m2, (IMP)hook_lockLayout);
        }

        Class blCls = objc_getClass("SBBacklightController");
        if (blCls) {
            Method mBL = class_getInstanceMethod(blCls, sel_registerName("setBacklightFactor:source:animated:completion:"));
            if (mBL) orig_setBacklight = (void (*)(id, SEL, float, long long, BOOL, id))method_setImplementation(mBL, (IMP)hook_setBacklight);
        }

        int token = -1;
        notify_register_dispatch(WM_PREFS_CHANGED, &token, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            WMReloadConfig();
            if (WMHomeSurface) [WMHomeSurface loadSelectedWallpaper:WMSelectedItem config:WMState];
            if (WMLockSurface) [WMLockSurface loadSelectedWallpaper:WMSelectedItem config:WMState];
            WMReconcilePlayback();
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            WMAutoPauseTimer = [NSTimer scheduledTimerWithTimeInterval:1.5 repeats:YES block:^(NSTimer *t) {
                (void)t;
                WMReconcilePlayback();
            }];
        });
    }
}
