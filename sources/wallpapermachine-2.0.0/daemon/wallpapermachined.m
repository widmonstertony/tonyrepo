// wallpapermachined: Out-of-process arm64 Metal Scene & WebM renderer daemon for iPadOS 16-17.
// Links libWallpaperMachineEngine.dylib (wescene-renderer + Rust naga GLSL->MSL + VideoToolbox),
// renders into a remote CAContext-hosted CAMetalLayer, and publishes contextId for SpringBoard's
// CALayerHost so BOTH M2 (arm64e SpringBoard) and A10X (arm64 SpringBoard) display real live
// Steam Workshop Metal scenes with complete crash isolation (zero SafeMode risk).

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <QuartzCore/CAMetalLayer.h>
#import <dlfcn.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <signal.h>
#import <sys/socket.h>
#import <sys/stat.h>
#import <sys/un.h>
#import <unistd.h>
#include "SceneWallpaperBindings.h"

static const char *kWMCursorSockPath = "/tmp/wm_cursor.sock";

typedef struct __attribute__((packed)) {
    float nx;        // normalized [0..1] X
    float ny;        // normalized [0..1] Y
    int32_t action;  // 0 = move, 1 = down, 2 = up
} WMCursorPacket;

static NSString *const kWMPrefsPath       = @"/var/mobile/Library/Preferences/com.tony.wallpapermachine.plist";
static NSString *const kWMStatePath       = @"/tmp/wallpapermachined.state.plist";
static NSString *const kWMScreenMetrics   = @"/tmp/wm_screen_metrics.plist";
static NSString *const kWMLibraryDir      = @"/var/mobile/Media/WallpaperMachine";
static NSString *const kWMPlaylistsPath   = @"/var/mobile/Media/WallpaperMachine/_playlists.json";
static NSString *const kWMSharedAssetsDir = @"/var/mobile/Media/WallpaperMachine/_shared_assets/assets";
static NSString *const kWMShaderCacheDir  = @"/var/mobile/Media/WallpaperMachine/_shader_cache";

static const char *kNotifPrefsChanged = "com.tony.wallpapermachine/preferences.changed";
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

@interface WMSceneDaemonController : NSObject
@property (nonatomic, strong) CAContext *remoteContext;
@property (nonatomic, strong) CAMetalLayer *metalLayer;
@property (nonatomic, assign) owe_scene_wallpaper *scene;
@property (nonatomic, copy) NSString *activePath;
@property (nonatomic, copy) NSString *activeOverridesPath;
@property (nonatomic, copy) NSString *activeOverridesText;
@property (nonatomic, assign) BOOL paused;
@property (nonatomic, assign) int targetFPS;
@property (nonatomic, assign) double renderScale;
@property (nonatomic, assign) int fillMode;
@property (nonatomic, assign) BOOL muted;
@property (nonatomic, assign) float volume;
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
        _volume = 0.65f;
        _cursorSockFD = -1;
        _lastPlaylistRotateAt = [[NSDate date] timeIntervalSince1970];
        [self startPlaylistTimer];
        [self startCursorListener];
        [self startHealthTimer];
    }
    return self;
}

- (void)startHealthTimer {
    __weak typeof(self) weakSelf = self;
    self.healthTimer = [NSTimer scheduledTimerWithTimeInterval:3.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        WMSceneDaemonController *s = weakSelf;
        if (!s || !s.scene || !s.remoteContext || !s.metalLayer) return;
        [s writeStateContextId:s.remoteContext.contextId
                         width:(uint32_t)s.metalLayer.bounds.size.width
                        height:(uint32_t)s.metalLayer.bounds.size.height
                         scale:(double)s.metalLayer.contentsScale
                          path:s.activePath
                       notify:NO];
    }];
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
            if (!strongSelf.scene || strongSelf.paused) continue;
            double x = fmax(0.0, fmin(1.0, (double)pkt.nx));
            double y = fmax(0.0, fmin(1.0, (double)pkt.ny));
            if (pkt.action == 1) {
                owe_scene_wallpaper_mouse_enter(strongSelf.scene, true);
                owe_scene_wallpaper_mouse_input(strongSelf.scene, x, y);
                owe_scene_wallpaper_mouse_button(strongSelf.scene, 0, true);
                hasMove = NO;
            } else if (pkt.action == 2) {
                owe_scene_wallpaper_mouse_input(strongSelf.scene, x, y);
                owe_scene_wallpaper_mouse_button(strongSelf.scene, 0, false);
                hasMove = NO;
            } else {
                lastMove = pkt;
                hasMove = YES;
            }
        }
        if (hasMove && strongSelf.scene && !strongSelf.paused) {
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
    NSDictionary *state = @{
        @"contextId": @(ctxId),
        @"width": @(w),
        @"height": @(h),
        @"scale": @(scale),
        @"wallpaperPath": path ?: @"",
        @"pid": @(getpid()),
        @"framesCompleted": @(health.frames_completed),
        @"framesPresented": @(health.frames_presented),
        @"failedFrames": @(health.failed_frames),
        @"stopReason": @(health.stop_reason),
        @"muted": @(self.muted),
        @"volume": @(self.volume),
        @"updatedAt": @([[NSDate date] timeIntervalSince1970]),
    };
    [state writeToFile:kWMStatePath atomically:YES];
    if (shouldNotify) notify_post(kNotifContextReady);
}

- (void)writeStateContextId:(uint32_t)ctxId width:(uint32_t)w height:(uint32_t)h scale:(double)scale path:(NSString *)path {
    [self writeStateContextId:ctxId width:w height:h scale:scale path:path notify:YES];
}

- (void)teardown {
    if (self.scene) {
        owe_scene_wallpaper_delete(self.scene);
        self.scene = NULL;
    }
    if (self.remoteContext) {
        self.remoteContext.layer = nil;
        [self.remoteContext invalidate];
        self.remoteContext = nil;
    }
    self.metalLayer = nil;
    self.activePath = nil;
    self.activeOverridesText = nil;
    [self writeStateContextId:0 width:0 height:0 scale:1.0 path:@""];
}

- (void)setScenePaused:(BOOL)paused {
    self.paused = paused;
    if (self.scene) {
        owe_scene_wallpaper_set_paused(self.scene, paused ? true : false);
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
    @try {
        AVAudioSession *sess = [AVAudioSession sharedInstance];
        AVAudioSessionCategory cat = muted ? AVAudioSessionCategoryAmbient : AVAudioSessionCategoryPlayback;
        [sess setCategory:cat withOptions:AVAudioSessionCategoryOptionMixWithOthers error:nil];
        [sess setActive:!muted withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
    } @catch (NSException *e) { (void)e; }
}

- (void)targetScreenSize:(CGSize *)outSize scale:(CGFloat *)outScale {
    CGSize sz = CGSizeZero;
    CGFloat sc = 2.0;
    NSDictionary *m = [NSDictionary dictionaryWithContentsOfFile:kWMScreenMetrics];
    if ([m isKindOfClass:[NSDictionary class]]) {
        double mw = [m[@"width"] doubleValue];
        double mh = [m[@"height"] doubleValue];
        double ms = [m[@"scale"] doubleValue];
        if (mw >= 320.0 && mh >= 320.0) {
            sz = CGSizeMake(mw, mh);
            if (ms >= 1.0 && ms <= 4.0) sc = ms;
        }
    }
    if (sz.width < 320.0 || sz.height < 320.0) {
        CGRect bounds = [UIScreen mainScreen].bounds;
        sc = [UIScreen mainScreen].scale;
        if (sc < 1.0) sc = 2.0;
        // Default to landscape on iPad if SpringBoard hasn't written metrics yet
        CGFloat w = MAX(bounds.size.width, bounds.size.height);
        CGFloat h = MIN(bounds.size.width, bounds.size.height);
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

- (void)reloadFromPrefs:(BOOL)force {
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
    BOOL muted = prefs[@"muted"] ? [prefs[@"muted"] boolValue] : YES;
    float volume = prefs[@"volume"] ? [prefs[@"volume"] floatValue] : 0.65f;
    if (!muted && volume < 0.05f) volume = 0.65f;
    if (volume < 0.0f) volume = 0.0f;
    if (volume > 1.0f) volume = 1.0f;
    NSString *fillStr = [prefs[@"fillMode"] isKindOfClass:[NSString class]] ? prefs[@"fillMode"] : @"cover";
    int fillInt = 2; // cover
    if ([fillStr isEqualToString:@"contain"]) fillInt = 1;
    else if ([fillStr isEqualToString:@"stretch"]) fillInt = 0;

    NSString *assetsPath = [prefs[@"sharedAssetsPath"] isKindOfClass:[NSString class]] ? prefs[@"sharedAssetsPath"] : @"";
    if (!assetsPath.length && [[NSFileManager defaultManager] fileExistsAtPath:kWMSharedAssetsDir]) {
        assetsPath = kWMSharedAssetsDir;
    }
    NSString *cachePath = [prefs[@"shaderCachePath"] isKindOfClass:[NSString class]] ? prefs[@"shaderCachePath"] : kWMShaderCacheDir;
    [[NSFileManager defaultManager] createDirectoryAtPath:cachePath withIntermediateDirectories:YES attributes:nil error:nil];

    NSString *ovPath = [prefs[@"activePropertyOverridesPath"] isKindOfClass:[NSString class]] ? prefs[@"activePropertyOverridesPath"] : @"";
    NSString *ovText = @"";
    if (ovPath.length) {
        NSString *loaded = [NSString stringWithContentsOfFile:ovPath encoding:NSUTF8StringEncoding error:nil];
        if (loaded.length) ovText = loaded;
    }

    [self configureAudioSessionMuted:muted];

    CGSize targetSz = CGSizeZero;
    CGFloat targetScale = 2.0;
    [self targetScreenSize:&targetSz scale:&targetScale];
    uint32_t wantPxW = (uint32_t)MAX(1.0, round(targetSz.width * targetScale));
    uint32_t wantPxH = (uint32_t)MAX(1.0, round(targetSz.height * targetScale));

    BOOL sameWallpaper = !force && self.scene != NULL && [self.activePath isEqualToString:path];
    if (sameWallpaper) {
        // Dynamically reconfigure Metal surface if iPad rotated (portrait <-> landscape)!
        if (self.metalLayer &&
            (fabs(self.metalLayer.bounds.size.width - targetSz.width) > 2.0 ||
             fabs(self.metalLayer.bounds.size.height - targetSz.height) > 2.0)) {
            uint32_t renW = (uint32_t)MAX(64.0, round((double)wantPxW * renderScale));
            uint32_t renH = (uint32_t)MAX(64.0, round((double)wantPxH * renderScale));
            owe_scene_wallpaper_begin_surface_reconfigure(self.scene);
            self.metalLayer.frame = CGRectMake(0, 0, targetSz.width, targetSz.height);
            self.metalLayer.bounds = self.metalLayer.frame;
            self.metalLayer.contentsScale = targetScale;
            self.metalLayer.drawableSize = CGSizeMake(wantPxW, wantPxH);
            owe_scene_wallpaper_finish_surface_reconfigure(
                self.scene, (__bridge void *)self.metalLayer, wantPxW, wantPxH, renW, renH, (double)targetScale
            );
            [self writeStateContextId:self.remoteContext.contextId
                                width:(uint32_t)targetSz.width
                               height:(uint32_t)targetSz.height
                                scale:(double)targetScale
                                 path:path];
        }
        owe_scene_wallpaper_set_target_fps(self.scene, (uint32_t)fps);
        owe_scene_wallpaper_set_audio_muted(self.scene, muted ? true : false);
        owe_scene_wallpaper_set_audio_volume(self.scene, volume);
        owe_scene_wallpaper_set_property_int32(self.scene, "fillmode", fillInt);
        owe_scene_wallpaper_set_render_scale(self.scene, renderScale);
        self.muted = muted;
        self.volume = volume;
        if (![self.activeOverridesText isEqualToString:ovText]) {
            self.activeOverridesText = ovText;
            if (ovText.length) {
                owe_scene_wallpaper_set_property_string(self.scene, "project_property_override_json", ovText.UTF8String);
            } else {
                owe_scene_wallpaper_set_property_bool(self.scene, "project_property_reset", true);
            }
        }
        return;
    }

    // Create or reuse remote CAContext + CAMetalLayer sized to exact native orientation pixels!
    // CRITICAL: Must use non-secure remoteContextWithOptions:@{} so CALayerHost inside normal
    // SpringBoard Home Screen & Stage Manager layers can composite the live Metal frames!
    if (!self.remoteContext || !self.metalLayer) {
        Class ctxCls = objc_getClass("CAContext");
        if (!ctxCls || ![ctxCls respondsToSelector:@selector(remoteContextWithOptions:)]) {
            NSLog(@"[wallpapermachined] CAContext remoteContextWithOptions unavailable");
            return;
        }
        CAContext *ctx = [ctxCls remoteContextWithOptions:@{}];
        if (!ctx || ctx.contextId == 0) {
            ctx = [ctxCls remoteContextWithOptions:@{@"secure": @NO}];
        }
        if (!ctx || ctx.contextId == 0) {
            NSLog(@"[wallpapermachined] Failed to allocate remote CAContext");
            return;
        }
        CAMetalLayer *ml = [CAMetalLayer layer];
        id<MTLDevice> mtlDev = MTLCreateSystemDefaultDevice();
        if (mtlDev) {
            ml.device = mtlDev;
            NSLog(@"[wallpapermachined] Acquired Metal GPU: %@", mtlDev.name);
        } else {
            NSLog(@"[wallpapermachined] WARNING: MTLCreateSystemDefaultDevice() returned nil");
        }
        ml.pixelFormat = MTLPixelFormatBGRA8Unorm;
        ml.frame = CGRectMake(0, 0, targetSz.width, targetSz.height);
        ml.bounds = ml.frame;
        ml.contentsScale = targetScale;
        ml.drawableSize = CGSizeMake(wantPxW, wantPxH);
        ml.framebufferOnly = NO;
        ml.opaque = YES;
        ctx.layer = ml;
        self.remoteContext = ctx;
        self.metalLayer = ml;
    } else {
        self.metalLayer.frame = CGRectMake(0, 0, targetSz.width, targetSz.height);
        self.metalLayer.bounds = self.metalLayer.frame;
        self.metalLayer.contentsScale = targetScale;
        self.metalLayer.drawableSize = CGSizeMake(wantPxW, wantPxH);
    }

    if (self.scene) {
        owe_scene_wallpaper_delete(self.scene);
        self.scene = NULL;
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
    double scale = (double)self.metalLayer.contentsScale;

    // Rasterize 2D scenes at full DISPLAY Retina resolution (NOT low-res CANVAS default!)
    owe_set_scene_resolution(OWE_SCENE_RESOLUTION_DISPLAY);

    if (owe_scene_wallpaper_init_metal(handle, (__bridge void *)self.metalLayer, pxW, pxH, 0, 0, scale) != 0) {
        owe_scene_wallpaper_delete(handle);
        NSLog(@"[wallpapermachined] owe_scene_wallpaper_init_metal failed");
        return;
    }

    owe_scene_quality qual;
    qual.msaa = 2;
    qual.shadows = OWE_QUALITY_HIGH;
    qual.volumetrics = OWE_QUALITY_MEDIUM;
    qual.reflection = true;
    qual.post_processing = OWE_POST_PROCESSING_ENABLED;
    owe_scene_wallpaper_set_quality(handle, &qual);
    owe_scene_wallpaper_set_property_int32(handle, "fillmode", fillInt);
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
    int rc = owe_scene_wallpaper_apply_config(
        handle,
        sceneSource.UTF8String,
        assetsPath.UTF8String,
        cachePath.UTF8String,
        (uint32_t)fps,
        self.paused ? true : false,
        volume,
        muted ? true : false,
        false,
        ovText.length ? ovText.UTF8String : NULL
    );
    if (rc != 0) {
        NSLog(@"[wallpapermachined] apply_config rc=%d for %@", rc, sceneSource);
    }
    owe_scene_wallpaper_set_audio_muted(handle, muted ? true : false);
    owe_scene_wallpaper_set_audio_volume(handle, volume);

    self.scene = handle;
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
        // Raise iOS Jetsam memory limit to 768 MB so high-res 2732x2048 Metal Scene wallpapers never get jetsam-killed!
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
            [gController setScenePaused:YES];
        });
        notify_register_dispatch(kNotifResume, &tResume, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            [gController setScenePaused:NO];
        });

        // Initial load shortly after daemon start
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [gController reloadFromPrefs:YES];
        });

        [[NSRunLoop mainRunLoop] run];
    }
    return 0;
}
