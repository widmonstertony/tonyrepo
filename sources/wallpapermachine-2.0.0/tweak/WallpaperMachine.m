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
#import <sys/stat.h>

static NSString *const kWMPrefsPath       = @"/var/mobile/Library/Preferences/com.tony.wallpapermachine.plist";
static NSString *const kWMStatePath       = @"/tmp/wallpapermachined.state.plist";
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

@interface WMLiveSurfaceView : UIView
@property (nonatomic, assign) BOOL isLockScreen;
@property (nonatomic, copy) NSString *loadedKey;
@property (nonatomic, strong) AVQueuePlayer *player;
@property (nonatomic, strong) AVPlayerLooper *looper;
@property (nonatomic, strong) AVPlayerLayer *playerLayer;
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) UIImageView *posterImageView;
@property (nonatomic, strong) CALayerHost *remoteHostLayer;
@property (nonatomic, assign) BOOL isPaused;
- (void)applyActiveWallpaper;
- (void)attachRemoteContextIfMatching;
- (void)setPlaybackPaused:(BOOL)paused;
- (void)teardown;
@end

static __weak WMLiveSurfaceView *gWallpaperSurface = nil;
static __weak WMLiveSurfaceView *gHomeSurface = nil;
static __weak WMLiveSurfaceView *gLockSurface = nil;
static BOOL gScreenOn = YES;
static BOOL gLastDaemonPaused = NO;
static NSTimer *gReconcileTimer = nil;

static void (*orig_wpViewDidLoad)(id, SEL) = NULL;
static void (*orig_wpLayout)(id, SEL) = NULL;
static void (*orig_homeViewDidLoad)(id, SEL) = NULL;
static void (*orig_homeLayout)(id, SEL) = NULL;
static void (*orig_lockViewDidLoad)(id, SEL) = NULL;
static void (*orig_lockLayout)(id, SEL) = NULL;
static void (*orig_setBacklight)(id, SEL, float, long long, BOOL, id) = NULL;
static Class gWallpaperVCClass = Nil;

// Safe subclass-only swizzle: NEVER modifies a superclass's Method!
static void WMSwizzleMethod(Class cls, SEL sel, IMP newIMP, IMP *origOut) {
    if (!cls || !sel || !newIMP || !origOut) return;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    const char *types = method_getTypeEncoding(m);
    IMP orig = method_getImplementation(m);
    *origOut = orig;
    if (!class_addMethod(cls, sel, newIMP, types)) {
        method_setImplementation(m, newIMP);
    }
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

static void WMReloadPrefs(void) {
    WMRuntimePrefs p;
    p.enabled = YES;
    p.showHome = YES;
    p.showLock = YES;
    p.muted = YES;
    p.volume = 0.0f;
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
    if (self.webView) self.webView.frame = self.bounds;
    if (self.posterImageView) self.posterImageView.frame = self.bounds;
    [self layoutRemoteHostLayer];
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
        [self.webView stopLoading];
        [self.webView removeFromSuperview];
        self.webView = nil;
    }
    if (self.remoteHostLayer) {
        [self.remoteHostLayer removeFromSuperlayer];
        self.remoteHostLayer = nil;
    }
    if (self.posterImageView) {
        [self.posterImageView removeFromSuperview];
        self.posterImageView = nil;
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
            self.player.muted = gPrefs.muted;
            self.player.volume = gPrefs.volume;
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
        qp.muted = gPrefs.muted;
        qp.volume = gPrefs.volume;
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
        wv.opaque = NO;
        wv.backgroundColor = [UIColor clearColor];
        wv.scrollView.backgroundColor = [UIColor clearColor];
        wv.scrollView.scrollEnabled = NO;
        wv.userInteractionEnabled = NO;
        wv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:wv];
        self.webView = wv;

        NSString *encodedRel = [fileRel stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLPathAllowedCharacterSet]] ?: @"index.html";
        NSURL *schemeURL = [NSURL URLWithString:[NSString stringWithFormat:@"wmfile://local/%@", encodedRel]];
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

static void WMReconcilePlayback(void) {
    BOOL locked = WMIsDeviceLocked();
    NSString *frontBundle = WMFrontmostBundleID();
    BOOL fgApp = (frontBundle.length > 0 && ![frontBundle isEqualToString:@"com.apple.springboard"]);
    BOOL isVM = (frontBundle.length > 0 && [frontBundle.lowercaseString containsString:@"virtualmac"]);
    BOOL gm = WMIsGameModeEngaged();
    BOOL lpm = [NSProcessInfo processInfo].lowPowerModeEnabled;

    BOOL globalPause = !gPrefs.enabled || !gScreenOn ||
                       (gPrefs.pauseDuringVirtualMac && isVM) ||
                       (gPrefs.pauseDuringGameMode && gm) ||
                       (gPrefs.pauseInLowPowerMode && lpm);

    BOOL pauseHome = globalPause || locked || (gPrefs.pauseWhenAppOpen && fgApp) || !gPrefs.showHome;
    BOOL pauseLock = globalPause || !locked || !gPrefs.showLock;

    if (gWallpaperSurface) {
        BOOL wantVisible = gPrefs.enabled && (locked ? gPrefs.showLock : gPrefs.showHome);
        gWallpaperSurface.hidden = !wantVisible;
        [gWallpaperSurface setPlaybackPaused:(locked ? pauseLock : pauseHome)];
    }
    if (gHomeSurface) [gHomeSurface setPlaybackPaused:pauseHome];
    if (gLockSurface) [gLockSurface setPlaybackPaused:pauseLock];

    BOOL daemonShouldPause = pauseHome && pauseLock;
    if (daemonShouldPause != gLastDaemonPaused) {
        gLastDaemonPaused = daemonShouldPause;
        notify_post(daemonShouldPause ? kNotifPause : kNotifResume);
    }
}

static CGRect WMFullScreenRectInView(UIView *view) {
    if (!view) return CGRectZero;
    if (view.window && view.window.bounds.size.width > 10 && view.window.bounds.size.height > 10) {
        return [view convertRect:view.window.bounds fromView:view.window];
    }
    return view.bounds;
}

static void WMWriteDiag(NSString *msg) {
    NSString *line = [NSString stringWithFormat:@"%@\n", msg];
    NSString *path = @"/tmp/wm_springboard_diag.txt";
    NSString *prev = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
    if (prev.length > 8192) prev = [prev substringFromIndex:prev.length - 4096];
    [[prev stringByAppendingString:line] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void WMAttachWallpaperCanvasToVC(UIViewController *vc) {
    if (!vc || !vc.view) return;
    WMLiveSurfaceView *existing = gWallpaperSurface;
    if (!existing || existing.superview != vc.view) {
        WMLiveSurfaceView *surf = [[WMLiveSurfaceView alloc] initWithFrame:WMFullScreenRectInView(vc.view)];
        surf.isLockScreen = NO;
        // Mount inside PBUIWallpaperViewController.view ABOVE Apple's static poster view,
        // so it renders full edge-to-edge screen behind ALL icons, Lock Screen clock,
        // Stage Manager windows, and Stella snowflakes!
        [vc.view addSubview:surf];
        gWallpaperSurface = surf;
        existing = surf;
        WMWriteDiag([NSString stringWithFormat:@"Attached canvas to %@ view=%@ frame=%@ win=%@ active=%@",
                     NSStringFromClass([vc class]),
                     NSStringFromClass([vc.view class]),
                     NSStringFromCGRect(existing.frame),
                     vc.view.window ? NSStringFromCGRect(vc.view.window.bounds) : @"nil",
                     gActivePath ?: @"(nil)"]);
    }
    CGRect target = WMFullScreenRectInView(vc.view);
    if (!CGRectEqualToRect(existing.frame, target)) {
        existing.frame = target;
    }
    if (vc.view.subviews.lastObject != existing) {
        [vc.view bringSubviewToFront:existing];
    }
    [existing applyActiveWallpaper];
    WMReconcilePlayback();
}

static void WMAttachSurfaceToVC(UIViewController *vc, BOOL isLock) {
    if (!vc || !vc.view) return;
    // If PBUIWallpaperViewController canvas is already active, don't duplicate on RootFolder/LockScreen!
    if (gWallpaperSurface && gWallpaperSurface.superview != nil) return;
    WMLiveSurfaceView *existing = isLock ? gLockSurface : gHomeSurface;
    if (!existing || existing.superview != vc.view) {
        WMLiveSurfaceView *surf = [[WMLiveSurfaceView alloc] initWithFrame:WMFullScreenRectInView(vc.view)];
        surf.isLockScreen = isLock;
        vc.view.clipsToBounds = NO;
        [vc.view insertSubview:surf atIndex:0];
        if (isLock) gLockSurface = surf;
        else gHomeSurface = surf;
        existing = surf;
    }
    existing.frame = WMFullScreenRectInView(vc.view);
    [existing applyActiveWallpaper];
    WMReconcilePlayback();
}

static void hook_wpViewDidLoad(id selfObj, SEL _cmd) {
    if (orig_wpViewDidLoad) orig_wpViewDidLoad(selfObj, _cmd);
    if (gWallpaperVCClass && [selfObj isKindOfClass:gWallpaperVCClass]) {
        WMAttachWallpaperCanvasToVC((UIViewController *)selfObj);
    }
}
static void hook_wpLayout(id selfObj, SEL _cmd) {
    if (orig_wpLayout) orig_wpLayout(selfObj, _cmd);
    if (!gWallpaperVCClass || ![selfObj isKindOfClass:gWallpaperVCClass]) return;
    UIViewController *vc = (UIViewController *)selfObj;
    if (!gWallpaperSurface || gWallpaperSurface.superview != vc.view) {
        WMAttachWallpaperCanvasToVC(vc);
    } else {
        CGRect target = WMFullScreenRectInView(vc.view);
        if (!CGRectEqualToRect(gWallpaperSurface.frame, target)) {
            gWallpaperSurface.frame = target;
        }
        if (vc.view.subviews.lastObject != gWallpaperSurface) {
            [vc.view bringSubviewToFront:gWallpaperSurface];
        }
    }
}
static void hook_homeViewDidLoad(id selfObj, SEL _cmd) {
    if (orig_homeViewDidLoad) orig_homeViewDidLoad(selfObj, _cmd);
    WMAttachSurfaceToVC((UIViewController *)selfObj, NO);
}
static void hook_homeLayout(id selfObj, SEL _cmd) {
    if (orig_homeLayout) orig_homeLayout(selfObj, _cmd);
    if (gHomeSurface && gHomeSurface.superview == ((UIViewController *)selfObj).view) {
        CGRect target = WMFullScreenRectInView(((UIViewController *)selfObj).view);
        if (!CGRectEqualToRect(gHomeSurface.frame, target)) {
            gHomeSurface.frame = target;
        }
    }
}
static void hook_lockViewDidLoad(id selfObj, SEL _cmd) {
    if (orig_lockViewDidLoad) orig_lockViewDidLoad(selfObj, _cmd);
    WMAttachSurfaceToVC((UIViewController *)selfObj, YES);
}
static void hook_lockLayout(id selfObj, SEL _cmd) {
    if (orig_lockLayout) orig_lockLayout(selfObj, _cmd);
    if (gLockSurface && gLockSurface.superview == ((UIViewController *)selfObj).view) {
        CGRect target = WMFullScreenRectInView(((UIViewController *)selfObj).view);
        if (!CGRectEqualToRect(gLockSurface.frame, target)) {
            gLockSurface.frame = target;
        }
    }
}
static void hook_setBacklight(id selfObj, SEL _cmd, float factor, long long source, BOOL animated, id comp) {
    if (orig_setBacklight) orig_setBacklight(selfObj, _cmd, factor, source, animated, comp);
    gScreenOn = (factor > 0.001f);
    dispatch_async(dispatch_get_main_queue(), ^{ WMReconcilePlayback(); });
}

__attribute__((constructor)) static void WMInit(void) {
    @autoreleasepool {
        if (![[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.springboard"]) return;
        WMReloadPrefs();

        // Primary full-screen wallpaper canvas on iOS 16 & 17 (edge-to-edge behind icons,
        // Lock Screen clock, Stage Manager windows, and Stella snow!)
        Class wpCls = objc_getClass("PBUIWallpaperViewController") ?: objc_getClass("SBWallpaperViewController");
        gWallpaperVCClass = wpCls;
        WMWriteDiag([NSString stringWithFormat:@"Init 2.0.4 wpCls=%@ active=%@", wpCls ? NSStringFromClass(wpCls) : @"NONE", gActivePath ?: @"(nil)"]);
        if (wpCls) {
            WMSwizzleMethod(wpCls, @selector(viewDidLoad), (IMP)hook_wpViewDidLoad, (IMP *)&orig_wpViewDidLoad);
            WMSwizzleMethod(wpCls, @selector(viewWillLayoutSubviews), (IMP)hook_wpLayout, (IMP *)&orig_wpLayout);
        }

        Class homeCls = objc_getClass("SBRootFolderController");
        if (homeCls) {
            WMSwizzleMethod(homeCls, @selector(viewDidLoad), (IMP)hook_homeViewDidLoad, (IMP *)&orig_homeViewDidLoad);
            WMSwizzleMethod(homeCls, @selector(viewWillLayoutSubviews), (IMP)hook_homeLayout, (IMP *)&orig_homeLayout);
        }

        Class lockCls = objc_getClass("CSMainPageContentViewController");
        if (lockCls) {
            WMSwizzleMethod(lockCls, @selector(viewDidLoad), (IMP)hook_lockViewDidLoad, (IMP *)&orig_lockViewDidLoad);
            WMSwizzleMethod(lockCls, @selector(viewWillLayoutSubviews), (IMP)hook_lockLayout, (IMP *)&orig_lockLayout);
        }

        Class blCls = objc_getClass("SBBacklightController");
        if (blCls) {
            WMSwizzleMethod(blCls, sel_registerName("setBacklightFactor:source:animated:completion:"), (IMP)hook_setBacklight, (IMP *)&orig_setBacklight);
        }

        int t1 = -1, t2 = -1, t3 = -1;
        void (^reloadBlock)(int) = ^(int t) {
            (void)t;
            WMReloadPrefs();
            if (gWallpaperSurface) [gWallpaperSurface applyActiveWallpaper];
            if (gHomeSurface) [gHomeSurface applyActiveWallpaper];
            if (gLockSurface) [gLockSurface applyActiveWallpaper];
            WMReconcilePlayback();
        };
        notify_register_dispatch(kNotifPrefsChanged, &t1, dispatch_get_main_queue(), reloadBlock);
        notify_register_dispatch(kNotifSceneReload, &t2, dispatch_get_main_queue(), reloadBlock);
        notify_register_dispatch(kNotifContextReady, &t3, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            WMReadRemoteState();
            if (gWallpaperSurface) [gWallpaperSurface attachRemoteContextIfMatching];
            if (gHomeSurface) [gHomeSurface attachRemoteContextIfMatching];
            if (gLockSurface) [gLockSurface attachRemoteContextIfMatching];
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            gReconcileTimer = [NSTimer scheduledTimerWithTimeInterval:1.5 repeats:YES block:^(NSTimer *t) {
                (void)t;
                WMReconcilePlayback();
            }];
        });
    }
}
