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
#import "WMPlaybackPolicy.h"
#import "WMAudioPolicy.h"
#import "WMTapPolicy.h"
#import "WMSaverPolicy.h"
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
    int32_t action; // 0=move, 1=down, 2=up, 3=complete Cover Sheet tap, 4=cancel
} WMCursorPacket;

static NSString *const kWMPrefsPath       = @"/var/mobile/Library/Preferences/com.tony.wallpapermachine.plist";
static NSString *const kWMStatePath       = @"/tmp/wallpapermachined.state.plist";
static NSString *const kWMScreenMetrics   = @"/tmp/wm_screen_metrics.plist";
static NSString *const kWMLibraryDir      = @"/var/mobile/Media/WallpaperMachine";
static NSString *const kWMDemoFallback    = @"/var/jb/Library/Application Support/WallpaperMachine/Demo/00_Aurora_Live";

static const char *kNotifPrefsChanged = "com.tony.wallpapermachine/preferences.changed";
static const char *kNotifMetrics = "com.tony.wallpapermachine/screen.changed";
static const char *kNotifSceneReload  = "com.tony.wallpapermachine/scene.reload";
static const char *kNotifPause        = "com.tony.wallpapermachine/pause";
static const char *kNotifResume       = "com.tony.wallpapermachine/resume";
static const char *kNotifContextReady = "com.tony.wallpapermachine/context.ready";

@interface CALayerHost : CALayer
@property (nonatomic, assign) uint32_t contextId;
@property (nonatomic, assign) BOOL rendersAsynchronously;
@end

#import "../app/Sources/Bridge/WMFileSchemeHandler.h"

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
    WMSaverOptions saver;
} WMRuntimePrefs;

static WMRuntimePrefs gPrefs;
static NSString *gActivePath = nil;
static NSString *gApplyRequest;
static void WMReportApply(void);
static NSString *gActiveType = nil;
static NSString *gActiveFile = nil;
static NSString *gActiveOverridesPath = nil;
static uint32_t gRemoteContextId = 0, gLockContextId = 0;
static BOOL gProtectedLock;
static uint64_t gRemoteFramesPresented = 0;
static CGSize gRemoteSize = {0, 0};
static NSString *gRemoteWallpaperPath = nil;

// SpringBoard and the remote Metal context must both leave touches to UIKit.
@interface WMBackdropLayer : CALayer
@end
@implementation WMBackdropLayer
- (CALayer *)hitTest:(CGPoint)p { (void)p; return nil; }
- (BOOL)containsPoint:(CGPoint)p { (void)p; return NO; }
@end

@interface WMLiveSurfaceView : UIView <WKNavigationDelegate>
@property (nonatomic, weak) UIView *canvas;
@property (nonatomic, strong) CALayer *backgroundPlane;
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
@property (nonatomic, strong) NSTimer *galleryTimer;
@property (nonatomic, copy) NSArray<NSString *> *galleryPaths;
@property (nonatomic, strong) CALayerHost *remoteHostLayer;
@property (nonatomic, strong) UIView *nativeAuroraView;
@property (nonatomic, strong) CAGradientLayer *auroraRibbonLayer;
@property (nonatomic, assign) BOOL isPaused;
- (void)applyActiveWallpaper;
- (void)reloadWebIfNeeded;
- (void)attachRemoteContextIfMatching;
- (void)layoutRemoteHostLayer;
- (void)setPlaybackPaused:(BOOL)paused;
- (void)handleInteractivePoint:(CGPoint)normPoint action:(int32_t)action;
- (void)teardown;
@end

static __weak WMLiveSurfaceView *gHomeSurface = nil;
static __weak WMLiveSurfaceView *gLockSurface = nil;
static BOOL gScreenOn = YES;
static BOOL wmBlank;
static BOOL WMIsDeviceLocked(void);
static void WMReconcilePlayback(void);
static BOOL WMBackgroundHit(UIView *hit, WMLiveSurfaceView *surface);
static int gLastDaemonPaused = -1;
static BOOL gStageCovered;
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

#import "WMRendererExit.inc"
static void WMReadRemoteState(void) {
    NSDictionary *st = [NSDictionary dictionaryWithContentsOfFile:kWMStatePath];
    if (![st isKindOfClass:[NSDictionary class]]) {
        gRemoteContextId = gLockContextId = 0;
        gRemoteFramesPresented = 0;
        gRemoteWallpaperPath = nil;
        return;
    }
    WMObserveRenderer([st[@"pid"] intValue]);
    gRemoteContextId = [st[@"contextId"] unsignedIntValue];
    gLockContextId = [st[@"lockContextId"] unsignedIntValue];
    gProtectedLock = gLockContextId && [st[@"protectedLock"] boolValue] &&
                     gRemoteContextId!=gLockContextId;
    gRemoteFramesPresented = [st[@"stopReason"] intValue] ? 0 : [st[gLockContextId ? @"sharedFrames" : @"framesPresented"] unsignedLongLongValue];
    gRemoteSize = CGSizeMake([st[@"width"] doubleValue], [st[@"height"] doubleValue]);
    gRemoteWallpaperPath = [st[@"wallpaperPath"] isKindOfClass:[NSString class]] ? st[@"wallpaperPath"] : nil;
}

// Read the window in screen coordinates, not a transformed switcher card.
// Only publish settled changes. A background lock surface must not rotate
// the active home wallpaper or trigger a second preference reload.
static void WMReportScreenMetrics(WMLiveSurfaceView *surface) {
    UIWindow *window = surface.canvas.window;
    UIScreen *screen = window.windowScene.screen;
    if (!window || screen != UIScreen.mainScreen) return;
    // On iPadOS 16 the SpringBoard UIWindow can remain in portrait
    // coordinates while the folder and switcher are rotated by 90 degrees.
    CGSize size = screen.fixedCoordinateSpace.bounds.size;
    CGSize bounds = surface.canvas.bounds.size;
    if (MIN(bounds.width, bounds.height) < 320) bounds = surface.bounds.size;
    if (MIN(size.width, size.height) < 320 || MIN(bounds.width, bounds.height) < 320) return;
    if ((bounds.width > bounds.height) != (size.width > size.height))
        size = CGSizeMake(size.height, size.width);
    CGFloat scale = screen.scale;
    static CGSize published;
    static CGFloat publishedScale;
    if (CGSizeEqualToSize(published, size) && publishedScale == scale) return;
    NSDictionary *m = @{@"width": @(size.width), @"height": @(size.height), @"scale": @(scale),
                        @"displayOwner":@(getpid()), @"published":@(NSDate.date.timeIntervalSince1970)};
    if ([m writeToFile:kWMScreenMetrics atomically:YES]) {
        published = size;
        publishedScale = scale;
        notify_post(kNotifMetrics);
    }
}

static void WMUpdateVideoAudio(BOOL locked,BOOL lit) {
    AVQueuePlayer *home=gHomeSurface.player, *lock=gLockSurface.player;
    static __weak AVQueuePlayer *previous;
    if (!home && !lock) { previous=nil; return; }
    WMAudioOwner owner=WMAudioForVideo(locked,lit,gPrefs.muted,gPrefs.volume,
        home && !gHomeSurface.isPaused && !gHomeSurface.hidden && gPrefs.showHome,
        lock && !gLockSurface.isPaused && !gLockSurface.hidden && gPrefs.showLock);
    AVQueuePlayer *active=owner==WMAudioHome ? home : owner==WMAudioLock ? lock : nil;
    // Silence the outgoing player before exposing the incoming one. The
    // audio session belongs to SpringBoard, so never deactivate it globally.
    if (home!=active && !home.muted) home.muted=YES;
    if (lock!=active && !lock.muted) lock.muted=YES;
    if (!active) { previous=nil; return; }
    if (active!=previous || active.muted) {
        NSError *error=nil;
        AVAudioSession *session=AVAudioSession.sharedInstance;
        if (![session setCategory:AVAudioSessionCategoryPlayback
                      withOptions:AVAudioSessionCategoryOptionMixWithOthers error:&error] ||
            ![session setActive:YES error:&error]) {
            NSLog(@"[WallpaperMachine] Video audio activation failed (%ld)",(long)error.code);
            return;
        }
        previous=active;
    }
    if (active.volume!=gPrefs.volume) active.volume=gPrefs.volume;
    if (active.muted) active.muted=NO;
}

static void WMReloadPrefs(void) {
    WMRuntimePrefs p={0};
    p.enabled = YES;
    p.showHome = YES;
    p.showLock = YES;
    p.muted = YES;
    p.volume = 0.20f;
    p.fillMode = 2; // cover
    p.targetFPS = 60;
    p.pauseWhenAppOpen = YES;
    p.pauseDuringVirtualMac = YES;
    p.pauseDuringGameMode = YES;
    p.pauseInLowPowerMode = YES;

    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:kWMPrefsPath];
    if ([d isKindOfClass:[NSDictionary class]]) {
        p.saver=(WMSaverOptions){[d[@"saverMode"] intValue],
            d[@"saverDelay"] ? WMSaverDelay([d[@"saverDelay"] intValue]) : 15,
            d[@"saverMinutes"] ? WMSaverMinutes([d[@"saverMinutes"] intValue]) : 30,
            !d[@"saverChargingOnly"] || [d[@"saverChargingOnly"] boolValue],
            !d[@"saverNight"] || [d[@"saverNight"] boolValue]};
        if (d[@"enabled"]) p.enabled = [d[@"enabled"] boolValue];
        else if (d[@"Enabled"]) p.enabled = [d[@"Enabled"] boolValue];

        if (d[@"showOnHomeScreen"]) p.showHome = [d[@"showOnHomeScreen"] boolValue];
        else if (d[@"ShowHome"]) p.showHome = [d[@"ShowHome"] boolValue];

        if (d[@"showOnLockScreen"]) p.showLock = [d[@"showOnLockScreen"] boolValue];
        else if (d[@"ShowLock"]) p.showLock = [d[@"ShowLock"] boolValue];

        if (d[@"muted"]) p.muted = [d[@"muted"] boolValue];
        else if (d[@"muteAudio"]) p.muted = [d[@"muteAudio"] boolValue];
        else if (d[@"Muted"]) p.muted = [d[@"Muted"] boolValue];

        if (d[@"volume"]) p.volume = [d[@"volume"] floatValue];
        p.volume = WMVolume(p.volume);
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
        gApplyRequest = [d[@"applyRequest"] isKindOfClass:NSString.class] ? d[@"applyRequest"] : nil;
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
         // Keep animation requests cancelable while the desktop is covered.
         "var raf=window.requestAnimationFrame.bind(window),caf=window.cancelAnimationFrame.bind(window);"
         "var pending=new Map(),seq=0,held=[];"
         "function queue(id,r){r.token=raf(function(t){"
         "  if(!pending.delete(id))return;r.cb.call(window,t);"
         "});}"
         "window.requestAnimationFrame=function(cb){"
         "  var id=++seq,r={cb:cb,token:null};pending.set(id,r);"
         "  if(!window.__mwePaused)queue(id,r);return id;"
         "};"
         "window.cancelAnimationFrame=function(id){"
         "  var r=pending.get(id);if(!r)return;pending.delete(id);if(r.token!==null)caf(r.token);"
         "};"
         "var activeElement=null;"
         "window.__mweWallpaperHost={"
         "  pointer:function(nx,ny,a,tap){"
         "    if(window.__mwePaused)return;"
         "    var x=nx*window.innerWidth,y=ny*window.innerHeight;"
         "    var el=document.elementFromPoint(x,y)||document.body||window;"
         "    var kind=a===1?'down':a===2?'up':a===4?'cancel':'move';"
         "    var o={clientX:x,clientY:y,bubbles:true,cancelable:true,buttons:a===2||a===4?0:1,"
         "      pointerId:1,pointerType:'touch',isPrimary:true,view:window};"
         "    function send(dst,ev,mouse){"
         "      try{dst.dispatchEvent(new PointerEvent('pointer'+ev,o));}catch(_){}"
         "      if(mouse)dst.dispatchEvent(new MouseEvent('mouse'+mouse,o));"
         "    }"
         "    if(a===1){activeElement=el;send(el,'over','over');}"
         "    if(a!==1&&!activeElement)return;"
         "    if(a===4)el=activeElement;"
         "    send(el,kind,a===4?'up':kind);"
         "    if(tap&&a===2&&el===activeElement){var c=new MouseEvent('click',o);c.preventDefault();el.dispatchEvent(c);}"
         "    if(a===2||a===4){send(el,'out','out');activeElement=null;}"
         "  },"
         "  setPaused:function(p){"
         "    if(window.__mwePaused===!!p)return;window.__mwePaused=!!p;"
         "    if(p)activeElement=null;"
         "    pending.forEach(function(r,id){"
         "      if(p){if(r.token!==null)caf(r.token);r.token=null;}"
         "      else if(r.token===null)queue(id,r);"
         "    });"
         "    if(p&&document.getAnimations){"
         "      document.getAnimations().forEach(function(a){"
         "        if(a.playState==='running'){try{a.pause();held.push(a);}catch(_){}}"
         "      });"
         "    }else if(!p){"
         "      held.forEach(function(a){if(a.playState==='paused'){try{a.play();}catch(_){}}});held=[];"
         "    }"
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

static UIImage *wmSceneFrame;
static NSString *wmScenePath;
static void WMReadTransitionFrame(void) {
    static NSUInteger request;
    NSUInteger ticket=++request;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        NSString *file=[kWMLibraryDir stringByAppendingPathComponent:@"_scene_frame.plist"];
        NSDictionary *d=[NSDictionary dictionaryWithContentsOfFile:file];
        NSString *path=d[@"path"];
        NSData *jpeg=d[@"jpeg"];
        if (![path isKindOfClass:NSString.class] || ![jpeg isKindOfClass:NSData.class] || jpeg.length>16000000) return;
        UIImage *image=[UIImage imageWithData:jpeg];
        if (!image || image.size.width>4096 || image.size.height>4096) return;
        dispatch_async(dispatch_get_main_queue(),^{
            if (ticket!=request || ![path isEqualToString:gActivePath]) return;
            wmSceneFrame=image; wmScenePath=path;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            if ([gHomeSurface.loadedKey hasPrefix:@"metal|"]) {
                gHomeSurface.posterImageView.image=image;
                gHomeSurface.backgroundPlane.contents=(__bridge id)image.CGImage;
            }
            if ([gLockSurface.loadedKey hasPrefix:@"metal|"]) gLockSurface.posterImageView.image=image;
            [CATransaction commit];
        });
    });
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
    if (self.playerLayer && !CGRectEqualToRect(self.playerLayer.frame, self.bounds))
        self.playerLayer.frame = self.bounds;
    if (self.webView && self.webView.superview == self) {
        self.webView.frame = self.bounds;
        self.webView.scrollView.contentInset = UIEdgeInsetsZero;
    }
    if (self.posterImageView) self.posterImageView.frame = self.bounds;
    if (self.nativeAuroraView) {
        if (!CGRectEqualToRect(self.nativeAuroraView.frame, self.bounds))
            self.nativeAuroraView.frame = self.bounds;
        CGRect bounds = self.nativeAuroraView.bounds;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        for (CALayer *sub in self.nativeAuroraView.layer.sublayers) {
            if ([sub isKindOfClass:[CAEmitterLayer class]]) {
                CAEmitterLayer *em = (CAEmitterLayer *)sub;
                CGPoint center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
                if (!CGPointEqualToPoint(em.emitterPosition, center)) em.emitterPosition = center;
                if (!CGSizeEqualToSize(em.emitterSize, bounds.size)) em.emitterSize = bounds.size;
            } else if ([sub isKindOfClass:CAGradientLayer.class] && !CGRectEqualToRect(sub.frame, bounds)) {
                // Transient touch rings retain their own geometry and animation.
                sub.frame = bounds;
            }
        }
        [CATransaction commit];
    }
    [self layoutRemoteHostLayer];

}

// The host must never become the target of an icon page swipe, even
// if a container temporarily re-enables interaction during a transition.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    (void)point; (void)event;
    return nil;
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
    if (!self.webView || !self.currentWebURL || !self.canvas.window) return;
    if (!self.webDidFinish && !self.webView.isLoading && self.webRetryCount < 6) {
        self.webRetryCount++;
        [self.webView loadRequest:[NSURLRequest requestWithURL:self.currentWebURL]];
    }
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    (void)webView; (void)navigation;
    if (self.webView != webView) return;
    self.webDidFinish = YES;
    self.webRetryCount = 0;
    self.lastWebError = @"ok";
    if (self.isPaused)
        [webView evaluateJavaScript:@"window.__mweWallpaperHost&&window.__mweWallpaperHost.setPaused(true);"
                  completionHandler:nil];
    webView.alpha = 1;
    WMReportApply();
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    (void)webView; (void)navigation;
    self.webDidFinish = NO;
    self.lastWebError = error.localizedDescription ?: @"failProvisional";
    if (self.webRetryCount < 6 && self.currentWebURL) {
        self.webRetryCount++;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (weakSelf.webView == webView && weakSelf.currentWebURL && !weakSelf.webDidFinish) {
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
    if (self.isPaused) [self setPlaybackPaused:YES];
    self.webDidFinish = YES;
    self.lastWebError = @"native-aurora-gpu";
}

// If WebKit is unavailable, keep the selected artwork. For local
// HTML galleries, use only images explicitly referenced by the page.
- (void)showWebArtwork {
    self.webView.navigationDelegate = nil;
    [self.webView stopLoading];
    [self.webView removeFromSuperview];
    self.webView = nil;
    NSString *root = gActivePath.stringByResolvingSymlinksInPath;
    NSString *html = [NSString stringWithContentsOfFile:[root stringByAppendingPathComponent:gActiveFile ?: @"index.html"]
        encoding:NSUTF8StringEncoding error:nil];
    NSMutableOrderedSet *pictures = [NSMutableOrderedSet orderedSet];
    if (html.length) {
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:
            @"<img\\s+[^>]*?src\\s*=\\s*['\"]([^'\"]+\\.(?:jpg|jpeg|png|webp))['\"]"
            options:NSRegularExpressionCaseInsensitive error:nil];
        [re enumerateMatchesInString:html options:0 range:NSMakeRange(0,html.length)
            usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags flags, BOOL *stop) {
                (void)flags;
                NSString *name = [html substringWithRange:[m rangeAtIndex:1]];
                NSString *path = [root stringByAppendingPathComponent:name].stringByResolvingSymlinksInPath;
                if ([path hasPrefix:[root stringByAppendingString:@"/"]] &&
                    [[NSFileManager defaultManager] fileExistsAtPath:path]) [pictures addObject:path];
                if (pictures.count >= 128) *stop = YES;
            }];
    }
    self.galleryPaths = pictures.array;
    self.lastWebError = @"web-artwork";
    if (pictures.count < 2) return;
    __weak typeof(self) weakSelf = self;
    __block NSUInteger index = 0;
    self.galleryTimer = [NSTimer scheduledTimerWithTimeInterval:7 repeats:YES block:^(NSTimer *timer) {
        WMLiveSurfaceView *v = weakSelf;
        if (!v || !v.galleryPaths.count) { [timer invalidate]; return; }
        if (v.isPaused) return;
        NSString *path = v.galleryPaths[index++ % v.galleryPaths.count];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
            UIImage *image = [UIImage imageWithContentsOfFile:path];
            if (!image) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (weakSelf.galleryTimer == timer && !weakSelf.isPaused) weakSelf.posterImageView.image = image;
            });
        });
    }];
    [self.galleryTimer fire];
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    (void)webView;
    if (self.webView != webView) return;
    webView.alpha = 0.01;
    self.webDidFinish = NO;
    self.lastWebError = @"terminated";
    if (self.webRetryCount < 2 && self.currentWebURL) {
        self.webRetryCount++;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (weakSelf.webView == webView && weakSelf.currentWebURL && !weakSelf.webDidFinish) {
                [weakSelf.webView loadRequest:[NSURLRequest requestWithURL:weakSelf.currentWebURL]];
            }
        });
    } else {
        [self showWebArtwork];
    }
}

- (void)layoutRemoteHostLayer {
    if (!self.remoteHostLayer) return;
    CALayer *plane = self.backgroundPlane;
    if (plane && CGRectIsEmpty(plane.bounds) && !CGRectIsEmpty(self.canvas.bounds))
        plane.frame = self.canvas.bounds;
    CGRect viewport = plane ? plane.bounds : self.bounds;
    if (CGRectIsEmpty(viewport)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.remoteHostLayer.contentsScale = self.canvas.window.windowScene.screen.scale ?: UIScreen.mainScreen.scale;
    if (gRemoteSize.width > 10 && gRemoteSize.height > 10 && viewport.size.width > 10 && viewport.size.height > 10) {
        CGFloat sx = viewport.size.width / gRemoteSize.width;
        CGFloat sy = viewport.size.height / gRemoteSize.height;
        CGFloat s = (gPrefs.fillMode == 1) ? MIN(sx, sy) : MAX(sx, sy);
        if (gPrefs.fillMode == 0) {
            self.remoteHostLayer.transform = CATransform3DMakeScale(sx, sy, 1.0);
        } else {
            self.remoteHostLayer.transform = CATransform3DMakeScale(s, s, 1.0);
        }
        self.remoteHostLayer.bounds = CGRectMake(0, 0, gRemoteSize.width, gRemoteSize.height);
        self.remoteHostLayer.position = CGPointMake(viewport.size.width * 0.5, viewport.size.height * 0.5);
    } else {
        self.remoteHostLayer.transform = CATransform3DIdentity;
        self.remoteHostLayer.frame = viewport;
    }
    [CATransaction commit];
}

- (void)teardown {
    [self.galleryTimer invalidate];
    self.galleryTimer = nil;
    self.galleryPaths = nil;
    if (self.player) {
        self.player.muted=YES;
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
    self.backgroundPlane.contents = nil;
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

    // Use CSS viewport units. A web wallpaper can set its own viewport width.
    if (self.webView && self.webDidFinish) {
        NSString *js = [NSString stringWithFormat:
            @"window.__mweWallpaperHost&&window.__mweWallpaperHost.pointer(%.8f,%.8f,%d,%d);",
            normPoint.x, normPoint.y, action==5 ? 2 : action, (self.isLockScreen || action==5) ? 1 : 0];
        [self.webView evaluateJavaScript:js completionHandler:nil];
    }
}

- (void)setPlaybackPaused:(BOOL)paused {
    BOOL changed = self.isPaused != paused;
    self.isPaused = paused;
    if (self.player && changed) {
        if (paused) [self.player pause];
        else [self.player play];
    }
    if (self.webView && changed) {
        [self.webView setAllMediaPlaybackSuspended:paused completionHandler:nil];
        NSString *js = paused ? @"window.__mweWallpaperHost&&window.__mweWallpaperHost.setPaused(true);"
                              : @"window.__mweWallpaperHost&&window.__mweWallpaperHost.setPaused(false);";
        [self.webView evaluateJavaScript:js completionHandler:nil];
    }
    CALayer *layer = self.nativeAuroraView.layer;
    if (layer && paused && layer.speed != 0) {
        CFTimeInterval local = [layer convertTime:CACurrentMediaTime() fromLayer:nil];
        layer.speed = 0;
        layer.timeOffset = local;
    } else if (layer && !paused && layer.speed == 0) {
        CFTimeInterval frozen = layer.timeOffset;
        layer.speed = 1;
        layer.timeOffset = 0;
        layer.beginTime = 0;
        layer.beginTime = [layer convertTime:CACurrentMediaTime() fromLayer:nil] - frozen;
    }
}

- (void)attachRemoteContextIfMatching {
    if (!gPrefs.enabled || !gActivePath.length) return;
    if (self.hidden || self.player || self.webView || self.nativeAuroraView || self.galleryPaths) return;
    // One CAContext has one visible host. Hand it to the active window
    // atomically instead of binding it twice across the secure window boundary.
    BOOL onLock = gPrefs.showLock && gLockSurface.canvas.window && WMIsDeviceLocked();
    uint32_t context=self.isLockScreen ? (gProtectedLock ? gLockContextId : 0) : gRemoteContextId;
    if ((!gLockContextId && self.isLockScreen != onLock) || !context || ![gRemoteWallpaperPath isEqualToString:gActivePath] || !gRemoteFramesPresented) {
        [self.remoteHostLayer removeFromSuperlayer];
        self.remoteHostLayer = nil;
        self.posterImageView.hidden = NO;
        if (self.backgroundPlane) self.backgroundPlane.contents = (__bridge id)self.posterImageView.image.CGImage;
        return;
    }

    // A committed frame can disappear during a context resize or scene reload.
    // Keep the preview behind the opaque live layer for the entire hand-off.
    if (self.backgroundPlane) self.backgroundPlane.contents = (__bridge id)self.posterImageView.image.CGImage;
    Class hostCls = objc_getClass("CALayerHost");
    if (!hostCls) return;

    WMLiveSurfaceView *other = self.isLockScreen ? gHomeSurface : gLockSurface;
    if (!self.remoteHostLayer && other.remoteHostLayer.contextId == context) {
        // Never reuse a host that belonged to another window's render
        // server connection. This can leave an empty layer above the poster.
        [other.remoteHostLayer removeFromSuperlayer];
        other.remoteHostLayer = nil;
        other.posterImageView.hidden = NO;
    }
    if (self.remoteHostLayer && self.remoteHostLayer.contextId == context) {
        CALayer *parent = self.backgroundPlane ?: self.layer;
        if (self.remoteHostLayer.superlayer != parent || (self.isLockScreen && parent.sublayers.lastObject != self.remoteHostLayer))
            [parent addSublayer:self.remoteHostLayer];
        [self layoutRemoteHostLayer];
        if (self.posterImageView && gRemoteFramesPresented > 0) {
            self.posterImageView.hidden = !self.isLockScreen && !CGRectIsEmpty(self.remoteHostLayer.bounds);
        }
        return;
    }
    if (self.remoteHostLayer) {
        [self.remoteHostLayer removeFromSuperlayer];
        self.remoteHostLayer = nil;
    }

    CALayerHost *host = [hostCls layer];
    SEL allowHit = sel_registerName("setAllowsHitTesting:");
    if ([host respondsToSelector:allowHit]) ((void (*)(id, SEL, BOOL))objc_msgSend)(host, allowHit, NO);
    host.contextId = context;
    if ([host respondsToSelector:@selector(setRendersAsynchronously:)]) {
        host.rendersAsynchronously = YES;
    }
    [(self.backgroundPlane ?: self.layer) addSublayer:host];
    self.remoteHostLayer = host;
    [self layoutRemoteHostLayer];
    if (self.posterImageView && gRemoteFramesPresented > 0) {
        self.posterImageView.hidden = !self.isLockScreen && !CGRectIsEmpty(self.remoteHostLayer.bounds);
    }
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
    // A manual re-apply must also recover a failed WebKit load for the same URL.
    // Keep the live host when applying the current scene to another screen.
    // The daemon owns all Metal properties and publishes a fresh context
    // when the scene actually changes.
    BOOL keepMetal = [gActiveType isEqualToString:@"scene"] ||
                     [gActiveFile.pathExtension.lowercaseString isEqualToString:@"webm"];
    NSString *key = keepMetal ? [NSString stringWithFormat:@"metal|%@|%@|%@|%d",
                       gActivePath,gActiveType ?: @"",gActiveFile ?: @"",gPrefs.fillMode]
                     : [NSString stringWithFormat:@"%@|%@|%@|%d|%@|%@",
                     gActivePath, gActiveType ?: @"", gActiveFile ?: @"", gPrefs.fillMode, ovStamp, gApplyRequest ?: @""];
    if ([self.loadedKey isEqualToString:key]) {
        [self attachRemoteContextIfMatching];
        return;
    }

    [self teardown];
    self.loadedKey = key;
    if (self.backgroundPlane && !self.layer.superlayer) [self.backgroundPlane addSublayer:self.layer];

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
        // Reconciliation will select exactly one player for audio.
        qp.muted = YES;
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
        // Both surfaces can be built in the same turn. Start only the
        // visible decoder after the normal playback policy has run.
        self.isPaused = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.player == qp && self.isPaused) WMReconcilePlayback();
        });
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
        NSString *art = [proj[@"preview"] isKindOfClass:NSString.class] ? proj[@"preview"] : @"preview.jpg";
        UIImageView *placeholder = [[UIImageView alloc] initWithFrame:self.bounds];
        placeholder.image = [UIImage imageWithContentsOfFile:[gActivePath stringByAppendingPathComponent:art]];
        placeholder.contentMode = UIViewContentModeScaleAspectFill;
        placeholder.clipsToBounds = YES;
        placeholder.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:placeholder];
        self.posterImageView = placeholder;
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
        wv.alpha = 0.01;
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
        if (self.isPaused) [wv setAllMediaPlaybackSuspended:YES completionHandler:nil];
        if (self.backgroundPlane && self.canvas.window) {
            UIWindow *home = self.canvas.window;
            [home insertSubview:wv atIndex:0];
            wv.transform = self.backgroundPlane.affineTransform;
            wv.bounds = self.backgroundPlane.bounds;
            wv.center = self.backgroundPlane.position;
        }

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

    // Keep the Metal host independent of UIKit's detached view geometry.
    if (self.backgroundPlane) [self.layer removeFromSuperlayer];
    // Workshop posters often contain promotional text. Never put these
    // on the lock or home screen, even for one compositor transaction.
    UIImage *poster=[wmScenePath isEqualToString:gActivePath] ? wmSceneFrame : nil;
    if (!poster) WMReadTransitionFrame();
    {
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

// Playback reconciliation runs on the main queue. Keep one subscription
// across checks, including game transitions without a frontmost-app change.
static int wmGameToken = -1;
static BOOL WMIsGameModeEngaged(void) {
    if (wmGameToken < 0) {
        int token = -1;
        if (notify_register_dispatch("com.tony.gamemode.daemon.state", &token,
                dispatch_get_main_queue(), ^(int t) {
                    if (t == wmGameToken && gPrefs.pauseDuringGameMode && gScreenOn)
                        WMReconcilePlayback();
                }) != NOTIFY_STATUS_OK) return NO;
        wmGameToken = token;
    }
    uint64_t state = 0;
    if (notify_get_state(wmGameToken, &state) != NOTIFY_STATUS_OK) {
        notify_cancel(wmGameToken);
        wmGameToken = -1;
        return NO;
    }
    return (state & (1ULL << 1)) != 0;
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

static void WMLayoutSurface(WMLiveSurfaceView *surface);
static void WMDumpViewTreeOnce(void);
static __weak WMLiveSurfaceView *wmLifted;
static __weak UIView *wmShield;
static void WMPlaceLockSurface(WMLiveSurfaceView *surface) {
    UIView *canvas = surface.canvas;
    if (!canvas) return;
    if (surface == wmLifted && wmShield.superview == canvas) {
        NSArray *children=canvas.subviews;
        if (children.count < 2 || children.lastObject!=wmShield || children[children.count-2]!=surface) {
            [canvas bringSubviewToFront:surface];
            [canvas bringSubviewToFront:wmShield];
        }
        WMLayoutSurface(surface);
        return;
    }
    // Cover Sheet can rebuild or reorder the backdrop on wake. Insert
    // immediately above its background, never above controls or notifications.
    UIView *background = nil;
    for (UIView *child in canvas.subviews) {
        if (child == surface) continue;
        NSString *name = NSStringFromClass(child.class);
        if ([name containsString:@"Wallpaper"] || [name containsString:@"Background"] ||
            [name containsString:@"Backdrop"]) background = child;
        else if ([name containsString:@"Legibility"]) continue;
        else break;
    }
    NSArray *order = canvas.subviews;
    NSUInteger index = [order indexOfObjectIdenticalTo:surface];
    if (background) {
        NSUInteger base = [order indexOfObjectIdenticalTo:background];
        if (index == NSNotFound || index <= base || index > base+2)
            [canvas insertSubview:surface aboveSubview:background];
    } else if (index != 0) {
        [canvas insertSubview:surface atIndex:0];
    }
    if (surface.alpha != 1) surface.alpha = 1;
    WMLayoutSurface(surface);
}

// Cover Sheet already gets a fresh CALayerHost on iPad. Do not rotate
// its live CAContext during wake. The detached Home plane on iPadOS 16
// does need a fresh output on return. Phones use both handoffs.
static BOOL WMNeedsOutputChange(BOOL locked, BOOL tablet, NSInteger major) {
    return !tablet || (!locked && major < 17);
}
static void WMCheckSurfaceOutput(BOOL locked) {
    static int bound=-1, pending=-1;
    static unsigned ticket;
    if (!gScreenOn || wmBlank || !gPrefs.enabled || !gPrefs.showLock || !gPrefs.showHome ||
        !WMNeedsOutputChange(locked,UIDevice.currentDevice.userInterfaceIdiom==UIUserInterfaceIdiomPad,
                             NSProcessInfo.processInfo.operatingSystemVersion.majorVersion)) {
        if (pending!=-1) { pending=-1; ++ticket; }
        bound=-1;
        return;
    }
    int destination=locked ? 1 : 0;
    if (pending==destination) return;
    if (pending!=-1) {
        // Even a quick unlock can leave the old output attached to a
        // retired window. Force one refresh for the surviving destination.
        ++ticket;
        pending=-1;
        bound=-1;
    }
    if (bound==destination) return;
    WMLiveSurfaceView *target=locked ? gLockSurface : gHomeSurface;
    // Metal Home attaches its background plane directly to the canvas
    // window layer. Its detached management UIView has no window.
    if (!target.canvas.window || !target.remoteHostLayer || target.hidden || target.player || target.webView ||
        target.nativeAuroraView || target.galleryPaths || !gRemoteContextId ||
        ![gRemoteWallpaperPath isEqualToString:gActivePath]) return;
    pending=destination;
    unsigned request=++ticket;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,350*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if (ticket!=request) return;
        pending=-1;
        if (!gScreenOn || wmBlank || !gPrefs.enabled || !gPrefs.showLock || !gPrefs.showHome ||
            locked!=WMIsDeviceLocked()) return;
        WMLiveSurfaceView *v=locked ? gLockSurface : gHomeSurface;
        if (v.canvas.window && v.remoteHostLayer && !v.hidden && !v.player && !v.webView && !v.nativeAuroraView &&
            !v.galleryPaths && gRemoteContextId && [gRemoteWallpaperPath isEqualToString:gActivePath] &&
            notify_post("com.tony.wallpapermachine/display.rebind")==NOTIFY_STATUS_OK)
            bound=destination;
    });
}
static void WMRefreshLockSurface(void) {
    WMLiveSurfaceView *lock = gLockSurface;
    WMPlaceLockSurface(lock);
    WMReadRemoteState();
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (WMIsDeviceLocked()) [lock applyActiveWallpaper];
    if (gHomeSurface && !gHomeSurface.hidden) [gHomeSurface attachRemoteContextIfMatching];
    if (!WMIsDeviceLocked()) [lock applyActiveWallpaper];
    [CATransaction commit];
    WMReportApply();
    WMDumpViewTreeOnce();
    // One settling pass after the system wake animation. Ignore older events.
    static NSUInteger revision;
    NSUInteger ticket = ++revision;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 550 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (ticket != revision || !gScreenOn || !gPrefs.enabled || !gPrefs.showLock || !WMIsDeviceLocked()) return;
        WMLiveSurfaceView *surface = gLockSurface;
        if (!surface.canvas.window) return;
        WMPlaceLockSurface(surface);
        WMReadRemoteState();
        [surface attachRemoteContextIfMatching];
        CGRect rect = [surface convertRect:surface.bounds toView:surface.canvas.window];
        NSString *metrics = [NSString stringWithFormat:@"lock=%@ display=%@ home=%@ remote=%@ attached=%d poster=%d\n",
            NSStringFromCGRect(rect), NSStringFromCGRect(surface.canvas.window.bounds),
            NSStringFromCGRect(gHomeSurface.bounds), NSStringFromCGSize(gRemoteSize),
            surface.remoteHostLayer.superlayer == surface.layer, !!surface.posterImageView.image];
        // Test a fixed point at layout settle. Never persist actual user
        // positions, touch paths, identifiers or notification contents.
        UIView *canvas = surface.canvas;
        CGPoint mid = CGPointMake(CGRectGetMidX(canvas.bounds), CGRectGetMidY(canvas.bounds));
        UIView *sample = [canvas hitTest:mid withEvent:nil];
        NSString *name = NSStringFromClass(sample.class);
        if (![name hasPrefix:@"CS"] && ![name hasPrefix:@"NC"] &&
            ![name hasPrefix:@"SBF"] && ![name hasPrefix:@"UI"]) name = @"other";
        metrics = [metrics stringByAppendingFormat:@"center=%@ background=%d paused=%d\n",
                   name,WMBackgroundHit(sample,surface),surface.isPaused];
        [metrics writeToFile:@"/tmp/wm_lock_metrics.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
    });
}
static __weak UIView *gSwitcherCanvas;
// Only look at live application hosts on the built-in display. Switcher cards
// can have full-size bounds even when scaled down to a strip thumbnail.
static BOOL WMSceneCoversWindow(UIView *view, UIWindow *window, Class host,
                                unsigned depth, unsigned *remaining) {
    if (!*remaining || depth > 48 || view.hidden || view.alpha < 0.01) return NO;
    --*remaining;
    if ([view isKindOfClass:host]) {
        CGRect rect = [view convertRect:view.bounds toView:window];
        if (!WMCoversDisplay(rect, window.bounds)) return NO;
        for (UIView *ancestor = view.superview; ancestor && ancestor != window; ancestor = ancestor.superview) {
            if (ancestor.clipsToBounds &&
                !WMCoversDisplay([ancestor convertRect:ancestor.bounds toView:window], window.bounds)) return NO;
        }
        return YES;
    }
    for (UIView *child in view.subviews.reverseObjectEnumerator) {
        if (!*remaining) break;
        if (WMSceneCoversWindow(child, window, host, depth + 1, remaining)) return YES;
    }
    return NO;
}

static BOOL WMStageCoversDisplay(void) {
    Class host = objc_getClass("SBDeviceApplicationSceneView");
    if (!host) return NO;
    UIWindow *current = gSwitcherCanvas.window;
    Class switcher = objc_getClass("SBMainSwitcherWindow");
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.screen != UIScreen.mainScreen) continue;
        for (UIWindow *window in ws.windows) {
            if (window != current && (!switcher || ![window isKindOfClass:switcher])) continue;
            if (window.hidden || window.alpha < 0.01 || CGRectIsEmpty(window.bounds)) continue;
            CGRect screen = [window convertRect:window.bounds toCoordinateSpace:ws.screen.coordinateSpace];
            if (!WMCoversDisplay(screen, ws.screen.coordinateSpace.bounds)) continue;
            unsigned remaining = 2048;
            if (WMSceneCoversWindow(window, window, host, 0, &remaining)) return YES;
        }
    }
    return NO;
}

static void WMSendCursorToDaemon(float nx, float ny, int32_t action);
#import "WMSaverRuntime.inc"
static void WMRecordDisplayState(void);
static void WMReconcilePlayback(void) {
    WMObserveRenderer(0);
    if (gScreenOn && gPrefs.enabled) {
        WMLayoutSurface(gHomeSurface);
    }
    BOOL locked = WMIsDeviceLocked();
    if (locked && gScreenOn && gPrefs.enabled && gPrefs.showLock)
        WMPlaceLockSurface(gLockSurface);
    NSString *frontBundle = WMFrontmostBundleID();
    BOOL fgApp = (frontBundle.length > 0 && ![frontBundle isEqualToString:@"com.apple.springboard"]);
    BOOL stageMgr = WMIsStageManagerEnabled();
    BOOL isVM = (frontBundle.length > 0 && [frontBundle.lowercaseString containsString:@"virtualmac"]);
    BOOL gm = !locked && gPrefs.pauseDuringGameMode && WMIsGameModeEngaged();
    BOOL lpm = [NSProcessInfo processInfo].lowPowerModeEnabled;

    BOOL globalPause = !gPrefs.enabled || !gScreenOn || wmBlank ||
                       (!locked && gPrefs.pauseDuringVirtualMac && isVM) ||
                       (!locked && gPrefs.pauseDuringGameMode && gm) ||
                       (gPrefs.pauseInLowPowerMode && lpm);

    gStageCovered = !globalPause && !locked && gPrefs.showHome && gPrefs.pauseWhenAppOpen &&
                    stageMgr && WMStageCoversDisplay();
    WMPlaybackPauses pause = WMPlaybackDecision(globalPause, locked, gPrefs.showHome,
        gPrefs.showLock, gPrefs.pauseWhenAppOpen, fgApp, stageMgr, gStageCovered);

    WMLiveSurfaceView *active = locked && gPrefs.showLock && gLockSurface.canvas.window ? gLockSurface : gHomeSurface;
    if (gScreenOn && !wmBlank && gPrefs.enabled && active && !active.hidden &&
        !active.player && !active.webView && !active.galleryPaths && !active.nativeAuroraView) {
        // A renderer can restart while SpringBoard still has a non-nil host.
        // Recover missed readiness events even when that host looks attached.
        static CFTimeInterval lastProbe;
        CFTimeInterval now=CACurrentMediaTime();
        if (!active.remoteHostLayer || now-lastProbe>=3) {
            lastProbe=now;
            WMReadRemoteState();
            uint32_t expected=active.isLockScreen && gLockContextId ? gLockContextId : gRemoteContextId;
            if (expected && gRemoteFramesPresented && active.remoteHostLayer.contextId!=expected) {
                gLastDaemonPaused=-1;
                wmLimit=0;
                [gHomeSurface attachRemoteContextIfMatching];
                [gLockSurface attachRemoteContextIfMatching];
            }
        }
    }
    if (!gLockContextId) WMCheckSurfaceOutput(locked);
    if (gPrefs.enabled && gScreenOn && active.canvas.window) WMReportScreenMetrics(active);
    [gHomeSurface setPlaybackPaused:pause.home];
    WMUpdateSaver(locked,pause.lock);
    // SceneKit/Metal hosts have a frame limiter. Local videos, web pages
    // and native animations instead hold their current frame while hot.
    BOOL hold=wmMode && wmLimit==6 && !gLockSurface.remoteHostLayer;
    [gLockSurface setPlaybackPaused:pause.lock || hold];
    WMUpdateVideoAudio(locked,gPrefs.enabled && gScreenOn && !wmBlank);
    if (gLastDaemonPaused != (int)pause.daemon) {
        if (notify_post(pause.daemon ? kNotifPause : kNotifResume) == NOTIFY_STATUS_OK)
            gLastDaemonPaused = pause.daemon;
    }
    if (!locked && gScreenOn && gPrefs.enabled) WMRecordDisplayState();
}

// Sample after layout, never inside SpringBoard's layout pass. Coalesce the
// resize animation and do one final check when the scene has settled.
static void WMSchedulePlaybackCheck(void) {
    static BOOL pending;
    if (pending || !gScreenOn || !gPrefs.enabled || !gPrefs.pauseWhenAppOpen) return;
    pending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 180 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        WMReconcilePlayback();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 370 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            WMReconcilePlayback();
            pending = NO;
        });
    });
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

// Empty spaces on Cover Sheet belong to a notification list scroll view.
// A notification cell, its accessories and controls never count as background.
static BOOL WMBackgroundHit(UIView *hit, WMLiveSurfaceView *surface) {
    UIView *canvas = surface.canvas;
    if (!hit || !canvas || !hit.window || hit.window != canvas.window) return NO;
    BOOL lock = surface.isLockScreen;
    if (lock && ![hit isDescendantOfView:canvas]) return NO;
    for (UIView *v = hit; v; v = v.superview) {
        NSString *name = NSStringFromClass(v.class);
        if ([v isKindOfClass:UIControl.class] || [v isKindOfClass:UITextView.class] ||
            [v isKindOfClass:UICollectionViewCell.class] || [v isKindOfClass:UITableViewCell.class] ||
            [v isKindOfClass:UIInputView.class] || [v isKindOfClass:WKWebView.class] ||
            [name containsString:@"IconView"] || [name containsString:@"Widget"] ||
            [name containsString:@"Passcode"] || [name containsString:@"Keyboard"] ||
            [name containsString:@"Keypad"] || [name containsString:@"Secure"] ||
            [name containsString:@"Authentication"] || [name containsString:@"NotificationRequest"] ||
            [name containsString:@"QuickAction"] || [name containsString:@"MediaControls"] ||
            [name containsString:@"Callout"] || [name containsString:@"DateView"]) return NO;
        if ([name containsString:@"Notification"] &&
            (!lock || [name containsString:@"Cell"] || [name containsString:@"Content"] ||
             [name containsString:@"Banner"] || [name containsString:@"Action"] ||
             [name containsString:@"Header"] || [name containsString:@"ShortLook"] ||
             [name containsString:@"LongLook"])) return NO;
        if (lock && ([name containsString:@"Platter"] || [name containsString:@"Banner"] ||
            [name containsString:@"Accessory"] || [name containsString:@"Player"] ||
            [name containsString:@"RemoteView"] || [name containsString:@"Authentication"])) return NO;
        if (v == canvas) break;
    }
    if (!lock) return YES;
    NSString *leaf = NSStringFromClass(hit.class);
    return hit == canvas || [hit isKindOfClass:UIScrollView.class] ||
           [leaf isEqualToString:@"UIView"] || [leaf isEqualToString:@"SBFView"] ||
           [leaf isEqualToString:@"SBFTouchPassThroughView"] ||
           [leaf isEqualToString:@"CSMainPageView"] || [leaf isEqualToString:@"CSMainPageContentView"] ||
           [leaf isEqualToString:@"CSCoverSheetView"] || [leaf isEqualToString:@"CSPageView"] ||
           [leaf isEqualToString:@"NCNotificationStructuredListView"] ||
           [leaf isEqualToString:@"NCNotificationCombinedListView"] ||
           [leaf isEqualToString:@"NCNotificationListView"];
}

static BOOL WMTouchPoint(UITouch *t, WMLiveSurfaceView *s, CGPoint *norm) {
    UIWindow *w = t.window;
    if (!w || w != s.canvas.window || w.hidden || s.hidden || s.isPaused) return NO;
    // UIKit's window can remain portrait while the wallpaper rotates. Convert
    // through the actual displayed host, including aspect fill and letterboxing.
    CALayer *layer = s.remoteHostLayer ?: s.webView.layer ?: s.backgroundPlane ?: s.layer;
    if (!layer.superlayer) return NO;
    CGPoint local = [layer convertPoint:[t locationInView:w] fromLayer:w.layer];
    return WMNormalizedPoint(local, layer.bounds, norm);
}

static BOOL WMCanRouteSceneInput(WMLiveSurfaceView *s) {
    // A freshly restarted renderer may not have published its context yet.
    // Only the selected Metal scene can queue a click during that hand-off.
    return s.remoteHostLayer || (gPrefs.enabled && gActivePath.length && !s.webView &&
        !s.player && !s.galleryPaths && !s.nativeAuroraView &&
        [[gActiveType lowercaseString] isEqualToString:@"scene"]);
}
static void WMDeliverPoint(WMLiveSurfaceView *surface, CGPoint norm, int32_t action) {
    if (WMCanRouteSceneInput(surface)) WMSendCursorToDaemon(norm.x, norm.y, action==5 ? 2 : action);
    [surface handleInteractivePoint:norm action:action];
}

// Observe completed single taps only on the Cover Sheet. UIKit owns gesture
// delivery, including cancellation, scrolling and transitions. No recognizer
// is attached to the Home screen or to an application/keyboard window.
@interface WMCoverTap : UITapGestureRecognizer <UIGestureRecognizerDelegate>
@property (nonatomic, weak) WMLiveSurfaceView *surface;
@end
@implementation WMCoverTap
- (instancetype)initWithSurface:(WMLiveSurfaceView *)surface {
    if ((self=[super initWithTarget:nil action:nil])) {
        _surface=surface;
        [self addTarget:self action:@selector(tapped:)];
        self.delegate=self;
        self.cancelsTouchesInView=NO;
        self.delaysTouchesBegan=NO;
        self.delaysTouchesEnded=NO;
        self.allowedTouchTypes=@[@(UITouchTypeDirect)];
    }
    return self;
}
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other { (void)other; return NO; }
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other { (void)other; return NO; }
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gr shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    (void)gr; (void)other; return YES;
}
- (BOOL)active {
    WMLiveSurfaceView *s=self.surface;
    return s && s==gLockSurface && s.canvas==self.view && gPrefs.enabled && gPrefs.showLock &&
        gScreenOn && !s.hidden && (!s.isPaused || wmMode==WMSaverClock) && s.window && !s.window.hidden && WMIsDeviceLocked();
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gr shouldReceiveTouch:(UITouch *)t {
    (void)gr;
    if (wmMode==WMSaverArt || ![self active] || !WMBackgroundHit(t.view,self.surface)) return NO;
    return CGRectContainsPoint(CGRectInset(self.surface.bounds,16,24),[t locationInView:self.surface]);
}
- (void)tapped:(UITapGestureRecognizer *)sender {
    if (sender.state!=UIGestureRecognizerStateRecognized || ![self active]) return;
    WMLiveSurfaceView *s=self.surface;
    CGPoint p=[sender locationInView:s], norm;
    if (WMExitOnSecondTap(p)) return;
    CALayer *layer=s.remoteHostLayer ?: s.webView.layer ?: s.layer;
    if (!layer.superlayer || !WMNormalizedPoint([layer convertPoint:p fromLayer:s.layer],layer.bounds,&norm)) return;
    if (WMCanRouteSceneInput(s)) WMSendCursorToDaemon(norm.x,norm.y,3);
    else {
        [s handleInteractivePoint:norm action:1];
        [s handleInteractivePoint:norm action:2];
    }
}
@end

static void WMObserveHome(UIEvent *event) {
    static __weak UITouch *contact;
    static BOOL down;
    static CGPoint origin, previous;
    static NSTimeInterval began;
    static BOOL moved;
    if (!gPrefs.enabled || !gScreenOn) { contact=nil; down=NO; return; }
    if (!event || event.type != UIEventTypeTouches) return;
    NSSet<UITouch *> *touches = event.allTouches;
    UITouch *last = touches.anyObject;
    if (wmMode==WMSaverClock && last.window && last.window==gLockSurface.canvas.window) wmLastInput=CACurrentMediaTime();
    if (last.phase == UITouchPhaseEnded && last.window && last.window == gSwitcherCanvas.window)
        WMSchedulePlaybackCheck();
    UITouch *t = contact;
    if (t && ![touches containsObject:t]) return;
    WMLiveSurfaceView *s = gHomeSurface;
    if (!s || s.isPaused || s.hidden) { contact=nil; down=NO; return; }
    if (!t) {
        if (touches.count != 1 || last.phase != UITouchPhaseBegan || !last.window) return;
        t = last;
        if (!gPrefs.showHome || t.window != s.canvas.window ||
            WMIsDeviceLocked() || !WMBackgroundHit(t.view, s)) return;
        if (down) { WMDeliverPoint(s,previous,4); down=NO; }
        origin = [t locationInView:t.window];
        if (!CGRectContainsPoint(CGRectInset(t.window.bounds,16,24),origin) ||
            !WMTouchPoint(t,s,&previous)) return;
        began = t.timestamp;
        moved = NO;
        contact = t;
        down = YES;
        WMDeliverPoint(s,previous,1);
        return;
    }
    BOOL cancel = touches.count != 1 || t.phase == UITouchPhaseCancelled ||
                  !t.window || s.canvas.window != t.window;
    BOOL ended = t.phase == UITouchPhaseEnded;
    CGPoint current = cancel ? origin : [t locationInView:t.window];
    if (!WMShortTap(origin,current,t.timestamp-began)) moved = YES;
    if (ended || cancel) {
        // Small finger jitter must not turn a click into a script drag.
        if (moved && !cancel && !WMTouchPoint(t,s,&previous)) cancel=YES;
        contact=nil; down=NO;
        WMDeliverPoint(s,previous,cancel ? 4 : moved ? 2 : 5);
        return;
    }
    if (!moved) return;
    if (t.phase == UITouchPhaseMoved && moved) {
        for (UIView *v=t.view;v;v=v.superview) {
            if ([v isKindOfClass:UIScrollView.class] && ((UIScrollView *)v).pagingEnabled &&
                ((UIScrollView *)v).dragging) { cancel=YES; break; }
        }
    }
    if (!cancel) {
        if (t.phase != UITouchPhaseMoved) return;
        CFTimeInterval now = CACurrentMediaTime();
        if (now - gLastCursorSendTime < 0.016) return;
        gLastCursorSendTime = now;
    }
    CGPoint norm;
    if (!cancel && WMTouchPoint(t,s,&norm)) previous=norm;
    else cancel=YES;
    if (cancel) { contact=nil; down=NO; }
    WMDeliverPoint(s,previous,cancel ? 4 : 0);
}

static void hook_appSendEvent(id selfObj, SEL _cmd, UIEvent *event) {
    orig_appSendEvent(selfObj,_cmd,event);
    // Use the Home hit target resolved by UIKit. End and cancel always
    // release at the last valid point, even if the view has been detached.
    @try { WMObserveHome(event); } @catch (NSException *e) { (void)e; }
}

static CGRect WMFullScreenRectInView(UIView *view) {
    if (!view) return CGRectZero;
    CGSize local = view.bounds.size;
    CGSize physical = UIScreen.mainScreen.fixedCoordinateSpace.bounds.size;
    if (fabs(MAX(local.width, local.height) - MAX(physical.width, physical.height)) <= 1 &&
        fabs(MIN(local.width, local.height) - MIN(physical.width, physical.height)) <= 1) return view.bounds;
    @try {
        if (view.window && view.window.bounds.size.width > 10 && view.window.bounds.size.height > 10) {
            return [view convertRect:view.window.bounds fromView:view.window];
        }
    } @catch (NSException *e) { (void)e; }
    return view.bounds;
}

static char kWMSurfaceKey;

// A plain layer isolates the wallpaper from SpringBoard's view ordering,
// hit testing and scroll gesture recognizers. Retain the rendering owner on
// the controller's view, not on the window or an extra full-screen UIView.
static void WMLayoutSurface(WMLiveSurfaceView *surface) {
    UIView *canvas = surface.canvas;
    if (!canvas) return;
    CGRect target = WMFullScreenRectInView(canvas);
    if (surface.isLockScreen && canvas.window && !CGRectIsEmpty(canvas.window.bounds)) {
        // Match the Home viewport in points. Cover Sheet scales and moves its
        // canvas as it appears. Do not give that changing size to the renderer.
        UIWindow *window = canvas.window;
        CGRect screen = window.bounds;
        CGRect visible = [canvas convertRect:screen fromView:window];
        CGSize size = screen.size;
        if ((size.width > size.height) != (canvas.bounds.size.width > canvas.bounds.size.height))
            size = CGSizeMake(size.height, size.width);
        CGFloat sx = visible.size.width / size.width;
        CGFloat sy = visible.size.height / size.height;
        CGPoint center = CGPointMake(CGRectGetMidX(visible), CGRectGetMidY(visible));
        // During dismissal the sheet is translated by an entire display.
        // Leave it attached to the sheet until it is close to its resting position.
        if (!(sx > 0.75 && sx < 1.25 && sy > 0.75 && sy < 1.25) ||
            fabs(center.x - CGRectGetMidX(canvas.bounds)) > size.width * 0.15 ||
            fabs(center.y - CGRectGetMidY(canvas.bounds)) > size.height * 0.15) {
            sx = sy = 1;
            center = CGPointMake(CGRectGetMidX(canvas.bounds), CGRectGetMidY(canvas.bounds));
        }
        [UIView performWithoutAnimation:^{
            CGRect bounds = (CGRect){CGPointZero,size};
            CGAffineTransform transform = CGAffineTransformMakeScale(sx,sy);
            if (!CGRectEqualToRect(surface.bounds, bounds)) surface.bounds = bounds;
            if (!CGPointEqualToPoint(surface.center, center)) surface.center = center;
            if (!CGAffineTransformEqualToTransform(surface.transform,transform)) surface.transform = transform;
            [surface layoutRemoteHostLayer];
        }];
        return;
    }
    if (CGRectIsEmpty(target)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (surface.backgroundPlane) {
        CALayer *plane = surface.backgroundPlane;
        // The Home window stays visible below the switcher and Dock.
        // Pin to its coordinate system, outside the icon zoom transform.
        UIWindow *home = canvas.window;
        BOOL pin = home && !CGRectIsEmpty(home.bounds);
        CALayer *parent = pin ? home.layer : canvas.layer;
        if (plane.superlayer != parent) [parent insertSublayer:plane atIndex:0];
        CGFloat angle = 0;
        CGPoint center = CGPointMake(CGRectGetMidX(target), CGRectGetMidY(target));
        if (pin) {
            CGPoint a = [canvas convertPoint:CGPointZero toView:home];
            CGPoint b = [canvas convertPoint:CGPointMake(100,0) toView:home];
            CGFloat quarter = M_PI_2;
            angle = round(atan2(b.y-a.y,b.x-a.x)/quarter)*quarter;
            center = CGPointMake(CGRectGetMidX(home.bounds), CGRectGetMidY(home.bounds));
            CGSize size = home.bounds.size;
            if (fabs(sin(angle)) > 0.5) size = CGSizeMake(size.height, size.width);
            target = (CGRect){CGPointZero,size};
        }
        plane.affineTransform = CGAffineTransformMakeRotation(angle);
        plane.bounds = (CGRect){CGPointZero,target.size};
        plane.position = center;
        target = surface.backgroundPlane.bounds;
        if (surface.webView && pin) {
            // WebKit needs a live UIWindow even when the previous wallpaper
            // was a Metal scene. Keep it below every Home control.
            WKWebView *web = surface.webView;
            if (web.superview != home) [home insertSubview:web atIndex:0];
            web.transform = plane.affineTransform;
            web.bounds = target;
            web.center = center;
        }
    }
    if (!CGRectEqualToRect(surface.frame, target)) {
        surface.frame = target;
        [surface setNeedsLayout];
    }
    if (surface.backgroundPlane && surface.remoteHostLayer) {
        if (surface.remoteHostLayer.superlayer != surface.backgroundPlane)
            [surface.backgroundPlane addSublayer:surface.remoteHostLayer];
        [surface layoutRemoteHostLayer];
    }
    [CATransaction commit];
}

static void WMAttachSurfaceToVC(UIViewController *vc, int kind) {
    // 0 = shared Home / Stage Manager, 1 = Lock
    if (!vc || !vc.view) return;
    UIView *canvas = vc.view;
    WMLiveSurfaceView *surface = objc_getAssociatedObject(canvas, &kWMSurfaceKey);
    if (!surface) {
        surface = [[WMLiveSurfaceView alloc] initWithFrame:WMFullScreenRectInView(canvas)];
        surface.isLockScreen = (kind == 1);
        surface.canvas = canvas;
        objc_setAssociatedObject(canvas, &kWMSurfaceKey, surface, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (kind == 1) {
            surface.autoresizingMask = UIViewAutoresizingNone;
            [canvas insertSubview:surface atIndex:0];
            [canvas addGestureRecognizer:[[WMCoverTap alloc] initWithSurface:surface]];
        } else {
            CALayer *plane = [WMBackdropLayer layer];
            plane.actions = @{@"position": NSNull.null, @"bounds": NSNull.null, @"opacity": NSNull.null};
            plane.frame = surface.frame;
            plane.contentsGravity = kCAGravityResizeAspectFill;
            plane.masksToBounds = YES;
            surface.backgroundPlane = plane;
            [plane addSublayer:surface.layer];
            [canvas.layer insertSublayer:plane atIndex:0];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (surface.canvas) {
                    WMLayoutSurface(surface);
                    [surface applyActiveWallpaper];
                    WMReportApply();
                }
            });
        }
    }
    if (kind == 1) {
        gLockSurface = surface;
        WMPlaceLockSurface(surface);
    }
    else gHomeSurface = surface;
    WMLayoutSurface(surface);
}

// Acknowledge the specific write, never the preceding wallpaper. A lock canvas
// can be absent until first wake. This reports attachment, not visible frames.
static void WMReportApply(void) {
    if (!gApplyRequest.length || !gPrefs.enabled || !gActivePath.length) return;
    BOOL home = gHomeSurface.canvas && gHomeSurface.backgroundPlane.superlayer &&
                !gHomeSurface.hidden && gHomeSurface.loadedKey.length;
    BOOL lock = gLockSurface.canvas && gLockSurface.superview == gLockSurface.canvas &&
                !gLockSurface.hidden && gLockSurface.loadedKey.length;
    NSDictionary *result = @{@"request":gApplyRequest, @"home":@(home), @"lock":@(lock),
                             @"webLoading":@(home && gHomeSurface.webView && !gHomeSurface.webDidFinish)};
    static NSDictionary *last;
    if ([last isEqualToDictionary:result]) return;
    NSString *path = [kWMLibraryDir stringByAppendingPathComponent:@"_apply_result.plist"];
    if ([result writeToFile:path atomically:YES]) last = result;
}

static void hook_homeViewDidLoad(id selfObj, SEL _cmd) {
    if (orig_homeViewDidLoad) orig_homeViewDidLoad(selfObj, _cmd);
    WMAttachSurfaceToVC((UIViewController *)selfObj, 0);
}
static void hook_homeLayout(id selfObj, SEL _cmd) {
    if (orig_homeLayout) orig_homeLayout(selfObj, _cmd);
    UIViewController *vc = (UIViewController *)selfObj;
    if (gHomeSurface.canvas == vc.view) WMLayoutSurface(gHomeSurface);
    else if (!gHomeSurface || (!gHomeSurface.canvas.window && vc.view.window)) WMAttachSurfaceToVC(vc, 0);
}

// Do not put a second copy above the Dock or the icons. Suppress only
// the foreground stage's Home backdrop blur. Leave the app switcher,
// Control Center, lock screen and all geometry/animation timing native.
static double (*orig_stageBlur)(id,SEL);
static unsigned gBlurQueries;
static double hook_stageBlur(id obj,SEL cmd) {
    double native = orig_stageBlur(obj,cmd);
    if (!NSThread.isMainThread || !gPrefs.enabled || !gPrefs.showHome ||
        !gHomeSurface.backgroundPlane || gHomeSurface.hidden || !gActivePath.length) return native;
    ++gBlurQueries;
    return 0;
}

static void WMRecordDisplayState(void) {
    static NSString *previous;
    UIWindow *home = gHomeSurface.canvas.window;
    UIWindow *stage = gSwitcherCanvas.window;
    CALayer *plane = gHomeSurface.backgroundPlane;
    NSString *v = [NSString stringWithFormat:@"home=%d alpha=%.2f stage=%d alpha=%.2f parent=%@ plane=%@ hidden=%d blurHook=%d used=%d\n",
        home && !home.hidden, home.alpha, stage && !stage.hidden, stage.alpha,
        NSStringFromClass([plane.superlayer.delegate class]), NSStringFromCGRect(plane.frame),
        plane.hidden, !!orig_stageBlur, !!gBlurQueries];
    v = [v stringByAppendingFormat:@"stageCovered=%d homePaused=%d daemonPaused=%d\n",
        gStageCovered, gHomeSurface.isPaused, gLastDaemonPaused];
    if ([v isEqual:previous]) return;
    previous = v;
    NSMutableString *data = [v mutableCopy];
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            NSString *name = NSStringFromClass(w.class);
            if (![name containsString:@"Wallpaper"] && ![name containsString:@"Dock"] &&
                ![name containsString:@"HomeScreen"] && ![name containsString:@"Switcher"]) continue;
            [data appendFormat:@"%@ %.1f hidden=%d alpha=%.2f %@\n",name,w.windowLevel,w.hidden,w.alpha,NSStringFromCGRect(w.bounds)];
        }
    }
    [data writeToFile:@"/tmp/wm_display.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static IMP WMObserveGeometry(const char *name, const char *selector, const char *encoding, IMP hook) {
    Class cls = objc_getClass(name);
    SEL sel = sel_registerName(selector);
    if (!WMClassOwnsSelector(cls, sel)) return NULL;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m || strcmp(method_getTypeEncoding(m), encoding) != 0) return NULL;
    return method_setImplementation(m, hook);
}

static void hook_stageViewDidLoad(id selfObj, SEL cmd) {
    orig_stageViewDidLoad(selfObj,cmd);
    gSwitcherCanvas = ((UIViewController *)selfObj).view;
}
static void hook_stageLayout(id selfObj, SEL cmd) {
    orig_stageLayout(selfObj,cmd);
    gSwitcherCanvas = ((UIViewController *)selfObj).view;
    WMSchedulePlaybackCheck();
}
static void hook_lockViewDidLoad(id selfObj, SEL _cmd) {
    if (orig_lockViewDidLoad) orig_lockViewDidLoad(selfObj, _cmd);
    WMAttachSurfaceToVC((UIViewController *)selfObj, 1);
}
static void hook_lockLayout(id selfObj, SEL _cmd) {
    if (orig_lockLayout) orig_lockLayout(selfObj, _cmd);
    UIViewController *vc = (UIViewController *)selfObj;
    if (!gLockSurface || gLockSurface.canvas != vc.view) WMAttachSurfaceToVC(vc, 1);
    else WMPlaceLockSurface(gLockSurface);
}
static void hook_setBacklight(id selfObj, SEL _cmd, float factor, long long source, BOOL animated, id comp) {
    if (orig_setBacklight) orig_setBacklight(selfObj, _cmd, factor, source, animated, comp);
    BOOL wasOn = gScreenOn;
    gScreenOn = (factor > 0.001f);
    if (gScreenOn == wasOn) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gScreenOn) WMRefreshLockSurface();
        WMReconcilePlayback();
    });
}

static void WMDumpViewTreeOnce(void) {
    @try {
        NSMutableString *s = [NSMutableString stringWithFormat:@"WM 2.3.0-44 diag active=%@ enabled=%d remoteCtx=%u remoteFrames=%llu\n",
                              gActivePath ?: @"(nil)", gPrefs.enabled, gRemoteContextId, (unsigned long long)gRemoteFramesPresented];
        [s appendFormat:@"stageHooks=%d/%d homeBounds=%@ stageBounds=%@\n",
            !!orig_stageBlur, !!gBlurQueries, NSStringFromCGRect(gHomeSurface.canvas.bounds),
            NSStringFromCGRect(gSwitcherCanvas.bounds)];
        for (WMLiveSurfaceView *surface in @[gHomeSurface ?: NSNull.null]) {
            if (![surface isKindOfClass:WMLiveSurfaceView.class]) continue;
            CALayer *plane = surface.backgroundPlane;
            [s appendFormat:@"window=%@ parent=%@ angle=%.2f foreground=%d\n",
                NSStringFromClass(surface.canvas.window.class), NSStringFromClass([plane.superlayer.delegate class]),
                atan2(plane.affineTransform.b,plane.affineTransform.a), !!WMFrontmostBundleID().length];
            [s appendFormat:@"plane=%@ attached=%d opacity=%.1f hostBounds=%@ pos=%@ attached=%d preview=%d\n",
                NSStringFromCGRect(plane.frame), plane.superlayer != nil, plane.opacity,
                NSStringFromCGRect(surface.remoteHostLayer.bounds), NSStringFromCGPoint(surface.remoteHostLayer.position),
                surface.remoteHostLayer.superlayer == plane, !!plane.contents];
        }
        WMLiveSurfaceView *v = gHomeSurface;
        [s appendFormat:@"gHomeSurface=%@ frame=%@ hidden=%d alpha=%.2f hostCtx=%u posterHidden=%d web=%@ fin=%d retries=%ld err=%@\n"
                         "gLockSurface=%@ frame=%@ hidden=%d paused=%d hostCtx=%u\n",
            v ? NSStringFromClass([v class]) : @"nil",
            v ? NSStringFromCGRect(v.remoteHostLayer ? v.remoteHostLayer.frame : v.frame) : @"none",
            v ? (int)v.hidden : -1,
            v ? v.alpha : -1.0,
            v.remoteHostLayer ? v.remoteHostLayer.contextId : 0,
            v.posterImageView ? (int)v.posterImageView.hidden : -1,
            v.webView ? NSStringFromCGRect(v.webView.frame) : @"nil",
            v ? (int)v.webDidFinish : -1,
            (long)(v ? v.webRetryCount : -1),
            v.lastWebError ?: @"(none)",
            gLockSurface ? NSStringFromClass([gLockSurface class]) : @"nil",
            gLockSurface ? NSStringFromCGRect(gLockSurface.frame) : @"none",
            gLockSurface ? (int)gLockSurface.hidden : -1,
            gLockSurface ? (int)gLockSurface.isPaused : -1,
            gLockSurface.remoteHostLayer ? gLockSurface.remoteHostLayer.contextId : 0];
        [s appendFormat:@"locked=%d on=%d poster=%d hostAttached=%d top=%d\n", WMIsDeviceLocked(),gScreenOn,
            gLockSurface.posterImageView.image && !gLockSurface.posterImageView.hidden,
            !!gLockSurface.remoteHostLayer && gLockSurface.remoteHostLayer.superlayer == gLockSurface.layer,
            !!gLockSurface.remoteHostLayer && gLockSurface.layer.sublayers.lastObject == gLockSurface.remoteHostLayer];
        UIView *lockCanvas = gLockSurface.canvas;
        [s appendFormat:@"lock canvas=%@ attached=%d window=%@ visible=%d host=%@\n",
            NSStringFromClass(lockCanvas.class), gLockSurface.superview == lockCanvas,
            NSStringFromClass(lockCanvas.window.class), !!lockCanvas.window && !lockCanvas.window.hidden,
            NSStringFromCGRect(gLockSurface.remoteHostLayer.frame)];
        if (lockCanvas.window) {
            [s appendFormat:@"lock screenRect=%@ window=%@ scale=%.2f\n",
                NSStringFromCGRect([gLockSurface convertRect:gLockSurface.bounds toView:lockCanvas.window]),
                NSStringFromCGRect(lockCanvas.window.bounds), lockCanvas.window.screen.scale];
        }
        for (UIView *sub in lockCanvas.subviews) {
            [s appendFormat:@"lock child=%@ hidden=%d alpha=%.2f\n", NSStringFromClass(sub.class), sub.hidden, sub.alpha];
        }
        if (v && v.canvas) {
            UIView *sv = v.canvas;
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
        WMObserveBars();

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

        orig_stageBlur = (__typeof__(orig_stageBlur))WMObserveGeometry(
            "SBFullScreenContinuousExposeSwitcherModifier", "homeScreenBackdropBlurProgress", "d16@0:8", (IMP)hook_stageBlur);
        [NSNotificationCenter.defaultCenter addObserverForName:UIWindowDidBecomeVisibleNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            UIWindow *w = n.object;
            if (w == gHomeSurface.canvas.window)
                WMLayoutSurface(gHomeSurface);
            if (w == gLockSurface.canvas.window) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    WMRefreshLockSurface();
                    WMReconcilePlayback();
                });
            }
        }];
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
            SEL layout = WMClassOwnsSelector(lockCls, @selector(viewDidLayoutSubviews))
                ? @selector(viewDidLayoutSubviews) : @selector(viewWillLayoutSubviews);
            if (WMClassOwnsSelector(lockCls, layout)) {
                Method m2 = class_getInstanceMethod(lockCls, layout);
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

        int frameToken=-1;
        notify_register_dispatch("com.tony.wallpapermachine/frame.ready",&frameToken,dispatch_get_main_queue(),^(int t){
            (void)t;
            WMReadTransitionFrame();
        });
        int tFront = -1;
        notify_register_dispatch("com.apple.springboard.frontmostapplicationchanged", &tFront,
            dispatch_get_main_queue(), ^(int t) {
                (void)t;
                WMSchedulePlaybackCheck();
            });
        notify_register_dispatch("com.apple.springboard.hasBlankedScreen",&wmScreenToken,dispatch_get_main_queue(),^(int t){
            uint64_t state=0;
            if (notify_get_state(t,&state)!=NOTIFY_STATUS_OK) return;
            wmBlank=state!=0;
            WMReconcilePlayback();
        });
        int displayToken=-1;
        notify_register_dispatch("com.apple.iokit.hid.displayStatus",&displayToken,dispatch_get_main_queue(),^(int t){
            uint64_t state=0;
            if (notify_get_state(t,&state)!=NOTIFY_STATUS_OK || state>1) return;
            wmBlank=state==0;
            if (!wmBlank) gScreenOn=YES;
            WMReconcilePlayback();
        });
        int tLock = -1;
        notify_register_dispatch("com.apple.springboard.lockstate", &tLock, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            WMRefreshLockSurface();
            WMReconcilePlayback();
        });
        int t1 = -1, t2 = -1, t3 = -1;
        void (^reloadBlock)(int) = ^(int t) {
            (void)t;
            WMReloadPrefs();
            if (gHomeSurface) {
                WMLayoutSurface(gHomeSurface);
                [gHomeSurface applyActiveWallpaper];
            }
            if (gLockSurface) {
                WMPlaceLockSurface(gLockSurface);
                [gLockSurface applyActiveWallpaper];
            }
            WMReconcilePlayback();
            WMReportApply();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4*NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                WMDumpViewTreeOnce();
            });
        };
        notify_register_dispatch(kNotifPrefsChanged, &t1, dispatch_get_main_queue(), reloadBlock);
        notify_register_dispatch(kNotifSceneReload, &t2, dispatch_get_main_queue(), reloadBlock);
        notify_register_dispatch(kNotifContextReady, &t3, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            WMReadRemoteState();
            // A restarted renderer has no record of an earlier pause.
            gLastDaemonPaused = -1;
            wmLimit=0;
            WMReconcilePlayback();
            if (gHomeSurface) [gHomeSurface attachRemoteContextIfMatching];
            if (gLockSurface) [gLockSurface attachRemoteContextIfMatching];
            WMDumpViewTreeOnce();
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (gHomeSurface) [gHomeSurface reloadWebIfNeeded];
            if (gLockSurface) [gLockSurface reloadWebIfNeeded];
            WMDumpViewTreeOnce();
            WMReconcilePlayback();
            gReconcileTimer = [NSTimer scheduledTimerWithTimeInterval:1.5 repeats:YES block:^(NSTimer *t) {
                (void)t;
                WMReconcilePlayback();
            }];
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 7 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (gHomeSurface) [gHomeSurface reloadWebIfNeeded];
            if (gLockSurface) [gLockSurface reloadWebIfNeeded];
            WMDumpViewTreeOnce();
        });
    }
}
