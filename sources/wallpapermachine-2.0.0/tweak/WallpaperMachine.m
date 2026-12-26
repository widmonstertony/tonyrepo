// WallpaperMachine.dylib (2.0.0): Ultra-lightweight, SafeMode-proof SpringBoard live wallpaper bridge
// for iPadOS 16-17 (fat arm64 + arm64e).
// - Video (MP4/MOV/M4V): Native AVQueuePlayer + AVPlayerLooper + AVPlayerLayer
// - Web (HTML/JS/WebGL): WKWebView with Wallpaper Engine wallpaperPropertyListener + user property overrides
// - Scene (.pkg / scene.json) & WebM: Remote CALayerHost backed by out-of-process Metal daemon
//   `wallpapermachined` (full wescene-renderer + Rust naga GLSL->MSL), with seamless poster fallback!
// - Coexists cleanly behind Home Screen icons and Stella snowflakes; auto-pauses on lock, screen off,
//   foreground app, VirtualMac, GameMode, and Low Power Mode.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <WebKit/WebKit.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <sys/socket.h>
#import <sys/stat.h>
#import <sys/un.h>
#import <unistd.h>

static const char *kWMCursorSockPath = "/tmp/wm_cursor.sock";

typedef struct __attribute__((packed)) {
    float nx;
    float ny;
    int32_t action; // 0=move, 1=down, 2=up
} WMCursorPacket;

static NSString *const kWMPrefsPath       = @"/var/mobile/Library/Preferences/com.tony.wallpapermachine.plist";
static NSString *const kWMStatePath       = @"/tmp/wallpapermachined.state.plist";
static NSString *const kWMScreenMetrics   = @"/tmp/wm_screen_metrics.plist";
static NSString *const kWMLibraryDir      = @"/var/mobile/Media/WallpaperMachine";
static NSString *const kWMDemoFallback    = @"/var/jb/Library/Application Support/WallpaperMachine/Demo/00_Aurora_Live";

static const char *kNotifPrefsChanged = "com.tony.wallpapermachine/preferences.changed";
static const char *kNotifSceneReload  = "com.tony.wallpapermachine/scene.reload";
static const char *kNotifPause        = "com.tony.wallpapermachine/pause";
static const char *kNotifResume       = "com.tony.wallpapermachine/resume";
static const char *kNotifContextReady = "com.tony.wallpapermachine/context.ready";

@interface CALayerHost : CALayer
@property (nonatomic, assign) uint32_t contextId;
@property (nonatomic, assign) BOOL rendersAsynchronously;
@end

// In-process WKURLSchemeHandler (`wmfile://local/...`) so sandboxed iPadOS 16.1 WebContent
// processes can ALWAYS load local Web wallpapers from /var/mobile/Media or /private/preboot!
@interface WMFileSchemeHandler : NSObject <WKURLSchemeHandler>
@property (nonatomic, copy) NSString *baseDir;
@end

@implementation WMFileSchemeHandler
+ (NSString *)mimeTypeForPath:(NSString *)path {
    NSString *ext = path.pathExtension.lowercaseString;
    if ([ext isEqualToString:@"html"] || [ext isEqualToString:@"htm"]) return @"text/html";
    if ([ext isEqualToString:@"js"] || [ext isEqualToString:@"mjs"]) return @"application/javascript";
    if ([ext isEqualToString:@"css"]) return @"text/css";
    if ([ext isEqualToString:@"json"]) return @"application/json";
    if ([ext isEqualToString:@"png"]) return @"image/png";
    if ([ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"]) return @"image/jpeg";
    if ([ext isEqualToString:@"gif"]) return @"image/gif";
    if ([ext isEqualToString:@"webp"]) return @"image/webp";
    if ([ext isEqualToString:@"svg"]) return @"image/svg+xml";
    if ([ext isEqualToString:@"mp4"]) return @"video/mp4";
    if ([ext isEqualToString:@"webm"]) return @"video/webm";
    if ([ext isEqualToString:@"mp3"]) return @"audio/mpeg";
    if ([ext isEqualToString:@"ogg"]) return @"audio/ogg";
    if ([ext isEqualToString:@"woff2"]) return @"font/woff2";
    if ([ext isEqualToString:@"woff"]) return @"font/woff";
    if ([ext isEqualToString:@"ttf"]) return @"font/ttf";
    return @"application/octet-stream";
}
- (void)webView:(WKWebView *)webView startURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask {
    (void)webView;
    NSURL *url = urlSchemeTask.request.URL;
    NSString *rel = url.path;
    while ([rel hasPrefix:@"/"]) rel = [rel substringFromIndex:1];
    if (!rel.length) rel = @"index.html";
    NSString *baseStd = self.baseDir.stringByStandardizingPath;
    NSString *full = [[baseStd stringByAppendingPathComponent:rel] stringByStandardizingPath];
    if (![full hasPrefix:baseStd]) {
        [urlSchemeTask didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNoPermissionsToReadFile userInfo:nil]];
        return;
    }
    NSData *data = [NSData dataWithContentsOfFile:full];
    if (!data) {
        [urlSchemeTask didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorFileDoesNotExist userInfo:nil]];
        return;
    }
    NSString *mime = [WMFileSchemeHandler mimeTypeForPath:full];
    BOOL isText = [mime hasPrefix:@"text/"] || [mime isEqualToString:@"application/javascript"] || [mime isEqualToString:@"application/json"];
    NSString *ct = isText ? [mime stringByAppendingString:@"; charset=utf-8"] : mime;
    NSDictionary *headers = @{
        @"Content-Type": ct,
        @"Content-Length": [NSString stringWithFormat:@"%lu", (unsigned long)data.length],
        @"Access-Control-Allow-Origin": @"*",
    };
    NSHTTPURLResponse *resp = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:headers];
    [urlSchemeTask didReceiveResponse:resp];
    [urlSchemeTask didReceiveData:data];
    [urlSchemeTask didFinish];
}
- (void)webView:(WKWebView *)webView stopURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask {
    (void)webView; (void)urlSchemeTask;
}
@end

typedef struct {
    BOOL enabled;
    BOOL showHome;
    BOOL showLock;
    BOOL muted;
    float volume;
    int fillMode; // 0=stretch, 1=contain, 2=cover
    int targetFPS;
    BOOL pauseWhenAppOpen;
    BOOL pauseDuringVirtualMac;
    BOOL pauseDuringGameMode;
    BOOL pauseInLowPowerMode;
} WMRuntimePrefs;

static WMRuntimePrefs gPrefs;
static NSString *gActivePath = nil;
static NSString *gActiveType = nil;
static NSString *gActiveFile = nil;
static NSString *gActiveOverridesPath = nil;
static uint32_t gRemoteContextId = 0;
static CGSize gRemoteSize = {0, 0};
static NSString *gRemoteWallpaperPath = nil;

@interface WMLiveSurfaceView : UIView <WKNavigationDelegate>
@property (nonatomic, assign) BOOL isLockScreen;
@property (nonatomic, copy) NSString *loadedKey;
@property (nonatomic, copy) NSURL *currentWebURL;
@property (nonatomic, assign) NSInteger webRetryCount;
@property (nonatomic, assign) BOOL webDidFinish;
@property (nonatomic, copy) NSString *lastWebError;
@property (nonatomic, strong) AVQueuePlayer *player;
@property (nonatomic, strong) AVPlayerLooper *looper;
@property (nonatomic, strong) AVPlayerLayer *playerLayer;
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) UIImageView *posterImageView;
@property (nonatomic, strong) CALayerHost *remoteHostLayer;
@property (nonatomic, strong) UIView *nativeAuroraView;
@property (nonatomic, strong) CAGradientLayer *auroraRibbonLayer;
@property (nonatomic, assign) BOOL isStageManager;
@property (nonatomic, assign) BOOL isPaused;
- (void)applyActiveWallpaper;
- (void)reloadWebIfNeeded;
- (void)attachRemoteContextIfMatching;
- (void)setPlaybackPaused:(BOOL)paused;
- (void)handleInteractivePoint:(CGPoint)normPoint action:(int32_t)action;
- (void)teardown;
@end

static __weak WMLiveSurfaceView *gHomeSurface = nil;
static __weak WMLiveSurfaceView *gStageSurface = nil;
static __weak WMLiveSurfaceView *gLockSurface = nil;
static BOOL gScreenOn = YES;
static BOOL gLastDaemonPaused = NO;
static NSTimer *gReconcileTimer = nil;
static int gCursorSendFD = -1;
static CFTimeInterval gLastCursorSendTime = 0.0;

static void (*orig_homeViewDidLoad)(id, SEL) = NULL;
static void (*orig_homeLayout)(id, SEL) = NULL;
static void (*orig_stageViewDidLoad)(id, SEL) = NULL;
static void (*orig_stageLayout)(id, SEL) = NULL;
static void (*orig_lockViewDidLoad)(id, SEL) = NULL;
static void (*orig_lockLayout)(id, SEL) = NULL;
static void (*orig_setBacklight)(id, SEL, float, long long, BOOL, id) = NULL;
static void (*orig_appSendEvent)(id, SEL, UIEvent *) = NULL;

// Returns YES ONLY if `cls` itself (not a superclass!) implements `sel`.
// Guarantees method_setImplementation NEVER modifies UIViewController or any superclass!
static BOOL WMClassOwnsSelector(Class cls, SEL sel) {
    if (!cls || !sel) return NO;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    BOOL owned = NO;
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == sel) {
            owned = YES;
            break;
        }
    }
    free(methods);
    return owned;
}

static void WMReadRemoteState(void) {
    NSDictionary *st = [NSDictionary dictionaryWithContentsOfFile:kWMStatePath];
    if (![st isKindOfClass:[NSDictionary class]]) {
        gRemoteContextId = 0;
        gRemoteWallpaperPath = nil;
        return;
    }
    gRemoteContextId = [st[@"contextId"] unsignedIntValue];
    gRemoteSize = CGSizeMake([st[@"width"] doubleValue], [st[@"height"] doubleValue]);
    gRemoteWallpaperPath = [st[@"wallpaperPath"] isKindOfClass:[NSString class]] ? st[@"wallpaperPath"] : nil;
}

static CGSize gLastReportedScreenSize = {0, 0};

static void WMReportScreenMetrics(CGSize sz) {
    if (sz.width < 320.0 || sz.height < 320.0) return;
    if (fabs(sz.width - gLastReportedScreenSize.width) < 2.0 &&
        fabs(sz.height - gLastReportedScreenSize.height) < 2.0) return;
    gLastReportedScreenSize = sz;
    CGFloat sc = [UIScreen mainScreen].scale;
    if (sc < 1.0) sc = 2.0;
    NSDictionary *m = @{
        @"width": @(round(sz.width)),
        @"height": @(round(sz.height)),
        @"scale": @(sc),
    };
    [m writeToFile:kWMScreenMetrics atomically:YES];
    notify_post(kNotifPrefsChanged);
}

static void WMConfigureVideoAudioSession(BOOL wantAudio) {
    @try {
        AVAudioSession *sess = [AVAudioSession sharedInstance];
        AVAudioSessionCategory cat = wantAudio ? AVAudioSessionCategoryPlayback : AVAudioSessionCategoryAmbient;
        [sess setCategory:cat withOptions:AVAudioSessionCategoryOptionMixWithOthers error:nil];
        if (wantAudio) {
            [sess setActive:YES withOptions:0 error:nil];
        }
    } @catch (NSException *e) { (void)e; }
}

static void WMReloadPrefs(void) {
    WMRuntimePrefs p;
    p.enabled = YES;
    p.showHome = YES;
    p.showLock = YES;
    p.muted = YES;
    p.volume = 0.65f;
    p.fillMode = 2; // cover
    p.targetFPS = 60;
    p.pauseWhenAppOpen = YES;
    p.pauseDuringVirtualMac = YES;
    p.pauseDuringGameMode = YES;
    p.pauseInLowPowerMode = YES;

    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:kWMPrefsPath];
    if ([d isKindOfClass:[NSDictionary class]]) {
        if (d[@"enabled"]) p.enabled = [d[@"enabled"] boolValue];
        else if (d[@"Enabled"]) p.enabled = [d[@"Enabled"] boolValue];

        if (d[@"showOnHomeScreen"]) p.showHome = [d[@"showOnHomeScreen"] boolValue];
        else if (d[@"ShowHome"]) p.showHome = [d[@"ShowHome"] boolValue];

        if (d[@"showOnLockScreen"]) p.showLock = [d[@"showOnLockScreen"] boolValue];
        else if (d[@"ShowLock"]) p.showLock = [d[@"ShowLock"] boolValue];

        if (d[@"muted"]) p.muted = [d[@"muted"] boolValue];
        else if (d[@"Muted"]) p.muted = [d[@"Muted"] boolValue];

        if (d[@"volume"]) p.volume = [d[@"volume"] floatValue];
        if (!p.muted && p.volume < 0.05f) p.volume = 0.65f;
        if (d[@"targetFPS"]) p.targetFPS = [d[@"targetFPS"] intValue];

        id fmVal = d[@"fillMode"] ?: d[@"FillMode"];
        if ([fmVal isKindOfClass:[NSString class]]) {
            if ([fmVal isEqualToString:@"contain"]) p.fillMode = 1;
            else if ([fmVal isEqualToString:@"stretch"]) p.fillMode = 0;
            else p.fillMode = 2;
        } else if ([fmVal respondsToSelector:@selector(intValue)]) {
            p.fillMode = ([fmVal intValue] == 1) ? 1 : 2;
        }

        if (d[@"pauseWhenAppOpen"]) p.pauseWhenAppOpen = [d[@"pauseWhenAppOpen"] boolValue];
        else if (d[@"PauseOnApp"]) p.pauseWhenAppOpen = [d[@"PauseOnApp"] boolValue];
        if (d[@"pauseDuringVirtualMac"]) p.pauseDuringVirtualMac = [d[@"pauseDuringVirtualMac"] boolValue];
        if (d[@"pauseDuringGameMode"]) p.pauseDuringGameMode = [d[@"pauseDuringGameMode"] boolValue];
        if (d[@"pauseInLowPowerMode"]) p.pauseInLowPowerMode = [d[@"pauseInLowPowerMode"] boolValue];
        else if (d[@"PauseOnLowPower"]) p.pauseInLowPowerMode = [d[@"PauseOnLowPower"] boolValue];

        NSString *path = [d[@"activeWallpaperPath"] isKindOfClass:[NSString class]] ? d[@"activeWallpaperPath"] : nil;
        if (!path.length) {
            NSString *legacy = [d[@"activeWallpaper"] isKindOfClass:[NSString class]] ? d[@"activeWallpaper"] :
                               ([d[@"SelectedWallpaper"] isKindOfClass:[NSString class]] ? d[@"SelectedWallpaper"] : nil);
            if (legacy.length) {
                NSString *cand = [kWMLibraryDir stringByAppendingPathComponent:legacy];
                if ([[NSFileManager defaultManager] fileExistsAtPath:cand]) path = cand;
            }
        }
        gActivePath = path;
        gActiveType = [d[@"activeWallpaperType"] isKindOfClass:[NSString class]] ? [d[@"activeWallpaperType"] lowercaseString] : nil;
        gActiveFile = [d[@"activeWallpaperFile"] isKindOfClass:[NSString class]] ? d[@"activeWallpaperFile"] : nil;
        gActiveOverridesPath = [d[@"activePropertyOverridesPath"] isKindOfClass:[NSString class]] ? d[@"activePropertyOverridesPath"] : nil;
    }

    if (!gActivePath.length && [[NSFileManager defaultManager] fileExistsAtPath:kWMDemoFallback]) {
        gActivePath = kWMDemoFallback;
        gActiveType = @"web";
        gActiveFile = @"index.html";
    }
    gPrefs = p;
    WMReadRemoteState();
}

static NSString *WMBuildWebHostScript(NSDictionary *defaultProps, NSString *overridesJSON) {
    NSString *defJSON = @"{}";
    if ([defaultProps isKindOfClass:[NSDictionary class]] && defaultProps.count > 0) {
        NSData *jd = [NSJSONSerialization dataWithJSONObject:defaultProps options:0 error:nil];
        if (jd) defJSON = [[NSString alloc] initWithData:jd encoding:NSUTF8StringEncoding] ?: @"{}";
    }
    NSString *ovJSON = (overridesJSON.length > 0) ? overridesJSON : @"{}";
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
         "var _def=%@; var _ov=%@;"
         "Object.keys(_ov).forEach(function(k){ _def[k] = { value: _ov[k] }; });"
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
         "  try{"
         "    var m=document.querySelector('meta[name=viewport]');"
         "    if(!m){m=document.createElement('meta');m.name='viewport';document.head&&document.head.appendChild(m);}"
         "    m.content='width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover';"
         "    var st=document.createElement('style');"
         "    st.textContent='html,body{margin:0!important;padding:0!important;width:100vw!important;height:100vh!important;overflow:hidden!important;}';"
         "    document.head&&document.head.appendChild(st);"
         "  }catch(_){}"
         "  window.__mweWallpaperHost.applyUserProperties(_def);"
         "  if(window.wallpaperPropertyListener&&typeof window.wallpaperPropertyListener.applyGeneralProperties==='function'){"
         "    try{window.wallpaperPropertyListener.applyGeneralProperties({fps:%d});}catch(_){}"
         "  }"
         "});"
         "})();", defJSON, ovJSON, MAX(15, gPrefs.targetFPS)];
}

@implementation WMLiveSurfaceView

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
    if (self.webView) {
        self.webView.frame = self.bounds;
        self.webView.scrollView.contentInset = UIEdgeInsetsZero;
    }
    if (self.posterImageView) self.posterImageView.frame = self.bounds;
    if (self.nativeAuroraView) {
        self.nativeAuroraView.frame = self.bounds;
        for (CALayer *sub in self.nativeAuroraView.layer.sublayers) {
            if ([sub isKindOfClass:[CAEmitterLayer class]]) {
                CAEmitterLayer *em = (CAEmitterLayer *)sub;
                em.emitterPosition = CGPointMake(self.bounds.size.width * 0.5, self.bounds.size.height * 0.5);
                em.emitterSize = self.bounds.size;
            } else {
                sub.frame = self.bounds;
            }
        }
    }
    [self layoutRemoteHostLayer];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self applyActiveWallpaper];
            [self reloadWebIfNeeded];
        });
    }
}

- (void)reloadWebIfNeeded {
    if (!self.webView || !self.currentWebURL || !self.window) return;
    if (!self.webDidFinish && !self.webView.isLoading && self.webRetryCount < 6) {
        self.webRetryCount++;
        [self.webView loadRequest:[NSURLRequest requestWithURL:self.currentWebURL]];
    }
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    (void)webView; (void)navigation;
    self.webDidFinish = YES;
    self.webRetryCount = 0;
    self.lastWebError = @"ok";
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    (void)webView; (void)navigation;
    self.webDidFinish = NO;
    self.lastWebError = error.localizedDescription ?: @"failProvisional";
    if (self.webRetryCount < 6 && self.currentWebURL) {
        self.webRetryCount++;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (weakSelf.webView && weakSelf.currentWebURL && !weakSelf.webDidFinish) {
                [weakSelf.webView loadRequest:[NSURLRequest requestWithURL:weakSelf.currentWebURL]];
            }
        });
    }
}

- (void)installNativeAuroraFallback {
    if (self.nativeAuroraView) return;
    if (self.webView) {
        self.webView.navigationDelegate = nil;
        [self.webView stopLoading];
        [self.webView removeFromSuperview];
        self.webView = nil;
    }
    UIView *v = [[UIView alloc] initWithFrame:self.bounds];
    v.userInteractionEnabled = NO;
    v.clipsToBounds = YES;
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    // Deep midnight sky gradient
    CAGradientLayer *sky = [CAGradientLayer layer];
    sky.frame = v.bounds;
    sky.colors = @[
        (id)[UIColor colorWithRed:0.02 green:0.04 blue:0.11 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.04 green:0.09 blue:0.20 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.03 green:0.06 blue:0.15 alpha:1.0].CGColor,
    ];
    sky.locations = @[@0.0, @0.55, @1.0];
    sky.startPoint = CGPointMake(0.2, 0.0);
    sky.endPoint = CGPointMake(0.8, 1.0);
    [v.layer addSublayer:sky];

    // Animated flowing emerald/cyan/violet aurora curtains (pure GPU CoreAnimation!)
    CAGradientLayer *aurora1 = [CAGradientLayer layer];
    aurora1.frame = v.bounds;
    aurora1.colors = @[
        (id)[UIColor colorWithRed:0.00 green:0.92 blue:0.70 alpha:0.00].CGColor,
        (id)[UIColor colorWithRed:0.06 green:0.86 blue:0.68 alpha:0.38].CGColor,
        (id)[UIColor colorWithRed:0.20 green:0.55 blue:0.98 alpha:0.34].CGColor,
        (id)[UIColor colorWithRed:0.58 green:0.24 blue:0.94 alpha:0.28].CGColor,
        (id)[UIColor colorWithRed:0.04 green:0.08 blue:0.18 alpha:0.00].CGColor,
    ];
    aurora1.locations = @[@0.05, @0.30, @0.52, @0.74, @0.96];
    aurora1.startPoint = CGPointMake(0.0, 0.15);
    aurora1.endPoint = CGPointMake(1.0, 0.85);
    [v.layer addSublayer:aurora1];
    self.auroraRibbonLayer = aurora1;

    CABasicAnimation *shift1 = [CABasicAnimation animationWithKeyPath:@"startPoint"];
    shift1.fromValue = [NSValue valueWithCGPoint:CGPointMake(0.0, 0.10)];
    shift1.toValue   = [NSValue valueWithCGPoint:CGPointMake(0.35, 0.30)];
    shift1.duration = 9.0;
    shift1.autoreverses = YES;
    shift1.repeatCount = HUGE_VALF;
    shift1.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    shift1.removedOnCompletion = NO;
    [aurora1 addAnimation:shift1 forKey:@"wmAuroraStart"];

    CABasicAnimation *shift2 = [CABasicAnimation animationWithKeyPath:@"endPoint"];
    shift2.fromValue = [NSValue valueWithCGPoint:CGPointMake(1.0, 0.85)];
    shift2.toValue   = [NSValue valueWithCGPoint:CGPointMake(0.65, 0.60)];
    shift2.duration = 11.0;
    shift2.autoreverses = YES;
    shift2.repeatCount = HUGE_VALF;
    shift2.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    shift2.removedOnCompletion = NO;
    [aurora1 addAnimation:shift2 forKey:@"wmAuroraEnd"];

    CABasicAnimation *colorAnim = [CABasicAnimation animationWithKeyPath:@"colors"];
    colorAnim.fromValue = aurora1.colors;
    colorAnim.toValue = @[
        (id)[UIColor colorWithRed:0.00 green:0.80 blue:0.95 alpha:0.00].CGColor,
        (id)[UIColor colorWithRed:0.18 green:0.65 blue:1.00 alpha:0.36].CGColor,
        (id)[UIColor colorWithRed:0.08 green:0.95 blue:0.72 alpha:0.42].CGColor,
        (id)[UIColor colorWithRed:0.70 green:0.30 blue:0.98 alpha:0.30].CGColor,
        (id)[UIColor colorWithRed:0.04 green:0.08 blue:0.18 alpha:0.00].CGColor,
    ];
    colorAnim.duration = 13.0;
    colorAnim.autoreverses = YES;
    colorAnim.repeatCount = HUGE_VALF;
    colorAnim.removedOnCompletion = NO;
    [aurora1 addAnimation:colorAnim forKey:@"wmAuroraColors"];

    // Soft glowing twinkling starfield via CAEmitterLayer (pure GPU!)
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(12, 12), NO, 2.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (ctx) {
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGFloat comps[] = {1,1,1,1, 0.7,0.92,1,0.5, 0.4,0.75,1,0};
        CGFloat locs[]  = {0.0, 0.45, 1.0};
        CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, locs, 3);
        CGContextDrawRadialGradient(ctx, grad, CGPointMake(6, 6), 0, CGPointMake(6, 6), 6, 0);
        CGGradientRelease(grad);
        CGColorSpaceRelease(cs);
    }
    UIImage *starImg = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    if (starImg) {
        CAEmitterLayer *stars = [CAEmitterLayer layer];
        stars.emitterPosition = CGPointMake(v.bounds.size.width * 0.5, v.bounds.size.height * 0.5);
        stars.emitterSize = CGSizeMake(MAX(v.bounds.size.width, 1024), MAX(v.bounds.size.height, 1024));
        stars.emitterShape = kCAEmitterLayerRectangle;
        stars.renderMode = kCAEmitterLayerAdditive;

        CAEmitterCell *cell = [CAEmitterCell emitterCell];
        cell.contents = (id)starImg.CGImage;
        cell.birthRate = 14.0f;
        cell.lifetime = 8.0f;
        cell.lifetimeRange = 3.0f;
        cell.velocity = 8.0f;
        cell.velocityRange = 6.0f;
        cell.emissionRange = (CGFloat)(M_PI * 2.0);
        cell.scale = 0.28f;
        cell.scaleRange = 0.24f;
        cell.alphaSpeed = -0.11f;
        cell.alphaRange = 0.4f;
        stars.emitterCells = @[cell];
        [v.layer addSublayer:stars];
    }

    [self addSubview:v];
    self.nativeAuroraView = v;
    self.webDidFinish = YES;
    self.lastWebError = @"native-aurora-gpu";
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    (void)webView;
    self.webDidFinish = NO;
    self.lastWebError = @"terminated";
    if (self.webRetryCount < 2 && self.currentWebURL) {
        self.webRetryCount++;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (weakSelf.webView && weakSelf.currentWebURL && !weakSelf.webDidFinish) {
                [weakSelf.webView loadRequest:[NSURLRequest requestWithURL:weakSelf.currentWebURL]];
            }
        });
    } else {
        // iPadOS 16.1 SpringBoard terminates WebContent XPC -> switch seamlessly to pure GPU Aurora!
        [self installNativeAuroraFallback];
    }
}

- (void)layoutRemoteHostLayer {
    if (!self.remoteHostLayer) return;
    if (gRemoteSize.width > 10 && gRemoteSize.height > 10 && self.bounds.size.width > 10 && self.bounds.size.height > 10) {
        CGFloat sx = self.bounds.size.width / gRemoteSize.width;
        CGFloat sy = self.bounds.size.height / gRemoteSize.height;
        CGFloat s = (gPrefs.fillMode == 1) ? MIN(sx, sy) : MAX(sx, sy);
        if (gPrefs.fillMode == 0) {
            self.remoteHostLayer.transform = CATransform3DMakeScale(sx, sy, 1.0);
        } else {
            self.remoteHostLayer.transform = CATransform3DMakeScale(s, s, 1.0);
        }
        self.remoteHostLayer.bounds = CGRectMake(0, 0, gRemoteSize.width, gRemoteSize.height);
        self.remoteHostLayer.position = CGPointMake(self.bounds.size.width * 0.5, self.bounds.size.height * 0.5);
    } else {
        self.remoteHostLayer.transform = CATransform3DIdentity;
        self.remoteHostLayer.frame = self.bounds;
    }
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
        self.webView.navigationDelegate = nil;
        [self.webView stopLoading];
        [self.webView removeFromSuperview];
        self.webView = nil;
    }
    self.currentWebURL = nil;
    self.webDidFinish = NO;
    self.webRetryCount = 0;
    if (self.remoteHostLayer) {
        [self.remoteHostLayer removeFromSuperlayer];
        self.remoteHostLayer = nil;
    }
    if (self.posterImageView) {
        [self.posterImageView removeFromSuperview];
        self.posterImageView = nil;
    }
    if (self.nativeAuroraView) {
        [self.nativeAuroraView removeFromSuperview];
        self.nativeAuroraView = nil;
    }
    self.auroraRibbonLayer = nil;
    self.loadedKey = nil;
}

- (void)handleInteractivePoint:(CGPoint)normPoint action:(int32_t)action {
    if (self.hidden || self.isPaused) return;
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w < 10.0 || h < 10.0) return;
    CGFloat px = normPoint.x * w;
    CGFloat py = normPoint.y * h;

    // 1. Native GPU Aurora: interactive parallax tilt + luminous touch ripple!
    if (self.nativeAuroraView) {
        if (self.auroraRibbonLayer) {
            CGFloat dx = (normPoint.x - 0.5) * 28.0;
            CGFloat dy = (normPoint.y - 0.5) * 22.0;
            [CATransaction begin];
            [CATransaction setAnimationDuration:0.25];
            self.auroraRibbonLayer.transform = CATransform3DMakeTranslation(dx, dy, 0);
            [CATransaction commit];
        }
        if (action == 1 || action == 0) {
            // Spawn a lightweight glowing ripple ring on touch down (and throttled drag)
            static CFTimeInterval lastRipple = 0;
            CFTimeInterval now = CACurrentMediaTime();
            if (action == 1 || (now - lastRipple) > 0.12) {
                lastRipple = now;
                CAShapeLayer *ring = [CAShapeLayer layer];
                CGFloat r0 = 12.0;
                ring.frame = CGRectMake(px - r0, py - r0, r0 * 2.0, r0 * 2.0);
                ring.path = [UIBezierPath bezierPathWithOvalInRect:ring.bounds].CGPath;
                ring.fillColor = [UIColor colorWithRed:0.22 green:0.95 blue:0.86 alpha:0.28].CGColor;
                ring.strokeColor = [UIColor colorWithRed:0.55 green:0.98 blue:1.00 alpha:0.75].CGColor;
                ring.lineWidth = 1.6;
                [self.nativeAuroraView.layer addSublayer:ring];

                CABasicAnimation *scale = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
                scale.fromValue = @(0.6);
                scale.toValue = @(action == 1 ? 4.8 : 2.6);
                CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
                fade.fromValue = @(0.85);
                fade.toValue = @(0.0);
                CAAnimationGroup *grp = [CAAnimationGroup animation];
                grp.animations = @[scale, fade];
                grp.duration = action == 1 ? 0.65 : 0.42;
                grp.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
                grp.fillMode = kCAFillModeForwards;
                grp.removedOnCompletion = NO;
                [ring addAnimation:grp forKey:@"wmRipple"];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.70 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [ring removeFromSuperlayer];
                });
            }
        }
        return;
    }

    // 2. Web Wallpaper (WKWebView): forward synthetic pointer + mouse events!
    if (self.webView && self.webDidFinish) {
        NSString *ev1 = (action == 1) ? @"pointerdown" : ((action == 2) ? @"pointerup" : @"pointermove");
        NSString *ev2 = (action == 1) ? @"mousedown"   : ((action == 2) ? @"mouseup"   : @"mousemove");
        NSString *js = [NSString stringWithFormat:
            @"(function(){var x=%.1f,y=%.1f,el=document.elementFromPoint(x,y)||document.body||window;"
             "try{el.dispatchEvent(new PointerEvent('%@',{clientX:x,clientY:y,bubbles:true,pointerType:'touch',isPrimary:true}));}catch(_){}"
             "try{el.dispatchEvent(new MouseEvent('%@',{clientX:x,clientY:y,bubbles:true,buttons:%d}));}catch(_){}"
             "})();", px, py, ev1, ev2, (action == 2 ? 0 : 1)];
        [self.webView evaluateJavaScript:js completionHandler:nil];
    }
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
    if (self.nativeAuroraView) {
        self.nativeAuroraView.layer.speed = paused ? 0.0f : 1.0f;
    }
}

- (void)attachRemoteContextIfMatching {
    if (!gPrefs.enabled || !gActivePath.length) return;
    if (gRemoteContextId == 0 || ![gRemoteWallpaperPath isEqualToString:gActivePath]) return;

    Class hostCls = objc_getClass("CALayerHost");
    if (!hostCls) return;

    if (self.remoteHostLayer && self.remoteHostLayer.contextId == gRemoteContextId) {
        [self layoutRemoteHostLayer];
        return;
    }
    if (self.remoteHostLayer) {
        [self.remoteHostLayer removeFromSuperlayer];
        self.remoteHostLayer = nil;
    }

    CALayerHost *host = [hostCls layer];
    host.contextId = gRemoteContextId;
    if ([host respondsToSelector:@selector(setRendersAsynchronously:)]) {
        host.rendersAsynchronously = YES;
    }
    [self.layer addSublayer:host];
    self.remoteHostLayer = host;
    [self layoutRemoteHostLayer];
}

- (void)applyActiveWallpaper {
    BOOL wantShow = gPrefs.enabled && (self.isLockScreen ? gPrefs.showLock : gPrefs.showHome);
    if (!wantShow || !gActivePath.length || ![[NSFileManager defaultManager] fileExistsAtPath:gActivePath]) {
        self.hidden = YES;
        [self teardown];
        return;
    }
    self.hidden = NO;

    NSString *ovStamp = @"";
    if (gActiveOverridesPath.length) {
        struct stat st;
        if (stat(gActiveOverridesPath.UTF8String, &st) == 0) {
            ovStamp = [NSString stringWithFormat:@"%ld", (long)st.st_mtime];
        }
    }
    NSString *key = [NSString stringWithFormat:@"%@|%@|%d|%.2f|%d|%@",
                     gActivePath, gActiveType ?: @"", gPrefs.muted ? 1 : 0, gPrefs.volume, gPrefs.fillMode, ovStamp];
    if ([self.loadedKey isEqualToString:key]) {
        if (self.player) {
            // Avoid double audio when both Home and Stage Manager surfaces exist
            BOOL muteThis = gPrefs.muted || self.isStageManager || self.isLockScreen;
            self.player.muted = muteThis;
            self.player.volume = gPrefs.volume;
            if (!muteThis) WMConfigureVideoAudioSession(YES);
        }
        [self attachRemoteContextIfMatching];
        return;
    }

    [self teardown];
    self.loadedKey = key;

    NSString *projPath = [gActivePath stringByAppendingPathComponent:@"project.json"];
    NSDictionary *proj = nil;
    NSData *projData = [NSData dataWithContentsOfFile:projPath];
    if (projData) {
        id obj = [NSJSONSerialization JSONObjectWithData:projData options:0 error:nil];
        if ([obj isKindOfClass:[NSDictionary class]]) proj = obj;
    }

    NSString *type = gActiveType;
    NSString *fileRel = gActiveFile;
    if (!type.length && [proj[@"type"] isKindOfClass:[NSString class]]) type = [proj[@"type"] lowercaseString];
    if (!fileRel.length && [proj[@"file"] isKindOfClass:[NSString class]]) fileRel = proj[@"file"];
    NSString *entryPath = fileRel.length ? [gActivePath stringByAppendingPathComponent:fileRel] : nil;

    // 1. Native AVPlayer Video (MP4 / MOV / M4V)
    BOOL isNativeVideo = [type isEqualToString:@"video"] && entryPath.length &&
                         ![[entryPath lowercaseString] hasSuffix:@".webm"] &&
                         [[NSFileManager defaultManager] fileExistsAtPath:entryPath];
    if (isNativeVideo) {
        NSURL *url = [NSURL fileURLWithPath:entryPath];
        AVPlayerItem *item = [AVPlayerItem playerItemWithURL:url];
        AVQueuePlayer *qp = [AVQueuePlayer queuePlayerWithItems:@[]];
        BOOL muteThis = gPrefs.muted || self.isStageManager || self.isLockScreen;
        qp.muted = muteThis;
        qp.volume = gPrefs.volume;
        if (!muteThis) WMConfigureVideoAudioSession(YES);
        qp.preventsDisplaySleepDuringVideoPlayback = NO;
        qp.actionAtItemEnd = AVPlayerActionAtItemEndNone;
        AVPlayerLooper *lp = [AVPlayerLooper playerLooperWithPlayer:qp templateItem:item];

        AVPlayerLayer *layer = [AVPlayerLayer playerLayerWithPlayer:qp];
        layer.frame = self.bounds;
        if (gPrefs.fillMode == 1) layer.videoGravity = AVLayerVideoGravityResizeAspect;
        else if (gPrefs.fillMode == 0) layer.videoGravity = AVLayerVideoGravityResize;
        else layer.videoGravity = AVLayerVideoGravityResizeAspectFill;
        [self.layer addSublayer:layer];

        self.player = qp;
        self.looper = lp;
        self.playerLayer = layer;
        if (!self.isPaused) [qp play];
        return;
    }

    // 2. Web Wallpaper (HTML / JS / Canvas / WebGL)
    // Built-in 00_Aurora_Live uses pure CoreAnimation GPU rendering so it works at 60fps
    // edge-to-edge on BOTH iPadOS 16.1 (where SpringBoard WebContent XPC terminates) AND iPadOS 17!
    if ([gActivePath hasSuffix:@"00_Aurora_Live"]) {
        [self installNativeAuroraFallback];
        return;
    }
    BOOL isWeb = [type isEqualToString:@"web"] && entryPath.length &&
                 [[NSFileManager defaultManager] fileExistsAtPath:entryPath];
    if (isWeb) {
        NSDictionary *defProps = nil;
        if ([proj[@"general"] isKindOfClass:[NSDictionary class]] &&
            [proj[@"general"][@"properties"] isKindOfClass:[NSDictionary class]]) {
            defProps = proj[@"general"][@"properties"];
        }
        NSString *ovJSON = gActiveOverridesPath.length
            ? [NSString stringWithContentsOfFile:gActiveOverridesPath encoding:NSUTF8StringEncoding error:nil]
            : nil;

        WKWebViewConfiguration *wc = [WKWebViewConfiguration new];
        wc.allowsInlineMediaPlayback = YES;
        wc.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
        WMFileSchemeHandler *schemeHandler = [WMFileSchemeHandler new];
        schemeHandler.baseDir = gActivePath;
        [wc setURLSchemeHandler:schemeHandler forURLScheme:@"wmfile"];
        WKUserScript *hostScript = [[WKUserScript alloc] initWithSource:WMBuildWebHostScript(defProps, ovJSON)
                                                          injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                       forMainFrameOnly:YES];
        [wc.userContentController addUserScript:hostScript];

        WKWebView *wv = [[WKWebView alloc] initWithFrame:self.bounds configuration:wc];
        wv.navigationDelegate = self;
        wv.opaque = NO;
        wv.backgroundColor = [UIColor clearColor];
        wv.scrollView.backgroundColor = [UIColor clearColor];
        wv.scrollView.scrollEnabled = NO;
        wv.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        wv.scrollView.automaticallyAdjustsScrollIndicatorInsets = NO;
        wv.scrollView.contentInset = UIEdgeInsetsZero;
        wv.userInteractionEnabled = NO;
        wv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:wv];
        self.webView = wv;

        NSString *encodedRel = [fileRel stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLPathAllowedCharacterSet]] ?: @"index.html";
        NSURL *schemeURL = [NSURL URLWithString:[NSString stringWithFormat:@"wmfile://local/%@", encodedRel]];
        self.currentWebURL = schemeURL;
        self.webDidFinish = NO;
        self.webRetryCount = 0;
        if (schemeURL) {
            [wv loadRequest:[NSURLRequest requestWithURL:schemeURL]];
        } else {
            NSString *html = [NSString stringWithContentsOfFile:entryPath encoding:NSUTF8StringEncoding error:nil];
            if (html) [wv loadHTMLString:html baseURL:[NSURL fileURLWithPath:gActivePath isDirectory:YES]];
        }
        return;
    }

    // 3. Scene (.pkg / scene.json) or WebM: display preview poster underneath + live Metal CALayerHost on top!
    NSString *prevRel = [proj[@"preview"] isKindOfClass:[NSString class]] ? proj[@"preview"] : nil;
    UIImage *poster = nil;
    if (prevRel.length) {
        poster = [UIImage imageWithContentsOfFile:[gActivePath stringByAppendingPathComponent:prevRel]];
    }
    if (!poster) {
        for (NSString *fb in @[@"preview.jpg", @"preview.png", @"preview.gif", @"preview.jpeg"]) {
            poster = [UIImage imageWithContentsOfFile:[gActivePath stringByAppendingPathComponent:fb]];
            if (poster) break;
        }
    }
    if (poster) {
        UIImageView *iv = [[UIImageView alloc] initWithFrame:self.bounds];
        iv.image = poster;
        iv.contentMode = (gPrefs.fillMode == 1) ? UIViewContentModeScaleAspectFit : UIViewContentModeScaleAspectFill;
        iv.clipsToBounds = YES;
        iv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:iv];
        self.posterImageView = iv;
    }

    [self attachRemoteContextIfMatching];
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

static NSString *WMFrontmostBundleID(void) {
    @try {
        id app = [UIApplication sharedApplication];
        SEL sel = sel_registerName("_accessibilityFrontMostApplication");
        if (app && [app respondsToSelector:sel]) {
            id front = ((id (*)(id, SEL))objc_msgSend)(app, sel);
            if (front && [front respondsToSelector:sel_registerName("bundleIdentifier")]) {
                return ((id (*)(id, SEL))objc_msgSend)(front, sel_registerName("bundleIdentifier"));
            }
        }
    } @catch (NSException *e) { (void)e; }
    return nil;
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

static BOOL WMIsStageManagerEnabled(void) {
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("SBChamoisWindowingEnabled"), CFSTR("com.apple.springboard"));
    BOOL on = NO;
    if (v) {
        if (CFGetTypeID(v) == CFBooleanGetTypeID()) on = CFBooleanGetValue((CFBooleanRef)v);
        else if (CFGetTypeID(v) == CFNumberGetTypeID()) {
            int iv = 0;
            CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, &iv);
            on = (iv != 0);
        }
        CFRelease(v);
    }
    return on;
}

static void WMReconcilePlayback(void) {
    BOOL locked = WMIsDeviceLocked();
    NSString *frontBundle = WMFrontmostBundleID();
    BOOL fgApp = (frontBundle.length > 0 && ![frontBundle isEqualToString:@"com.apple.springboard"]);
    BOOL stageMgr = WMIsStageManagerEnabled();
    BOOL isVM = (frontBundle.length > 0 && [frontBundle.lowercaseString containsString:@"virtualmac"]);
    BOOL gm = WMIsGameModeEngaged();
    BOOL lpm = [NSProcessInfo processInfo].lowPowerModeEnabled;

    BOOL globalPause = !gPrefs.enabled || !gScreenOn ||
                       (gPrefs.pauseDuringVirtualMac && isVM) ||
                       (gPrefs.pauseDuringGameMode && gm) ||
                       (gPrefs.pauseInLowPowerMode && lpm);

    // When Stage Manager is active, keep the Stage Manager background PLAYING behind app windows!
    BOOL pauseHome  = globalPause || locked || (gPrefs.pauseWhenAppOpen && fgApp && !stageMgr) || !gPrefs.showHome;
    BOOL pauseStage = globalPause || locked || (!stageMgr && gPrefs.pauseWhenAppOpen && fgApp) || !gPrefs.showHome;
    BOOL pauseLock  = globalPause || !locked || !gPrefs.showLock;

    if (gHomeSurface) [gHomeSurface setPlaybackPaused:pauseHome];
    if (gStageSurface) [gStageSurface setPlaybackPaused:pauseStage];
    if (gLockSurface) [gLockSurface setPlaybackPaused:pauseLock];

    BOOL daemonShouldPause = pauseHome && pauseStage && pauseLock;
    if (daemonShouldPause != gLastDaemonPaused) {
        gLastDaemonPaused = daemonShouldPause;
        notify_post(daemonShouldPause ? kNotifPause : kNotifResume);
    }
}

static void WMSendCursorToDaemon(float nx, float ny, int32_t action) {
    if (gCursorSendFD < 0) {
        gCursorSendFD = socket(AF_UNIX, SOCK_DGRAM, 0);
        if (gCursorSendFD >= 0) {
            int fl = fcntl(gCursorSendFD, F_GETFL, 0);
            if (fl >= 0) fcntl(gCursorSendFD, F_SETFL, fl | O_NONBLOCK);
        }
    }
    if (gCursorSendFD < 0) return;
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    strncpy(addr.sun_path, kWMCursorSockPath, sizeof(addr.sun_path) - 1);
    WMCursorPacket pkt = { nx, ny, action };
    (void)sendto(gCursorSendFD, &pkt, sizeof(pkt), 0, (struct sockaddr *)&addr, sizeof(addr));
}

static void hook_appSendEvent(id selfObj, SEL _cmd, UIEvent *event) {
    if (orig_appSendEvent) orig_appSendEvent(selfObj, _cmd, event);
    if (!gPrefs.enabled || !gScreenOn || !event || event.type != UIEventTypeTouches) return;
    NSSet<UITouch *> *touches = [event allTouches];
    UITouch *touch = [touches anyObject];
    if (!touch || !touch.window) return;
    int32_t action = 0;
    if (touch.phase == UITouchPhaseBegan) action = 1;
    else if (touch.phase == UITouchPhaseEnded || touch.phase == UITouchPhaseCancelled) action = 2;
    else if (touch.phase == UITouchPhaseMoved) {
        CFTimeInterval now = CACurrentMediaTime();
        if (now - gLastCursorSendTime < 0.016) return;
        gLastCursorSendTime = now;
        action = 0;
    } else {
        return;
    }
    CGRect wb = touch.window.bounds;
    if (wb.size.width < 10.0 || wb.size.height < 10.0) return;
    CGPoint pt = [touch locationInView:touch.window];
    float nx = (float)fmax(0.0, fmin(1.0, pt.x / wb.size.width));
    float ny = (float)fmax(0.0, fmin(1.0, pt.y / wb.size.height));
    WMSendCursorToDaemon(nx, ny, action);
    CGPoint norm = CGPointMake(nx, ny);
    if (gHomeSurface && !gHomeSurface.isPaused) [gHomeSurface handleInteractivePoint:norm action:action];
    if (gStageSurface && !gStageSurface.isPaused) [gStageSurface handleInteractivePoint:norm action:action];
    if (gLockSurface && !gLockSurface.isPaused) [gLockSurface handleInteractivePoint:norm action:action];
}

static CGRect WMFullScreenRectInView(UIView *view) {
    if (!view) return CGRectZero;
    @try {
        if (view.window && view.window.bounds.size.width > 10 && view.window.bounds.size.height > 10) {
            return [view convertRect:view.window.bounds fromView:view.window];
        }
    } @catch (NSException *e) { (void)e; }
    return view.bounds;
}

static void WMAttachSurfaceToVC(UIViewController *vc, int kind) {
    // kind: 0 = Home, 1 = Lock, 2 = Stage Manager
    if (!vc || !vc.view) return;
    WMLiveSurfaceView *existing = (kind == 1) ? gLockSurface : ((kind == 2) ? gStageSurface : gHomeSurface);
    if (!existing || existing.superview != vc.view) {
        WMLiveSurfaceView *surf = [[WMLiveSurfaceView alloc] initWithFrame:WMFullScreenRectInView(vc.view)];
        surf.isLockScreen = (kind == 1);
        surf.isStageManager = (kind == 2);
        vc.view.clipsToBounds = NO;
        [vc.view insertSubview:surf atIndex:0];
        if (kind == 1) gLockSurface = surf;
        else if (kind == 2) gStageSurface = surf;
        else gHomeSurface = surf;
        existing = surf;
    }
    CGRect target = WMFullScreenRectInView(vc.view);
    if (!CGRectEqualToRect(existing.frame, target)) {
        existing.frame = target;
    }
    if (kind == 0 || kind == 2) WMReportScreenMetrics(target.size);
    [existing applyActiveWallpaper];
    WMReconcilePlayback();
}

static void hook_homeViewDidLoad(id selfObj, SEL _cmd) {
    if (orig_homeViewDidLoad) orig_homeViewDidLoad(selfObj, _cmd);
    WMAttachSurfaceToVC((UIViewController *)selfObj, 0);
}
static void hook_homeLayout(id selfObj, SEL _cmd) {
    if (orig_homeLayout) orig_homeLayout(selfObj, _cmd);
    if (gHomeSurface && gHomeSurface.superview == ((UIViewController *)selfObj).view) {
        CGRect target = WMFullScreenRectInView(((UIViewController *)selfObj).view);
        if (!CGRectEqualToRect(gHomeSurface.frame, target)) {
            gHomeSurface.frame = target;
        }
        WMReportScreenMetrics(target.size);
    }
}
static void hook_stageViewDidLoad(id selfObj, SEL _cmd) {
    if (orig_stageViewDidLoad) orig_stageViewDidLoad(selfObj, _cmd);
    WMAttachSurfaceToVC((UIViewController *)selfObj, 2);
}
static void hook_stageLayout(id selfObj, SEL _cmd) {
    if (orig_stageLayout) orig_stageLayout(selfObj, _cmd);
    UIViewController *vc = (UIViewController *)selfObj;
    if (!gStageSurface || gStageSurface.superview != vc.view) {
        WMAttachSurfaceToVC(vc, 2);
    } else {
        CGRect target = WMFullScreenRectInView(vc.view);
        if (!CGRectEqualToRect(gStageSurface.frame, target)) {
            gStageSurface.frame = target;
        }
        if (vc.view.subviews.firstObject != gStageSurface) {
            [vc.view sendSubviewToBack:gStageSurface];
        }
    }
}
static void hook_lockViewDidLoad(id selfObj, SEL _cmd) {
    if (orig_lockViewDidLoad) orig_lockViewDidLoad(selfObj, _cmd);
    WMAttachSurfaceToVC((UIViewController *)selfObj, 1);
}
static void hook_lockLayout(id selfObj, SEL _cmd) {
    if (orig_lockLayout) orig_lockLayout(selfObj, _cmd);
    UIViewController *vc = (UIViewController *)selfObj;
    if (!gLockSurface || gLockSurface.superview != vc.view) {
        WMAttachSurfaceToVC(vc, 1);
    } else {
        CGRect target = WMFullScreenRectInView(vc.view);
        if (!CGRectEqualToRect(gLockSurface.frame, target)) {
            gLockSurface.frame = target;
        }
        if (vc.view.subviews.firstObject != gLockSurface) {
            [vc.view sendSubviewToBack:gLockSurface];
        }
    }
}
static void hook_setBacklight(id selfObj, SEL _cmd, float factor, long long source, BOOL animated, id comp) {
    if (orig_setBacklight) orig_setBacklight(selfObj, _cmd, factor, source, animated, comp);
    gScreenOn = (factor > 0.001f);
    dispatch_async(dispatch_get_main_queue(), ^{ WMReconcilePlayback(); });
}

static void WMDumpViewTreeOnce(void) {
    @try {
        NSMutableString *s = [NSMutableString stringWithFormat:@"WM 2.0.6 diag active=%@ enabled=%d\n", gActivePath ?: @"(nil)", gPrefs.enabled];
        WMLiveSurfaceView *v = gHomeSurface;
        [s appendFormat:@"gHomeSurface=%@ frame=%@ hidden=%d alpha=%.2f web=%@ fin=%d retries=%ld err=%@ url=%@ inset=%@\n"
                         "gStageSurface=%@ frame=%@ hidden=%d paused=%d\n"
                         "gLockSurface=%@ frame=%@ hidden=%d paused=%d\n",
            v ? NSStringFromClass([v class]) : @"nil",
            v ? NSStringFromCGRect(v.frame) : @"none",
            v ? (int)v.hidden : -1,
            v ? v.alpha : -1.0,
            v.webView ? NSStringFromCGRect(v.webView.frame) : @"nil",
            v ? (int)v.webDidFinish : -1,
            (long)(v ? v.webRetryCount : -1),
            v.lastWebError ?: @"(none)",
            v.webView.URL.absoluteString ?: @"(nil)",
            v.webView ? NSStringFromUIEdgeInsets(v.webView.scrollView.adjustedContentInset) : @"(nil)",
            gStageSurface ? NSStringFromClass([gStageSurface class]) : @"nil",
            gStageSurface ? NSStringFromCGRect(gStageSurface.frame) : @"none",
            gStageSurface ? (int)gStageSurface.hidden : -1,
            gStageSurface ? (int)gStageSurface.isPaused : -1,
            gLockSurface ? NSStringFromClass([gLockSurface class]) : @"nil",
            gLockSurface ? NSStringFromCGRect(gLockSurface.frame) : @"none",
            gLockSurface ? (int)gLockSurface.hidden : -1,
            gLockSurface ? (int)gLockSurface.isPaused : -1];
        if (v && v.superview) {
            UIView *sv = v.superview;
            [s appendFormat:@"superview=%@ frame=%@ bounds=%@ subviews=%lu\n",
                NSStringFromClass([sv class]), NSStringFromCGRect(sv.frame), NSStringFromCGRect(sv.bounds), (unsigned long)sv.subviews.count];
            for (NSUInteger i = 0; i < MIN(sv.subviews.count, (NSUInteger)12); i++) {
                UIView *sub = sv.subviews[i];
                [s appendFormat:@"  [%lu] %@ frame=%@ hidden=%d alpha=%.2f bg=%@\n",
                    (unsigned long)i, NSStringFromClass([sub class]), NSStringFromCGRect(sub.frame),
                    (int)sub.hidden, sub.alpha, sub.backgroundColor];
            }
        }
        [s writeToFile:@"/tmp/wm_view_tree.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
    } @catch (NSException *e) { (void)e; }
}

__attribute__((constructor)) static void WMInit(void) {
    @autoreleasepool {
        if (![[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.springboard"]) return;
        WMReloadPrefs();

        Class homeCls = objc_getClass("SBRootFolderController");
        if (homeCls) {
            if (WMClassOwnsSelector(homeCls, @selector(viewDidLoad))) {
                Method m1 = class_getInstanceMethod(homeCls, @selector(viewDidLoad));
                if (m1) orig_homeViewDidLoad = (void (*)(id, SEL))method_setImplementation(m1, (IMP)hook_homeViewDidLoad);
            }
            if (WMClassOwnsSelector(homeCls, @selector(viewWillLayoutSubviews))) {
                Method m2 = class_getInstanceMethod(homeCls, @selector(viewWillLayoutSubviews));
                if (m2) orig_homeLayout = (void (*)(id, SEL))method_setImplementation(m2, (IMP)hook_homeLayout);
            }
        }

        // Stage Manager background canvas (behind Stage Manager windows & left strip!)
        Class stageCls = objc_getClass("SBFluidSwitcherViewController");
        if (stageCls) {
            if (WMClassOwnsSelector(stageCls, @selector(viewDidLoad))) {
                Method m1 = class_getInstanceMethod(stageCls, @selector(viewDidLoad));
                if (m1) orig_stageViewDidLoad = (void (*)(id, SEL))method_setImplementation(m1, (IMP)hook_stageViewDidLoad);
            }
            if (WMClassOwnsSelector(stageCls, @selector(viewWillLayoutSubviews))) {
                Method m2 = class_getInstanceMethod(stageCls, @selector(viewWillLayoutSubviews));
                if (m2) orig_stageLayout = (void (*)(id, SEL))method_setImplementation(m2, (IMP)hook_stageLayout);
            }
        }

        // Lock Screen background canvas (CSCoverSheetViewController behind clock/widgets!)
        Class lockCls = objc_getClass("CSCoverSheetViewController");
        if (!lockCls || (!WMClassOwnsSelector(lockCls, @selector(viewDidLoad)) && !WMClassOwnsSelector(lockCls, @selector(viewWillLayoutSubviews)))) {
            lockCls = objc_getClass("CSMainPageContentViewController");
        }
        if (lockCls) {
            if (WMClassOwnsSelector(lockCls, @selector(viewDidLoad))) {
                Method m1 = class_getInstanceMethod(lockCls, @selector(viewDidLoad));
                if (m1) orig_lockViewDidLoad = (void (*)(id, SEL))method_setImplementation(m1, (IMP)hook_lockViewDidLoad);
            }
            if (WMClassOwnsSelector(lockCls, @selector(viewWillLayoutSubviews))) {
                Method m2 = class_getInstanceMethod(lockCls, @selector(viewWillLayoutSubviews));
                if (m2) orig_lockLayout = (void (*)(id, SEL))method_setImplementation(m2, (IMP)hook_lockLayout);
            }
        }

        // Non-consuming touch/pointer observer for real interactive wallpapers!
        Class appCls = [UIApplication class];
        if (WMClassOwnsSelector(appCls, @selector(sendEvent:))) {
            Method mEv = class_getInstanceMethod(appCls, @selector(sendEvent:));
            if (mEv) orig_appSendEvent = (void (*)(id, SEL, UIEvent *))method_setImplementation(mEv, (IMP)hook_appSendEvent);
        }

        Class blCls = objc_getClass("SBBacklightController");
        if (blCls && WMClassOwnsSelector(blCls, sel_registerName("setBacklightFactor:source:animated:completion:"))) {
            Method mBL = class_getInstanceMethod(blCls, sel_registerName("setBacklightFactor:source:animated:completion:"));
            if (mBL) orig_setBacklight = (void (*)(id, SEL, float, long long, BOOL, id))method_setImplementation(mBL, (IMP)hook_setBacklight);
        }

        int t1 = -1, t2 = -1, t3 = -1;
        void (^reloadBlock)(int) = ^(int t) {
            (void)t;
            WMReloadPrefs();
            if (gHomeSurface) [gHomeSurface applyActiveWallpaper];
            if (gStageSurface) [gStageSurface applyActiveWallpaper];
            if (gLockSurface) [gLockSurface applyActiveWallpaper];
            WMReconcilePlayback();
        };
        notify_register_dispatch(kNotifPrefsChanged, &t1, dispatch_get_main_queue(), reloadBlock);
        notify_register_dispatch(kNotifSceneReload, &t2, dispatch_get_main_queue(), reloadBlock);
        notify_register_dispatch(kNotifContextReady, &t3, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            WMReadRemoteState();
            if (gHomeSurface) [gHomeSurface attachRemoteContextIfMatching];
            if (gStageSurface) [gStageSurface attachRemoteContextIfMatching];
            if (gLockSurface) [gLockSurface attachRemoteContextIfMatching];
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (gHomeSurface) [gHomeSurface reloadWebIfNeeded];
            if (gStageSurface) [gStageSurface reloadWebIfNeeded];
            if (gLockSurface) [gLockSurface reloadWebIfNeeded];
            WMDumpViewTreeOnce();
            gReconcileTimer = [NSTimer scheduledTimerWithTimeInterval:1.5 repeats:YES block:^(NSTimer *t) {
                (void)t;
                WMReconcilePlayback();
            }];
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 7 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (gHomeSurface) [gHomeSurface reloadWebIfNeeded];
            if (gStageSurface) [gStageSurface reloadWebIfNeeded];
            if (gLockSurface) [gLockSurface reloadWebIfNeeded];
            WMDumpViewTreeOnce();
        });
    }
}
