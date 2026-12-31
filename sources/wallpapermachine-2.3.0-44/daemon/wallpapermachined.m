// wallpapermachined: Out-of-process arm64 Metal Scene & WebM renderer daemon for iPadOS 16-17.
// Links libWallpaperMachineEngine.dylib (wescene-renderer + Rust naga GLSL->MSL + VideoToolbox),
// renders into a remote CAContext-hosted CAMetalLayer, and publishes contextId for SpringBoard's
// CALayerHost so BOTH M2 (arm64e SpringBoard) and A10X (arm64 SpringBoard) display real live
// Steam Workshop Metal scenes with complete crash isolation (zero SafeMode risk).

#import "WMRemoteGeometry.h"
#import "WMFramePolicy.h"
#import "../tweak/WMSaverPolicy.h"
#import "../tweak/WMAudioPolicy.h"
extern uint64_t owe_ios_audio_activity(unsigned field);
extern uint64_t owe_ios_spring_activity(unsigned field);
extern uint64_t owe_ios_pointer_activity(unsigned field);
extern uint64_t owe_ios_pose_updates(void);
extern void owe_ios_set_balanced(bool value);
extern void owe_ios_compact_art(bool value);
extern uint32_t owe_ios_effect_count(void);
extern uint64_t owe_ios_saved_texels(void);
extern uint64_t owe_ios_pass_metric(unsigned field);
extern void owe_ios_trim_cache(void);
static int wmSaverFPS;
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <QuartzCore/CAMetalLayer.h>
#import <dlfcn.h>
#import <mach/mach.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <signal.h>
#import <sys/socket.h>
#import <sys/stat.h>
#import <sys/un.h>
#import <unistd.h>
#include "SceneWallpaperBindings.h"
#include "WMWeather.h"

static BOOL WMOlderGPU(void) {
    static BOOL olderGPU;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        olderGPU = device && ![device supportsFamily:MTLGPUFamilyApple5];
    });
    return olderGPU;
}

static const char *kWMCursorSockPath = "/tmp/wm_cursor.sock";

typedef struct __attribute__((packed)) {
    float nx;        // normalized [0..1] X
    float ny;        // normalized [0..1] Y
    int32_t action;  // 0 = move, 1 = down, 2 = up, 3 = complete lock tap
} WMCursorPacket;

static NSString *const kWMPrefsPath       = @"/var/mobile/Library/Preferences/com.tony.wallpapermachine.plist";
static NSString *const kWMStatePath       = @"/tmp/wallpapermachined.state.plist";
static NSString *const kWMScreenMetrics   = @"/tmp/wm_screen_metrics.plist";
static NSString *const kWMLibraryDir      = @"/var/mobile/Media/WallpaperMachine";
static NSString *const kWMPlaylistsPath   = @"/var/mobile/Media/WallpaperMachine/_playlists.json";
static NSString *const kWMSharedAssetsDir = @"/var/mobile/Media/WallpaperMachine/_shared_assets/assets";
static NSString *const kWMShaderCacheDir  = @"/var/mobile/Media/WallpaperMachine/_shader_cache";

static const char *kNotifPrefsChanged = "com.tony.wallpapermachine/preferences.changed";
static const char *kNotifMetrics = "com.tony.wallpapermachine/screen.changed";
static const char *kNotifSceneReload  = "com.tony.wallpapermachine/scene.reload";
static const char *kNotifPause        = "com.tony.wallpapermachine/pause";
static const char *kNotifResume       = "com.tony.wallpapermachine/resume";
static const char *kNotifContextReady = "com.tony.wallpapermachine/context.ready";

// Private QuartzCore remote CAContext interface (present on iOS 16-17)
@interface CAContext : NSObject
+ (instancetype)remoteContextWithOptions:(NSDictionary *)options;
@property (nonatomic, readonly) uint32_t contextId;
@property (nonatomic, strong) CALayer *layer;
@property (nonatomic, assign) float level;
- (void)invalidate;
@end

// Cover Sheet is a secure host. Never attach a normal Home context
// to it, including while replacing the pair during a display hand-off.
extern NSString *const kCAContextSecure __attribute__((weak_import));
static CAContext *WMLockContext(Class cls) {
    if (&kCAContextSecure == NULL || !kCAContextSecure) return nil;
    return [cls remoteContextWithOptions:@{kCAContextSecure:@YES}];
}

#import "WMTransitionLayer.inc"

@interface WMSceneDaemonController : NSObject
@property (nonatomic, strong) CAContext *remoteContext;
@property (nonatomic, strong) CAContext *lockContext;
@property (nonatomic, strong) CAMetalLayer *metalLayer;
@property (nonatomic, assign) owe_scene_wallpaper *scene;
@property (nonatomic, copy) NSString *activePath;
@property (nonatomic, copy) NSString *activeOverridesPath;
@property (nonatomic, copy) NSString *activeOverridesText;
@property (nonatomic, assign) BOOL paused;
@property (nonatomic, assign) BOOL publishedLiveFrame;
@property (nonatomic, assign) NSUInteger frameCheckGeneration;
@property (nonatomic, copy) NSString *weatherPhase;
@property (nonatomic, copy) NSDictionary *weather;
@property (nonatomic, assign) NSUInteger cursorDownCount;
@property (nonatomic, assign) NSUInteger cursorUpCount;
@property (nonatomic, assign) NSUInteger lockTapCount;
@property (nonatomic, assign) BOOL pointerPressed;
@property (nonatomic, assign) WMCursorPacket pendingPoint;
@property (nonatomic, assign) CFTimeInterval pendingUntil;
@property (nonatomic, assign) NSUInteger queuedTaps;
@property (nonatomic, assign) NSUInteger displayRebinds;
@property (nonatomic, assign) int displayOwner;
@property (nonatomic, assign) NSUInteger recoveredReleases;
@property (nonatomic, assign) CFTimeInterval lastPointerActivity;
- (void)releaseHeldPointer:(BOOL)recovered;
@property (nonatomic, assign) int targetFPS;
@property (nonatomic, assign) BOOL balanced, reduceEffects;
@property (nonatomic, assign) BOOL tabletBudget;
@property (nonatomic, assign) BOOL waitingForDisplay;
@property (nonatomic, assign) int shortExits;
@property (nonatomic, assign) CFTimeInterval loadStarted, retryAfter;
@property (nonatomic, assign) BOOL observedDisplay;
@property (nonatomic, strong) dispatch_source_t memoryMonitor;
@property (nonatomic, assign) NSUInteger memoryWarnings;
@property (nonatomic, assign) BOOL displayOff;
@property (nonatomic, assign) BOOL policyPaused;
@property (nonatomic, assign) BOOL deferredLoad;
@property (nonatomic, assign) BOOL deferredForce;
@property (nonatomic, assign) int appliedFPS;
@property (nonatomic, assign) BOOL burstPending;
@property (nonatomic, assign) double renderScale;
@property (nonatomic, assign) CGFloat displayScale;
@property (nonatomic, assign) int fillMode;
@property (nonatomic, assign) BOOL muted;
@property (nonatomic, assign) float volume;
@property (nonatomic, assign) BOOL audioSessionReady;
@property (nonatomic, assign) NSUInteger audioReleaseGeneration;
@property (nonatomic, assign) NSInteger audioSessionError;
- (void)configureAudioSessionMuted:(BOOL)muted;
@property (nonatomic, strong) NSTimer *playlistTimer;
@property (nonatomic, strong) NSTimer *healthTimer;
@property (nonatomic, assign) NSTimeInterval lastPlaylistRotateAt;
@property (nonatomic, assign) int cursorSockFD;
@property (nonatomic, strong) dispatch_source_t cursorSource;
- (void)reloadFromPrefs:(BOOL)force;
- (void)setScenePaused:(BOOL)paused;
- (void)startCursorListener;
- (void)teardown;
@end

@implementation WMSceneDaemonController

- (instancetype)init {
    self = [super init];
    if (self) {
        _targetFPS = 60;
        _renderScale = 1.0;
        _fillMode = 2;
        _muted = YES;
        _volume = 0.20f;
        _cursorSockFD = -1;
        _lastPlaylistRotateAt = [[NSDate date] timeIntervalSince1970];
        [self startPlaylistTimer];
        [self startCursorListener];
        [self startHealthTimer];
        _memoryMonitor = dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0,
            DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL, dispatch_get_main_queue());
        if (_memoryMonitor) {
            __weak typeof(self) weak=self;
            dispatch_source_set_event_handler(_memoryMonitor, ^{
                WMSceneDaemonController *s=weak;
                if (!s) return;
                s.memoryWarnings++;
                owe_ios_trim_cache();
                // A hidden scene can be rebuilt on wake without disrupting
                // a visible Home or lock screen. Keep its cached poster.
                if (s.displayOff && s.scene && s.balanced) {
                    s.deferredLoad=YES;
                    [s teardown];
                }
            });
            dispatch_resume(_memoryMonitor);
        }
    }
    return self;
}

- (void)refreshBudget {
    if (!self.scene || self.paused) return;
    BOOL active = self.lastPointerActivity > 0 && CACurrentMediaTime()-self.lastPointerActivity < 1.5;
    int thermal=(int)NSProcessInfo.processInfo.thermalState;
    int fps = self.tabletBudget ? WMTabletFPS(self.targetFPS,wmSaverFPS,thermal,active)
                                : WMSceneFPS(self.targetFPS,wmSaverFPS,self.balanced,thermal,active);
    if (self.balanced) {
        double gpuMs=((WMTransitionLayer *)self.metalLayer).averageGPUms;
        // Balanced without tablet budgeting or reduced effects is the
        // automatic 3x path on older phones. Keep low-power limits intact.
        if (!self.tabletBudget && !self.reduceEffects && !NSProcessInfo.processInfo.lowPowerModeEnabled)
            fps=WMPhoneCadence(fps,self.targetFPS,wmSaverFPS,thermal,active,gpuMs,self.appliedFPS);
        fps=WMPacedFPS(fps,gpuMs,thermal,active);
    }
    // Avoid a burst of full-screen allocations and GPU submissions while
    // the first frames are still landing after a launcher restart.
    if (self.tabletBudget && !active && CACurrentMediaTime()-self.loadStarted<3.0)
        fps=MIN(fps,12);
    if (fps != self.appliedFPS && !owe_scene_wallpaper_set_target_fps(self.scene, fps))
        self.appliedFPS = fps;
}

- (void)startBurst {
    if (self.burstPending || self.paused || !self.scene) return;
    [self refreshBudget];
    self.burstPending = YES;
    __weak typeof(self) weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1550*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        WMSceneDaemonController *s = weak;
        s.burstPending = NO;
        if (!s || !s.scene || s.paused) return;
        if (CACurrentMediaTime()-s.lastPointerActivity < 1.5) [s startBurst];
        else [s refreshBudget];
    });
}

- (void)startHealthTimer {
    __weak typeof(self) weakSelf = self;
    self.healthTimer = [NSTimer scheduledTimerWithTimeInterval:3.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        WMSceneDaemonController *s = weakSelf;
        if (!s || !s.scene || !s.remoteContext || !s.metalLayer) return;
        [s refreshBudget];
        [s writeStateContextId:s.remoteContext.contextId
                         width:(uint32_t)s.metalLayer.bounds.size.width
                        height:(uint32_t)s.metalLayer.bounds.size.height
                         scale:(double)s.metalLayer.contentsScale
                          path:s.activePath
                       notify:NO];
    }];
}

- (void)checkPointerRelease {
    __weak typeof(self) weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        WMSceneDaemonController *s = weak;
        if (!s.pointerPressed) return;
        if (CACurrentMediaTime()-s.lastPointerActivity >= 0.48) [s releaseHeldPointer:YES];
        else [s checkPointerRelease];
    });
}

- (void)releaseHeldPointer:(BOOL)recovered {
    if (!self.pointerPressed) return;
    self.pointerPressed = NO;
    if (self.scene && recovered) owe_scene_wallpaper_mouse_enter(self.scene,false);
    if (self.scene && !owe_scene_wallpaper_mouse_button(self.scene,0,false)) {
        self.cursorUpCount++;
        if (recovered) self.recoveredReleases++;
        owe_scene_wallpaper_mouse_enter(self.scene,false);
    }
}

- (void)flushPendingPoint {
    WMCursorPacket tap=self.pendingPoint;
    CFTimeInterval until=self.pendingUntil;
    self.pendingPoint=(WMCursorPacket){0};
    self.pendingUntil=0;
    if (!until || !self.scene || self.paused || self.displayOff || CACurrentMediaTime()>until) return;
    self.lastPointerActivity=CACurrentMediaTime();
    [self startBurst];
    [(WMTransitionLayer *)self.metalLayer observePoint:CGPointMake(tap.nx,tap.ny) lock:tap.action==3];
    owe_scene_wallpaper_mouse_enter(self.scene,true);
    owe_scene_wallpaper_mouse_input(self.scene,tap.nx,tap.ny);
    int down=owe_scene_wallpaper_mouse_button(self.scene,0,true);
    int up=owe_scene_wallpaper_mouse_button(self.scene,0,false);
    owe_scene_wallpaper_mouse_enter(self.scene,false);
    if (!down && !up) {
        if (tap.action==3) self.lockTapCount++;
        self.cursorDownCount++;
        self.cursorUpCount++;
        self.queuedTaps++;
    }
}
- (void)startCursorListener {
    unlink(kWMCursorSockPath);
    int fd = socket(AF_UNIX, SOCK_DGRAM, 0);
    if (fd < 0) return;
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    strncpy(addr.sun_path, kWMCursorSockPath, sizeof(addr.sun_path) - 1);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        close(fd);
        return;
    }
    chmod(kWMCursorSockPath, 0666);
    self.cursorSockFD = fd;

    __weak typeof(self) weakSelf = self;
    dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(src, ^{
        WMSceneDaemonController *strongSelf = weakSelf;
        if (!strongSelf) return;
        WMCursorPacket pkt;
        ssize_t n;
        WMCursorPacket lastMove = {0};
        BOOL hasMove = NO;
        while ((n = recv(fd, &pkt, sizeof(pkt), 0)) == (ssize_t)sizeof(pkt)) {
            if (strongSelf.paused || pkt.action<0 || pkt.action>4 ||
                !isfinite(pkt.nx) || !isfinite(pkt.ny)) continue;
            // A genuine new interaction can recover before an idle retry.
            if (!strongSelf.scene && strongSelf.retryAfter && (pkt.action==1 || pkt.action==3)) {
                strongSelf.retryAfter=0;
                [strongSelf reloadFromPrefs:NO];
            }
            if (!strongSelf.scene) continue;
            if (strongSelf.pendingUntil && strongSelf.pendingPoint.action==1 && pkt.action==2) {
                // Mark as a completed Home tap, distinct from a fresh press.
                WMCursorPacket point=strongSelf.pendingPoint;
                point.action=2;
                strongSelf.pendingPoint=point;
                if (strongSelf.publishedLiveFrame) [strongSelf flushPendingPoint];
                continue;
            }
            if (!strongSelf.publishedLiveFrame && (pkt.action==1 || pkt.action==3)) {
                // SceneWallpaper clears button history while binding a scene.
                // The first committed frame is the earliest reliable replay point.
                pkt.nx=fminf(1,fmaxf(0,pkt.nx)); pkt.ny=fminf(1,fmaxf(0,pkt.ny));
                strongSelf.pendingPoint=pkt;
                strongSelf.pendingUntil=CACurrentMediaTime()+3.0;
                __weak WMSceneDaemonController *weak=strongSelf;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC),dispatch_get_main_queue(),^{
                    WMSceneDaemonController *c=weak;
                    if (c.pendingUntil && c.pendingUntil<=CACurrentMediaTime()) {
                        c.pendingUntil=0; c.pendingPoint=(WMCursorPacket){0};
                    }
                });
                hasMove=NO;
                continue;
            }
            if (pkt.action==4) {
                strongSelf.pendingUntil=0;
                strongSelf.pendingPoint=(WMCursorPacket){0};
                [strongSelf releaseHeldPointer:YES];
                hasMove=NO;
                continue;
            }
            double x = fmax(0.0, fmin(1.0, (double)pkt.nx));
            double y = fmax(0.0, fmin(1.0, (double)pkt.ny));
            if (pkt.action == 1 || pkt.action == 3) [strongSelf releaseHeldPointer:YES];
            if (pkt.action==1 || pkt.action==3)
                [(WMTransitionLayer *)strongSelf.metalLayer observePoint:CGPointMake(x,y) lock:pkt.action==3];
            strongSelf.lastPointerActivity = CACurrentMediaTime();
            [strongSelf startBurst];
            if (pkt.action == 3) {
                // A tap is one datagram, so a full socket cannot lose only
                // the release. The renderer delivers the edges on separate ticks.
                owe_scene_wallpaper_mouse_enter(strongSelf.scene, true);
                owe_scene_wallpaper_mouse_input(strongSelf.scene, x, y);
                int down = owe_scene_wallpaper_mouse_button(strongSelf.scene, 0, true);
                int up = owe_scene_wallpaper_mouse_button(strongSelf.scene, 0, false);
                // The renderer snapshots entry state with each transition.
                owe_scene_wallpaper_mouse_enter(strongSelf.scene, false);
                if (!down && !up) {
                    strongSelf.lockTapCount++;
                    strongSelf.cursorDownCount++;
                    strongSelf.cursorUpCount++;
                }
                hasMove = NO;
            } else if (pkt.action == 1) {
                owe_scene_wallpaper_mouse_enter(strongSelf.scene, true);
                owe_scene_wallpaper_mouse_input(strongSelf.scene, x, y);
                if (!owe_scene_wallpaper_mouse_button(strongSelf.scene, 0, true)) {
                    strongSelf.cursorDownCount++;
                    strongSelf.pointerPressed = YES;
                    // A datagram or the ending UIKit event can be lost. A
                    // stationary Home long press belongs to icon editing.
                    [strongSelf checkPointerRelease];
                }
                hasMove = NO;
            } else if (pkt.action == 2) {
                if (!strongSelf.pointerPressed) continue;
                if (hasMove) owe_scene_wallpaper_mouse_input(strongSelf.scene,lastMove.nx,lastMove.ny);
                owe_scene_wallpaper_mouse_input(strongSelf.scene, x, y);
                [strongSelf releaseHeldPointer:NO];
                hasMove = NO;
            } else {
                lastMove = pkt;
                hasMove = YES;
            }
        }
        if (hasMove && strongSelf.pointerPressed && strongSelf.scene && !strongSelf.paused) {
            double x = fmax(0.0, fmin(1.0, (double)lastMove.nx));
            double y = fmax(0.0, fmin(1.0, (double)lastMove.ny));
            owe_scene_wallpaper_mouse_enter(strongSelf.scene, true);
            owe_scene_wallpaper_mouse_input(strongSelf.scene, x, y);
        }
    });
    dispatch_resume(src);
    self.cursorSource = src;
}

- (void)startPlaylistTimer {
    __weak typeof(self) weakSelf = self;
    self.playlistTimer = [NSTimer scheduledTimerWithTimeInterval:30.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        [weakSelf checkPlaylistRotation];
    }];
}

- (void)checkPlaylistRotation {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:kWMPrefsPath];
    if (![prefs isKindOfClass:[NSDictionary class]]) return;
    if (![prefs[@"enabled"] boolValue] || ![prefs[@"playlistAutoRotate"] boolValue]) return;
    NSString *plID = [prefs[@"activePlaylistID"] isKindOfClass:[NSString class]] ? prefs[@"activePlaylistID"] : nil;
    if (!plID.length) return;
    NSInteger intervalMin = [prefs[@"playlistIntervalMinutes"] integerValue];
    if (intervalMin < 1) intervalMin = 30;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - self.lastPlaylistRotateAt < (NSTimeInterval)(intervalMin * 60)) return;

    NSData *data = [NSData dataWithContentsOfFile:kWMPlaylistsPath];
    if (!data) return;
    NSArray *playlists = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![playlists isKindOfClass:[NSArray class]]) return;
    NSDictionary *target = nil;
    for (NSDictionary *pl in playlists) {
        if ([pl isKindOfClass:[NSDictionary class]] && [pl[@"id"] isKindOfClass:[NSString class]] &&
            [[pl[@"id"] lowercaseString] isEqualToString:[plID lowercaseString]]) {
            target = pl;
            break;
        }
    }
    NSArray *ids = [target[@"wallpaperIDs"] isKindOfClass:[NSArray class]] ? target[@"wallpaperIDs"] : nil;
    if (ids.count < 2) return;

    NSString *curPath = [prefs[@"activeWallpaperPath"] isKindOfClass:[NSString class]] ? prefs[@"activeWallpaperPath"] : @"";
    NSString *curID = curPath.lastPathComponent;
    NSUInteger nextIdx = 0;
    if ([target[@"shuffle"] boolValue]) {
        nextIdx = arc4random_uniform((uint32_t)ids.count);
        if ([ids[nextIdx] isEqualToString:curID]) nextIdx = (nextIdx + 1) % ids.count;
    } else {
        NSUInteger idx = [ids indexOfObject:curID];
        nextIdx = (idx == NSNotFound) ? 0 : ((idx + 1) % ids.count);
    }
    NSString *nextID = ids[nextIdx];
    NSString *folder = [kWMLibraryDir stringByAppendingPathComponent:nextID];
    NSString *projPath = [folder stringByAppendingPathComponent:@"project.json"];
    NSData *pd = [NSData dataWithContentsOfFile:projPath];
    NSDictionary *proj = pd ? [NSJSONSerialization JSONObjectWithData:pd options:0 error:nil] : nil;
    if (![proj isKindOfClass:[NSDictionary class]]) return;

    NSMutableDictionary *mut = [prefs mutableCopy];
    mut[@"activeWallpaperPath"] = folder;
    mut[@"activeWallpaperName"] = proj[@"title"] ?: nextID;
    mut[@"activeWallpaperType"] = [proj[@"type"] isKindOfClass:[NSString class]] ? [proj[@"type"] lowercaseString] : @"scene";
    mut[@"activeWallpaperFile"] = proj[@"file"] ?: @"";
    mut[@"activeWallpaper"] = nextID;
    [mut writeToFile:kWMPrefsPath atomically:YES];
    self.lastPlaylistRotateAt = now;
    notify_post(kNotifPrefsChanged);
    notify_post(kNotifSceneReload);
}

- (void)writeStateContextId:(uint32_t)ctxId width:(uint32_t)w height:(uint32_t)h scale:(double)scale path:(NSString *)path notify:(BOOL)shouldNotify {
    owe_surface_health health;
    memset(&health, 0, sizeof(health));
    if (self.scene) {
        owe_scene_wallpaper_surface_health(self.scene, &health);
    }
    // An encoded frame need not have reached either layer yet.
    WMTransitionLayer *output=(WMTransitionLayer *)self.metalLayer;
    BOOL live = ctxId && health.frames_presented && !health.stop_reason &&
                (!self.lockContext || output.sharedFrames>0);
    if (live && !self.publishedLiveFrame) {
        if (self.pendingUntil && self.pendingPoint.action!=1) [self flushPendingPoint];
        WMTransitionLayer *layer=(WMTransitionLayer *)self.metalLayer;
        if (!self.balanced) {
            [layer prepareFrame:path];
        } else {
            // Avoid overlapping readback + JPEG encoding with GPU uploads
            // and the SpringBoard launch. Never cache a replaced scene.
            __weak WMTransitionLayer *pending=layer;
            NSUInteger generation=self.frameCheckGeneration;
            __weak WMSceneDaemonController *weak=self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,6*NSEC_PER_SEC),dispatch_get_main_queue(),^{
                WMSceneDaemonController *owner=weak;
                if (!owner || generation!=owner.frameCheckGeneration || pending!=owner.metalLayer ||
                    ![owner.activePath isEqualToString:path]) return;
                [pending prepareFrame:path];
            });
        }
    }
    if (live && self.scene && (self.weather || self.weatherPhase)) {
        NSString *phase = WMWeatherPhase(self.weather, NSDate.date.timeIntervalSince1970);
        if (![phase isEqualToString:self.weatherPhase] && WMApplyWeather(self.scene,self.weather,phase) == 0)
            self.weatherPhase = phase;
    }
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&count)!=KERN_SUCCESS)
        memset(&vm,0,sizeof(vm));
    NSDictionary *state = @{
        @"footprintMB":@(vm.phys_footprint/1048576),
        @"peakMB":@(vm.ledger_phys_footprint_peak/1048576),
        @"memoryWarnings":@(self.memoryWarnings),
        @"tabletBudget":@(self.tabletBudget),
        @"nativeScaleFraction":@(self.renderScale * self.metalLayer.drawableSize.width /
            MAX(1.0,self.metalLayer.bounds.size.width*self.metalLayer.contentsScale)),
        @"paused": @(self.paused),
        @"displayOff": @(self.displayOff),
        @"policyPaused": @(self.policyPaused),
        @"displayOwner":@(self.displayOwner),
        @"displayRebinds":@(self.displayRebinds),
        @"saverFPS": @(wmSaverFPS),
        @"balancedEffects": @(self.reduceEffects),
        @"paced": @(self.balanced),
        @"thermalState": @(NSProcessInfo.processInfo.thermalState),
        @"effectiveFPS": @(self.appliedFPS),
        @"verifiedBaseDraws":@(owe_ios_pass_metric(5)),
        @"cachedBasePixels":@(owe_ios_pass_metric(0)),
        @"cleanOutputPixels":@(owe_ios_pass_metric(1)),
        @"offscreenDraws":@(owe_ios_pass_metric(2)),
        @"baseCacheBytes":@(owe_ios_pass_metric(3)),
        @"screenPasses":@(owe_ios_pass_metric(4)),
        @"savedEffectPixels": @(owe_ios_saved_texels()),
        @"reducedEffectTargets": @(owe_ios_effect_count()),
        @"displayScale": @(self.displayScale),
        @"drawableWidth": @(self.metalLayer.drawableSize.width),
        @"drawableHeight": @(self.metalLayer.drawableSize.height),
        @"renderScale": @(self.renderScale),
        @"scalingMode": @(self.fillMode),
        @"contextId": @(ctxId),
        @"protectedLock":@(self.lockContext!=nil),
        @"lockContextId": @(self.lockContext.contextId),
        @"gpuMs":@(output.lastGPUms),
        @"gpuMeanMs":@(output.averageGPUms),
        @"shortExits":@(self.shortExits),
        @"loadUptime":@(CACurrentMediaTime()-self.loadStarted),
        @"gpuFailures":@(output.gpuFailures),
        @"sharedFrames": @(((WMTransitionLayer *)self.metalLayer).sharedFrames),
        @"queuedTaps":@(self.queuedTaps),
        @"touchOutput":output.responseMetrics ?: @{},
        @"sharedDrops": @(((WMTransitionLayer *)self.metalLayer).sharedDrops),
        @"width": @(w),
        @"height": @(h),
        @"scale": @(scale),
        @"wallpaperPath": path ?: @"",
        @"pid": @(getpid()),
        @"framesCompleted": @(health.frames_completed),
        @"framesPresented": @(health.frames_presented),
        @"weatherPhase": self.weatherPhase ?: @"original",
        @"poseUpdates": @(owe_ios_pose_updates()),
        @"springSteps": @(owe_ios_spring_activity(0)),
        @"slowSpringSteps": @(owe_ios_spring_activity(1)),
        @"pointerPress": @(owe_ios_pointer_activity(0)),
        @"scriptDown": @(owe_ios_pointer_activity(1)),
        @"scriptUp": @(owe_ios_pointer_activity(2)),
        @"scriptClick": @(owe_ios_pointer_activity(3)),
        @"boneWrites": @(owe_ios_pointer_activity(4)),
        @"boneImpulses": @(owe_ios_pointer_activity(5)),
        @"cursorDown": @(self.cursorDownCount),
        @"cursorUp": @(self.cursorUpCount),
        @"lockTaps": @(self.lockTapCount),
        @"recoveredReleases": @(self.recoveredReleases),
        @"failedFrames": @(health.failed_frames),
        @"stopReason": @(health.stop_reason),
        @"muted": @(self.muted),
        @"volume": @(self.volume),
        @"audioSessionReady": @(self.audioSessionReady),
        @"audioSessionError": @(self.audioSessionError),
        @"audioCallbacks": @(owe_ios_audio_activity(0)),
        @"audioSignal": @(owe_ios_audio_activity(1)),
        @"audioSources": @(owe_ios_audio_activity(2)),
        @"audioOutputs": @(owe_ios_audio_activity(3)),
        @"audioFades": @(owe_ios_audio_activity(4)),
        @"audioFadeTimeouts": @(owe_ios_audio_activity(5)),
        @"updatedAt": @([[NSDate date] timeIntervalSince1970]),
    };
    if (self.balanced && self.scene && (shouldNotify || live!=self.publishedLiveFrame)) {
        NSLog(@"[WM load] frames=%llu mem=%@ peak=%@ warnings=%lu fps=%d off=%d",
              (unsigned long long)health.frames_presented,state[@"footprintMB"],state[@"peakMB"],
              (unsigned long)self.memoryWarnings,self.appliedFPS,self.displayOff);
    }
    if ([state writeToFile:kWMStatePath atomically:YES]) {
        if (shouldNotify || live != self.publishedLiveFrame) notify_post(kNotifContextReady);
        self.publishedLiveFrame = live;
    }
}

- (void)writeStateContextId:(uint32_t)ctxId width:(uint32_t)w height:(uint32_t)h scale:(double)scale path:(NSString *)path {
    [self writeStateContextId:ctxId width:w height:h scale:scale path:path notify:YES];
}

- (void)teardown {
    self.pendingUntil=0; self.pendingPoint=(WMCursorPacket){0};
    self.frameCheckGeneration++;
    [self releaseHeldPointer:YES];
    if (self.scene) {
        owe_scene_wallpaper_delete(self.scene);
        self.scene = NULL;
    }
    [self configureAudioSessionMuted:YES];
    if (self.remoteContext) {
        self.remoteContext.layer = nil;
        [self.remoteContext invalidate];
        self.remoteContext = nil;
    }
    if (self.lockContext) {
        self.lockContext.layer=nil;
        [self.lockContext invalidate];
        self.lockContext=nil;
    }
    self.metalLayer = nil;
    self.activePath = nil;
    self.activeOverridesText = nil;
    self.weather = nil;
    self.weatherPhase = nil;
    [self writeStateContextId:0 width:0 height:0 scale:1.0 path:@""];
}

// The ordinary health report is three seconds apart. If a new scene was
// loaded during fullscreen pause, announce its first frame on resume instead
// of showing the Workshop thumbnail until the next report. Never render while
// paused, and never poll or write per-frame during normal playback.
- (void)checkFirstFrame:(NSUInteger)attempt generation:(NSUInteger)generation {
    if (!self.scene || self.paused || self.publishedLiveFrame || attempt >= 16) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (attempt < 6 ? 65 : 175) * NSEC_PER_MSEC),
                   dispatch_get_main_queue(), ^{
        WMSceneDaemonController *s = weakSelf;
        if (!s.scene || s.frameCheckGeneration != generation || s.paused || s.publishedLiveFrame) return;
        owe_surface_health health = {0};
        if (owe_scene_wallpaper_surface_health(s.scene, &health) == 0) {
            if (health.stop_reason) return;
            if (health.frames_presented && (!s.lockContext || ((WMTransitionLayer *)s.metalLayer).sharedFrames)) {
                [s writeStateContextId:s.remoteContext.contextId width:(uint32_t)s.metalLayer.bounds.size.width
                                height:(uint32_t)s.metalLayer.bounds.size.height scale:s.metalLayer.contentsScale
                                  path:s.activePath notify:NO];
                return;
            }
        }
        [s checkFirstFrame:attempt+1 generation:generation];
    });
}

// The scene pause is queued on the engine looper. Keep the session active
// through the last audio buffer. A quick resume or a reload cancels this
// release, even if it needs the same category and volume.
- (void)releasePausedAudio:(NSUInteger)generation afterMS:(unsigned)delay {
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        WMSceneDaemonController *owner = weakSelf;
        if (!owner.paused || !owner.audioSessionReady || owner.audioReleaseGeneration != generation) return;
        if (owe_ios_audio_activity(3)) {
            [owner releasePausedAudio:generation afterMS:MIN(delay * 2, 1000u)];
            return;
        }
        [owner configureAudioSessionMuted:YES];
    });
}

- (void)setScenePaused:(BOOL)paused {
    ((WMTransitionLayer *)self.metalLayer).wmDisplayAsleep=self.displayOff;
    if (self.paused==paused) return;
    BOOL resuming = self.paused && !paused;
    if (self.paused != paused && self.scene)
        NSLog(@"[WM output] paused=%d displayOff=%d policy=%d ctx=%u binds=%lu taps=%lu",paused,self.displayOff,self.policyPaused,self.remoteContext.contextId,(unsigned long)self.displayRebinds,(unsigned long)self.lockTapCount);
    if (paused && self.scene) {
        self.pendingUntil=0; self.pendingPoint=(WMCursorPacket){0};
        [self releaseHeldPointer:YES];
        owe_scene_wallpaper_mouse_button(self.scene, 0, false);
        owe_scene_wallpaper_mouse_enter(self.scene, false);
    }
    self.paused = paused;
    if (self.scene) {
        if (!paused) [self configureAudioSessionMuted:self.muted || self.volume <= 0];
        if (resuming) [self refreshBudget];
        owe_scene_wallpaper_set_paused(self.scene, paused);
        if (paused && self.audioSessionReady)
            [self releasePausedAudio:++_audioReleaseGeneration afterMS:120];
        if (resuming && !self.publishedLiveFrame) {
            self.frameCheckGeneration++;
            [self checkFirstFrame:0 generation:self.frameCheckGeneration];
        }
    }
}

- (BOOL)needsMetalEngineForPath:(NSString *)path type:(NSString *)type file:(NSString *)file {
    if (!path.length) return NO;
    NSString *t = [type lowercaseString];
    NSString *f = [file lowercaseString];
    if ([t isEqualToString:@"scene"]) return YES;
    if ([f hasSuffix:@".pkg"] || [f hasSuffix:@"scene.json"] || [f hasSuffix:@".webm"]) return YES;
    return NO;
}

- (void)configureAudioSessionMuted:(BOOL)muted {
    ++_audioReleaseGeneration;
    if (self.audioSessionReady == !muted) return;
    NSError *error = nil;
    AVAudioSession *session = [AVAudioSession sharedInstance];
    if (muted) {
        [session setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:&error];
        self.audioSessionReady = NO;
    } else {
        self.audioSessionReady =
            [session setCategory:AVAudioSessionCategoryPlayback
                     withOptions:AVAudioSessionCategoryOptionMixWithOthers error:&error] &&
            [session setActive:YES error:&error];
    }
    self.audioSessionError = error.code;
}

// The two CAContext endpoints are scoped to the display server that was
// active when they were created. An old id can still be nonzero after a
// SpringBoard restart. Move both outputs together and preserve the renderer.
- (BOOL)reconnectOutputs {
    WMTransitionLayer *layer=(WMTransitionLayer *)self.metalLayer;
    if (!self.lockContext || !layer.currentSurface || !layer.wmUsesSharedOutput) return NO;
    Class cls=objc_getClass("CAContext");
    CAContext *a=[cls remoteContextWithOptions:@{}];
    CAContext *b=WMLockContext(cls);
    if (!a.contextId || !b.contextId || a.contextId==b.contextId) return NO;
    CAContext *oldA=self.remoteContext,*oldB=self.lockContext;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (CAContext *ctx in @[a,b]) {
        CALayer *out=[CALayer layer];
        out.frame=layer.bounds;
        out.contentsScale=layer.contentsScale;
        out.opaque=YES;
        out.contents=layer.currentSurface;
        ctx.layer=out;
    }
    layer.homeOutput=a.layer;
    layer.lockOutput=b.layer;
    self.remoteContext=a;
    self.lockContext=b;
    [CATransaction commit];
    [CATransaction flush];
    self.displayRebinds++;
    [self writeStateContextId:a.contextId width:layer.bounds.size.width height:layer.bounds.size.height
                        scale:layer.contentsScale path:self.activePath];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{
        [oldA invalidate];
        [oldB invalidate];
    });
    return YES;
}
- (void)targetScreenSize:(CGSize *)outSize scale:(CGFloat *)outScale {
    CGSize sz = CGSizeZero;
    CGFloat sc = 2.0;
    NSDictionary *m = [NSDictionary dictionaryWithContentsOfFile:kWMScreenMetrics];
    if ([m isKindOfClass:[NSDictionary class]]) {
        int current=[m[@"displayOwner"] intValue];
        if (current>1 && current!=self.displayOwner) {
            if (self.scene && self.lockContext && ![self reconnectOutputs]) {
                // A just-created layer is still waiting for its first frame.
                self.displayOwner=0;
            } else self.displayOwner=current;
        }
        double mw = [m[@"width"] doubleValue];
        double mh = [m[@"height"] doubleValue];
        double ms = [m[@"scale"] doubleValue];
        if (mw >= 320.0 && mh >= 320.0 && mw <= 4096 && mh <= 4096) {
            sz = CGSizeMake(mw, mh);
            if (ms >= 1.0 && ms <= 4.0) sc = ms;
        }
    }
    if (sz.width < 320.0 || sz.height < 320.0) {
        CGRect bounds = [UIScreen mainScreen].bounds;
        sc = [UIScreen mainScreen].scale;
        if (sc < 1.0) sc = 2.0;
        // A phone may boot in portrait before SpringBoard publishes metrics.
        BOOL tablet = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
        CGFloat w = tablet ? MAX(bounds.size.width, bounds.size.height) : bounds.size.width;
        CGFloat h = tablet ? MIN(bounds.size.width, bounds.size.height) : bounds.size.height;
        if (w < 320.0 || h < 320.0) { w = 1366.0; h = 1024.0; sc = 2.0; }
        sz = CGSizeMake(w, h);
    }
    if (outSize) *outSize = sz;
    if (outScale) *outScale = sc;
}

- (NSString *)resolvedSceneSourcePathForFolder:(NSString *)folder file:(NSString *)file {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *proj = [folder stringByAppendingPathComponent:@"project.json"];
    if ([fm fileExistsAtPath:proj]) return proj;
    if (file.length) {
        NSString *entry = [folder stringByAppendingPathComponent:file];
        if ([fm fileExistsAtPath:entry]) return entry;
    }
    NSString *pkg = [folder stringByAppendingPathComponent:@"scene.pkg"];
    if ([fm fileExistsAtPath:pkg]) return pkg;
    return folder;
}

static void WMPatchSharedShaderHeaders(NSString *assetsDir) {
    // Only migrate the bundled Steam header. Preserve a restorable copy,
    // and leave custom asset locations / unknown revisions untouched.
    if (![[assetsDir stringByResolvingSymlinksInPath] isEqualToString:[kWMSharedAssetsDir stringByResolvingSymlinksInPath]]) return;
    NSString *pbrPath = [assetsDir stringByAppendingPathComponent:@"shaders/common_pbr_2.h"];
    NSString *src = [NSString stringWithContentsOfFile:pbrPath encoding:NSUTF8StringEncoding error:nil];
    if (!src.length) return;
    NSString *bad = @"#if SHADOW_PCSS_ENABLED && !defined(GRADIENT_SAMPLER)\r\n#define SHADOW_PCSS_ACTIVE 1\r\n#else\r\n#define SHADOW_PCSS_ACTIVE 0\r\n#endif";
    NSString *badLF = @"#if SHADOW_PCSS_ENABLED && !defined(GRADIENT_SAMPLER)\n#define SHADOW_PCSS_ACTIVE 1\n#else\n#define SHADOW_PCSS_ACTIVE 0\n#endif";
    NSString *good = @"#if SHADOW_PCSS_ENABLED\n#ifndef GRADIENT_SAMPLER\n#define SHADOW_PCSS_ACTIVE 1\n#else\n#define SHADOW_PCSS_ACTIVE 0\n#endif\n#else\n#define SHADOW_PCSS_ACTIVE 0\n#endif";
    NSString *patched = src;
    if ([patched containsString:bad]) {
        patched = [patched stringByReplacingOccurrencesOfString:bad withString:good];
    } else if ([patched containsString:badLF]) {
        patched = [patched stringByReplacingOccurrencesOfString:badLF withString:good];
    }
    if ([patched isEqualToString:src]) return;
    NSString *backup = [kWMShaderCacheDir stringByAppendingPathComponent:@"common_pbr_2.h.original"];
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:backup] && ![fm copyItemAtPath:pbrPath toPath:backup error:nil]) return;
    if (![fm contentsEqualAtPath:pbrPath andPath:backup]) return;
    if ([patched writeToFile:pbrPath atomically:YES encoding:NSUTF8StringEncoding error:nil])
        NSLog(@"[wallpapermachined] Saved original and updated shared PBR shader");
}

- (void)reloadFromPrefs:(BOOL)force {
    if (self.waitingForDisplay) return;
    if (!force && self.retryAfter>CACurrentMediaTime()) return;
    self.retryAfter=0;
    if (self.displayOff) {
        self.deferredLoad = YES;
        self.deferredForce = self.deferredForce || force;
        return;
    }
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:kWMPrefsPath];
    if (![prefs isKindOfClass:[NSDictionary class]]) {
        [self teardown];
        return;
    }
    BOOL enabled = prefs[@"enabled"] ? [prefs[@"enabled"] boolValue] : YES;
    NSString *path = [prefs[@"activeWallpaperPath"] isKindOfClass:[NSString class]] ? prefs[@"activeWallpaperPath"] : @"";
    NSString *type = [prefs[@"activeWallpaperType"] isKindOfClass:[NSString class]] ? prefs[@"activeWallpaperType"] : @"";
    NSString *file = [prefs[@"activeWallpaperFile"] isKindOfClass:[NSString class]] ? prefs[@"activeWallpaperFile"] : @"";

    if (!enabled || ![self needsMetalEngineForPath:path type:type file:file] ||
        ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        [self teardown];
        return;
    }

    int fps = [prefs[@"targetFPS"] intValue];
    if (fps < 15 || fps > 120) fps = 60;
    double renderScale = prefs[@"renderScale"] ? [prefs[@"renderScale"] doubleValue] : 1.0;
    if (renderScale < 0.5 || renderScale > 1.0) renderScale = 1.0;
    NSNumber *muteSetting = prefs[@"muted"] ?: prefs[@"muteAudio"] ?: prefs[@"Muted"];
    BOOL muted = muteSetting ? muteSetting.boolValue : YES;
    float volume = prefs[@"volume"] ? WMVolume([prefs[@"volume"] floatValue]) : 0.20f;
    BOOL silent = muted || volume <= 0;
    NSString *fillStr = [prefs[@"fillMode"] isKindOfClass:[NSString class]] ? prefs[@"fillMode"] : @"cover";
    // WallpaperScalingMode: 1 = STRETCH, 2 = FIT (letterbox), 3 = FILL (full-bleed cover)
    int fillInt = 3; // FILL (cover)
    if ([fillStr isEqualToString:@"contain"]) fillInt = 2; // FIT
    else if ([fillStr isEqualToString:@"stretch"]) fillInt = 1; // STRETCH

    NSString *assetsPath = [prefs[@"sharedAssetsPath"] isKindOfClass:[NSString class]] ? prefs[@"sharedAssetsPath"] : @"";
    if (!assetsPath.length && [[NSFileManager defaultManager] fileExistsAtPath:kWMSharedAssetsDir]) {
        assetsPath = kWMSharedAssetsDir;
    }
    if (force || !self.scene) WMPatchSharedShaderHeaders(assetsPath);
    NSString *cachePath = [prefs[@"shaderCachePath"] isKindOfClass:[NSString class]] ? prefs[@"shaderCachePath"] : kWMShaderCacheDir;
    [[NSFileManager defaultManager] createDirectoryAtPath:cachePath withIntermediateDirectories:YES attributes:nil error:nil];

    NSString *ovPath = [prefs[@"activePropertyOverridesPath"] isKindOfClass:[NSString class]] ? prefs[@"activePropertyOverridesPath"] : @"";
    NSString *ovText = @"";
    if (ovPath.length) {
        NSString *loaded = [NSString stringWithContentsOfFile:ovPath encoding:NSUTF8StringEncoding error:nil];
        if (loaded.length) ovText = loaded;
    }

    CGSize targetSz = CGSizeZero;
    CGFloat targetScale = 2.0;
    [self targetScreenSize:&targetSz scale:&targetScale];
    uint32_t wantPxW = (uint32_t)MAX(1.0, round(targetSz.width * targetScale));
    uint32_t wantPxH = (uint32_t)MAX(1.0, round(targetSz.height * targetScale));

    WMRemoteGeometry geometry = WMRemoteGeometryForDisplay(targetSz, targetScale);
    CGRect remoteFrame = (CGRect){CGPointZero, geometry.bounds};
    BOOL scaleChanged = self.displayScale != targetScale;
    self.displayScale = targetScale;

    NSInteger mode = [prefs[@"effectQuality"] integerValue];
    BOOL tabletBudget=WMTabletBudget(UIDevice.currentDevice.userInterfaceIdiom==UIUserInterfaceIdiomPad,
                                     WMOlderGPU(),(int)mode);
    BOOL balanced=tabletBudget || mode==2 || (mode==0 && targetScale>=3 && WMOlderGPU());
    BOOL reduceEffects=WMReduceEffects((int)mode);
    // Both the exported canvas and source art stay native. Only an explicit
    // renderScale preference can change the internal scene resolution.
    BOOL sameWallpaper = !force && self.reduceEffects==reduceEffects && self.tabletBudget==tabletBudget && self.balanced == balanced && self.scene != NULL && [self.activePath isEqualToString:path];
    if (sameWallpaper) {
        // Dynamically reconfigure Metal surface if iPad rotated (portrait <-> landscape)!
        if (self.metalLayer &&
            (self.metalLayer.drawableSize.width != wantPxW || self.metalLayer.drawableSize.height != wantPxH ||
             scaleChanged || self.metalLayer.contentsScale != geometry.contentsScale ||
             !CGSizeEqualToSize(self.metalLayer.bounds.size, geometry.bounds))) {
            if (owe_scene_wallpaper_begin_surface_reconfigure(self.scene) != 0) {
                [self reloadFromPrefs:YES];
                return;
            }
            self.metalLayer.frame = remoteFrame;
            self.metalLayer.bounds = self.metalLayer.frame;
            self.metalLayer.contentsScale = geometry.contentsScale;
            self.metalLayer.drawableSize = CGSizeMake(wantPxW, wantPxH);
            if (self.lockContext) {
                for (CALayer *output in @[self.remoteContext.layer,self.lockContext.layer]) {
                    output.frame=remoteFrame;
                    output.bounds=remoteFrame;
                    output.contentsScale=geometry.contentsScale;
                }
            }
            [CATransaction flush];
            if (owe_scene_wallpaper_finish_surface_reconfigure(
                self.scene, (__bridge void *)self.metalLayer, wantPxW, wantPxH, 0, 0, (double)targetScale
            ) != 0) {
                [self reloadFromPrefs:YES];
                return;
            }
            [(WMTransitionLayer *)self.metalLayer prepareFrame:path];
            [self writeStateContextId:self.remoteContext.contextId
                                width:(uint32_t)geometry.bounds.width
                               height:(uint32_t)geometry.bounds.height
                                scale:(double)geometry.contentsScale
                                 path:path];
        }
        self.targetFPS=fps;
        [self refreshBudget];
        if (!silent && !self.paused) [self configureAudioSessionMuted:NO];
        owe_scene_wallpaper_set_audio_volume(self.scene, volume);
        owe_scene_wallpaper_set_audio_muted(self.scene, silent);
        if (silent) [self configureAudioSessionMuted:YES];
        owe_scene_wallpaper_set_property_int32(self.scene, owe_property_scaling_mode(), fillInt);
        owe_scene_wallpaper_set_render_scale(self.scene, renderScale);
        self.fillMode = fillInt;
        self.renderScale = renderScale;
        self.muted = muted;
        self.volume = volume;
        if (![self.activeOverridesText isEqualToString:ovText]) {
            self.activeOverridesText = ovText;
            self.weather = WMWeatherSettings(ovText);
            if (self.weather) self.weatherPhase = nil;
            if (ovText.length) {
                owe_scene_wallpaper_set_property_string(self.scene, "project_property_override_json", ovText.UTF8String);
            } else {
                owe_scene_wallpaper_set_property_bool(self.scene, "project_property_reset", true);
            }
        }
        return;
    }

    self.loadStarted=CACurrentMediaTime();
    // A new scene needs a new compositor connection. Reusing the previous
    // context can leave SpringBoard showing the Workshop cover even as the
    // new engine reports presented frames. The same-scene path above keeps
    // its existing connection for rotation, volume and property changes.
    if (self.scene || self.remoteContext || self.metalLayer) {
        [self teardown];
        [CATransaction flush];
    }
    {
        Class ctxCls = objc_getClass("CAContext");
        if (!ctxCls || ![ctxCls respondsToSelector:@selector(remoteContextWithOptions:)]) {
            NSLog(@"[wallpapermachined] CAContext remoteContextWithOptions unavailable");
            return;
        }
        CAContext *ctx = [ctxCls remoteContextWithOptions:@{}];
        if (!ctx || ctx.contextId == 0) {
            NSLog(@"[wallpapermachined] Failed to allocate remote CAContext");
            return;
        }
        CAMetalLayer *ml = [WMTransitionLayer layer];
        id<MTLDevice> mtlDev = MTLCreateSystemDefaultDevice();
        if (mtlDev) {
            ml.device = mtlDev;
            NSLog(@"[wallpapermachined] Acquired Metal GPU: %@", mtlDev.name);
        } else {
            NSLog(@"[wallpapermachined] WARNING: MTLCreateSystemDefaultDevice() returned nil");
        }
        ((WMTransitionLayer *)ml).wmPaceOutput=WMOlderGPU();
        if (balanced && WMOlderGPU()) {
            __weak WMSceneDaemonController *weakController=self;
            ((WMTransitionLayer *)ml).pressureCheck=^(WMTransitionLayer *layer) {
                WMSceneDaemonController *controller=weakController;
                if (controller.metalLayer==layer) [controller refreshBudget];
            };
        }
        if (tabletBudget) ml.maximumDrawableCount=2;
        ml.pixelFormat = MTLPixelFormatBGRA8Unorm;
        ml.frame = remoteFrame;
        ml.bounds = ml.frame;
        ml.contentsScale = geometry.contentsScale;
        ml.drawableSize = CGSizeMake(wantPxW, wantPxH);
        ml.framebufferOnly = NO;
        ml.opaque = YES;
        // Both phones and tablets can strand a host on the last composited
        // frame when taken out of a secure window. Keep both endpoints
        // stable. Only one scene, GPU render pass and audio mixer run.
        if ((uint64_t)wantPxW * wantPxH <= 9000000) {
            CAContext *second=WMLockContext(ctxCls);
            if (second.contextId && second.contextId!=ctx.contextId) {
                WMTransitionLayer *source=(WMTransitionLayer *)ml;
                source.homeOutput=[CALayer layer];
                source.lockOutput=[CALayer layer];
                for (CALayer *output in @[source.homeOutput,source.lockOutput]) {
                    output.frame=remoteFrame;
                    output.bounds=remoteFrame;
                    output.contentsScale=ml.contentsScale;
                    output.opaque=YES;
                }
                self.lockContext=second;
                second.layer=source.lockOutput;
                ctx.layer=source.homeOutput;
            }
        }
        if (!self.lockContext) ctx.layer=ml;
        NSLog(@"[WM display] owner=%d home=%08x lock=%08x",self.displayOwner,ctx.contextId,self.lockContext.contextId);
        [CATransaction flush];
        self.remoteContext = ctx;
        self.metalLayer = ml;
    }

    owe_scene_wallpaper *handle = NULL;
    if (owe_scene_wallpaper_new(&handle) != 0 || handle == NULL) {
        NSLog(@"[wallpapermachined] owe_scene_wallpaper_new failed");
        return;
    }
    if (owe_scene_wallpaper_init(handle) != 0) {
        owe_scene_wallpaper_delete(handle);
        NSLog(@"[wallpapermachined] owe_scene_wallpaper_init failed");
        return;
    }

    uint32_t pxW = (uint32_t)MAX(1.0, round(self.metalLayer.drawableSize.width));
    uint32_t pxH = (uint32_t)MAX(1.0, round(self.metalLayer.drawableSize.height));
    double scale = (double)geometry.contentsScale;

    // Rasterize 2D scenes at full DISPLAY Retina resolution (NOT low-res CANVAS default!)
    self.tabletBudget=tabletBudget;
    self.balanced = balanced;
    self.reduceEffects=reduceEffects;
    owe_ios_set_balanced(reduceEffects);
    owe_ios_compact_art(false);
    owe_set_scene_resolution(OWE_SCENE_RESOLUTION_DISPLAY);
    owe_set_scene_display_framing_enabled(true);

    if (owe_scene_wallpaper_init_metal(handle, (__bridge void *)self.metalLayer, pxW, pxH, 0, 0, (double)targetScale) != 0) {
        owe_scene_wallpaper_delete(handle);
        NSLog(@"[wallpapermachined] owe_scene_wallpaper_init_metal failed");
        return;
    }

    [self configureAudioSessionMuted:silent || self.paused];
    owe_scene_quality qual;
    qual.msaa = 2;
    qual.shadows = OWE_QUALITY_HIGH;
    qual.volumetrics = OWE_QUALITY_MEDIUM;
    qual.reflection = true;
    qual.post_processing = OWE_POST_PROCESSING_ENABLED;
    owe_scene_wallpaper_set_quality(handle, &qual);
    owe_scene_wallpaper_set_property_int32(handle, owe_property_scaling_mode(), fillInt);
    owe_scene_wallpaper_set_render_scale(handle, renderScale);

    // Enable interactive mouse parallax & cursor physics for Wallpaper Engine scenes!
    owe_user_options uopts;
    memset(&uopts, 0, sizeof(uopts));
    uopts.color_enabled = false;
    uopts.brightness = 50.0f;
    uopts.contrast = 50.0f;
    uopts.saturation = 50.0f;
    uopts.hue = 50.0f;
    uopts.lut = NULL;
    uopts.lut_strength = 100.0f;
    uopts.flip_horizontal = false;
    uopts.mouse_parallax = true;
    uopts.playback_rate = 100.0f;
    owe_scene_wallpaper_set_user_options(handle, &uopts);

    // CRITICAL: ResolveSceneSourcePaths expects `<folder>/project.json` (NOT bare folder path)!
    NSString *sceneSource = [self resolvedSceneSourcePathForFolder:path file:file];
    self.lastPointerActivity = 0;
    int thermal=(int)NSProcessInfo.processInfo.thermalState;
    self.appliedFPS = tabletBudget ? WMTabletFPS(fps,wmSaverFPS,thermal,false)
                                   : WMSceneFPS(fps,wmSaverFPS,balanced,thermal,false);
    if (self.tabletBudget) self.appliedFPS=MIN(self.appliedFPS,12);
    int rc = owe_scene_wallpaper_apply_config(
        handle,
        sceneSource.UTF8String,
        assetsPath.UTF8String,
        cachePath.UTF8String,
        (uint32_t)self.appliedFPS,
        self.paused ? true : false,
        volume,
        silent,
        false,
        ovText.length ? ovText.UTF8String : NULL
    );
    if (rc != 0) {
        NSLog(@"[wallpapermachined] apply_config rc=%d for %@", rc, sceneSource);
    }
    owe_scene_wallpaper_set_property_int32(handle, owe_property_scaling_mode(), fillInt);
    owe_scene_wallpaper_set_audio_volume(handle, volume);
    owe_scene_wallpaper_set_audio_muted(handle, silent);

    self.scene = handle;
    self.weather = WMWeatherSettings(ovText);
    self.weatherPhase = nil;
    self.activePath = path;
    self.activeOverridesText = ovText;
    self.targetFPS = fps;
    self.renderScale = renderScale;
    self.fillMode = fillInt;
    self.muted = muted;
    self.volume = volume;

    [self writeStateContextId:self.remoteContext.contextId
                        width:(uint32_t)self.metalLayer.bounds.size.width
                       height:(uint32_t)self.metalLayer.bounds.size.height
                        scale:scale
                         path:path];
    self.frameCheckGeneration++;
    [self checkFirstFrame:0 generation:self.frameCheckGeneration];
    NSLog(@"[wallpapermachined] Rendering %@ on CAContext id=%u (%ux%u @%.1fx)",
          path.lastPathComponent, self.remoteContext.contextId, pxW, pxH, scale);
}

@end

static WMSceneDaemonController *gController = nil;

static void handleSignal(int sig) {
    (void)sig;
    dispatch_async(dispatch_get_main_queue(), ^{
        [gController teardown];
        exit(0);
    });
}

int main(int argc, char *argv[]) {
    (void)argc; (void)argv;
    @autoreleasepool {
        unsetenv("CA_ASSERT_MAIN_THREAD_TRANSACTIONS");
        // Existing launch budget. Actual GPU allocation must stay well below it.
        typedef int (*memctl_fn)(uint32_t command, int32_t pid, uint32_t flags, void *buffer, size_t buffersize);
        memctl_fn memctl = (memctl_fn)dlsym(RTLD_DEFAULT, "memorystatus_control");
        if (memctl) {
            // MEMORYSTATUS_CMD_SET_JETSAM_TASK_LIMIT = 6, MEMORYSTATUS_CMD_SET_JETSAM_HIGH_WATER_MARK = 5
            int rc1 = memctl(6, getpid(), 768, NULL, 0);
            int rc2 = memctl(5, getpid(), 768, NULL, 0);
            NSLog(@"[wallpapermachined] Jetsam limit raised to 768 MB (rc=%d, hwm=%d)", rc1, rc2);
        }

        signal(SIGTERM, handleSignal);
        signal(SIGINT, handleSignal);

        gController = [[WMSceneDaemonController alloc] init];

        // Rotate only the render-server endpoint. Keep the live scene,
        // shader cache, playback time and touch state intact.
        // On older iPads, package installation starts this daemon before
        // SpringBoard restarts. Avoid loading a scene into the outgoing
        // display server. The first metrics report comes from a real canvas.
        // postinst runs before the launcher reload. The old five-second
        // timeout could bind both outputs to the outgoing session. Give an
        // actual installation time to receive a new display-owner report.
        NSDictionary *ld=[NSFileManager.defaultManager attributesOfItemAtPath:
            @"/var/jb/Library/LaunchDaemons/com.tony.wallpapermachined.plist" error:nil];
        double installed=[ld.fileModificationDate timeIntervalSince1970];
        double sinceInstall=NSDate.date.timeIntervalSince1970-installed;
        NSDictionary *window=[NSDictionary dictionaryWithContentsOfFile:kWMScreenMetrics];
        BOOL installing=WMOlderGPU() && sinceInstall>=0 && sinceInstall<35 &&
            [window[@"published"] doubleValue]<installed;
        gController.waitingForDisplay=WMOlderGPU();
        NSDictionary *previous=[NSDictionary dictionaryWithContentsOfFile:kWMStatePath];
        double age=NSDate.date.timeIntervalSince1970-[previous[@"updatedAt"] doubleValue];
        if (previous[@"loadUptime"] && [previous[@"loadUptime"] doubleValue]<20 &&
            age>=0 && age<22 && [previous[@"contextId"] unsignedIntValue]) {
            gController.shortExits=1+MAX(0,MIN([previous[@"shortExits"] intValue],3));
            int delay=WMRetryDelay(gController.shortExits);
            if (delay) {
                NSLog(@"[WM load] short exits=%d retry in %ds or on display transition",gController.shortExits,delay);
                gController.retryAfter=CACurrentMediaTime()+delay;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)delay*NSEC_PER_SEC),dispatch_get_main_queue(),^{
                    if (gController.retryAfter && !gController.scene) [gController reloadFromPrefs:NO];
                });
            }
        }
        int lockToken=-1;
        notify_register_dispatch("com.apple.springboard.lockstate",&lockToken,dispatch_get_main_queue(),^(int token){
            if (!gController.retryAfter) return;
            uint64_t locked=1;
            if (notify_get_state(token,&locked)!=NOTIFY_STATUS_OK || locked) return;
            gController.retryAfter=0;
            if (!gController.scene) [gController reloadFromPrefs:NO];
        });
        int displayToken=-1;
        notify_register_dispatch("com.tony.wallpapermachine/display.rebind",&displayToken,dispatch_get_main_queue(),^(int t){
            (void)t;
            WMSceneDaemonController *c=gController;
            if (c.lockContext || c.displayOff || !c.scene || !c.remoteContext || !c.metalLayer) return;
            static CFTimeInterval last;
            CFTimeInterval now=CACurrentMediaTime();
            if (now-last<0.25) return;
            last=now;
            CAContext *old=c.remoteContext;
            Class cls=objc_getClass("CAContext");
            CAContext *next=[cls remoteContextWithOptions:@{}];
            if (!next.contextId || next.contextId==old.contextId) return;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            old.layer=nil;
            next.layer=c.metalLayer;
            c.remoteContext=next;
            [CATransaction commit];
            [CATransaction flush];
            c.displayRebinds++;
            NSLog(@"[WM output] context=%u previous=%u", next.contextId,old.contextId);
            [c writeStateContextId:next.contextId width:(uint32_t)c.metalLayer.bounds.size.width
                 height:(uint32_t)c.metalLayer.bounds.size.height scale:c.metalLayer.contentsScale path:c.activePath];
            [old invalidate];
        });
        int saverToken=-1;
        notify_register_dispatch("com.tony.wallpapermachine/saver.fps",&saverToken,dispatch_get_main_queue(),^(int t){
            uint64_t state=0;
            if (notify_get_state(t,&state)!=NOTIFY_STATUS_OK) return;
            wmSaverFPS=(state==6 || state==15 || state==30) ? (int)state : 0;
            [gController refreshBudget];
        });
        int tMetrics = -1;
        notify_register_dispatch(kNotifMetrics, &tMetrics, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            if (gController.waitingForDisplay && !gController.observedDisplay) {
                gController.observedDisplay=YES;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(installing ? 2400 : 650)*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
                    if (!gController.waitingForDisplay) return;
                    gController.waitingForDisplay=NO;
                    [gController reloadFromPrefs:NO];
                });
            } else if (gController.scene) [gController reloadFromPrefs:NO];
        });
        int tPrefs = -1, tReload = -1, tPause = -1, tResume = -1;
        notify_register_dispatch(kNotifPrefsChanged, &tPrefs, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            [gController reloadFromPrefs:NO];
        });
        notify_register_dispatch(kNotifSceneReload, &tReload, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            [gController reloadFromPrefs:YES];
        });
        notify_register_dispatch(kNotifPause, &tPause, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            gController.policyPaused = YES;
            [gController setScenePaused:YES];
        });
        notify_register_dispatch(kNotifResume, &tResume, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            gController.policyPaused = NO;
            [gController setScenePaused:gController.displayOff];
        });

        // Stop GPU submission on blank even when SpringBoard is between
        // windows. A wake must not cancel a game or full-screen pause.
        int screenToken = -1;
        uint32_t monitor = notify_register_dispatch("com.apple.iokit.hid.displayStatus",
            &screenToken,dispatch_get_main_queue(),^(int token){
                uint64_t status=0;
                if (notify_get_state(token,&status)!=NOTIFY_STATUS_OK || status>1) return;
                gController.displayOff = status==0;
                [gController setScenePaused:gController.displayOff || gController.policyPaused];
                if (!gController.displayOff && gController.retryAfter) {
                    gController.retryAfter=0;
                    gController.deferredLoad=YES;
                }
                if (!gController.displayOff && gController.deferredLoad) {
                    gController.deferredLoad=NO;
                    BOOL force=gController.deferredForce;
                    gController.deferredForce=NO;
                    [gController reloadFromPrefs:force];
                }
            });
        uint64_t status=1;
        if (monitor==NOTIFY_STATUS_OK && notify_get_state(screenToken,&status)==NOTIFY_STATUS_OK && status==0) {
            gController.displayOff=YES;
            [gController setScenePaused:YES];
        }

        // Metrics or a wake can initialize the scene before this timer fires.
        int startupDelay=installing ? 35 : gController.waitingForDisplay ? 5 : 1;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, startupDelay * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (gController.scene || (gController.observedDisplay && gController.waitingForDisplay)) return;
            gController.waitingForDisplay=NO;
            if (!gController.scene) [gController reloadFromPrefs:NO];
        });

        [[NSRunLoop mainRunLoop] run];
    }
    return 0;
}
