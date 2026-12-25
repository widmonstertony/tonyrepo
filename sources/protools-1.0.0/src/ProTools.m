// ProTools.dylib: iPadOS 26/27 Pro Tools Backport (Background Tasks, Per-App ProMotion,
// Audio Input Picker Lock, and iPadOS 27 Snappy Transitions).
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <sys/stat.h>
#import "ProToolsPolicy.h"
#import "Release.h"

static PTConfig PTState;
static NSString *PTBundleID = @"";
static UIBackgroundTaskIdentifier PTBgTaskID = 0;
static NSTimer *PTBgRenewTimer = nil;

static void (*orig_setPreferredFrameRateRange)(id, SEL, CAFrameRateRange) = NULL;
static BOOL (*orig_setActiveOptions)(id, SEL, BOOL, AVAudioSessionSetActiveOptions, NSError **) = NULL;
static BOOL (*orig_setCategoryModeOptions)(id, SEL, AVAudioSessionCategory, AVAudioSessionMode, AVAudioSessionCategoryOptions, NSError **) = NULL;

static NSDictionary *PTLoadDiskPrefs(void) {
    struct stat stStd, stJb;
    BOOL hasStd = (stat(PT_PREFS_PATH, &stStd) == 0);
    BOOL hasJb  = (stat(PT_PREFS_JB_PATH, &stJb) == 0);
    const char *p = NULL;
    if (hasStd && hasJb) p = (stJb.st_mtime > stStd.st_mtime) ? PT_PREFS_JB_PATH : PT_PREFS_PATH;
    else if (hasStd) p = PT_PREFS_PATH;
    else if (hasJb) p = PT_PREFS_JB_PATH;
    if (!p) return nil;
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:@(p)];
    return [d isKindOfClass:[NSDictionary class]] ? d : nil;
}

static void PTReloadConfig(void) {
    PTConfig cfg = PTDefaultConfig();
    CFPreferencesAppSynchronize(PT_DOMAIN);
    NSDictionary *disk = PTLoadDiskPrefs();
    id (^getVal)(NSString *) = ^id(NSString *k) {
        if (disk && disk[k]) return disk[k];
        CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)k, PT_DOMAIN);
        return v ? (__bridge_transfer id)v : nil;
    };
    id v = nil;
    if ((v = getVal(@"Enabled")) && [v respondsToSelector:@selector(boolValue)]) cfg.enabled = [v boolValue];
    if ((v = getVal(@"BgKeepAlive")) && [v respondsToSelector:@selector(boolValue)]) cfg.bg_keepalive = [v boolValue];
    if ((v = getVal(@"FPSMode")) && [v respondsToSelector:@selector(intValue)]) cfg.fps_mode = (PTFrameRateMode)[v intValue];
    if ((v = getVal(@"VideoApps60Hz")) && [v respondsToSelector:@selector(boolValue)]) cfg.video_apps_60hz = [v boolValue];
    if ((v = getVal(@"MicMode")) && [v respondsToSelector:@selector(intValue)]) cfg.mic_mode = (PTAudioInputMode)[v intValue];
    if ((v = getVal(@"AnimSpeed")) && [v respondsToSelector:@selector(doubleValue)]) cfg.anim_speed = [v doubleValue];
    PTState = PTNormalizeConfig(cfg);
}

// --- 1. Per-App ProMotion Refresh Rate ---
static void hook_setPreferredFrameRateRange(id selfObj, SEL _cmd, CAFrameRateRange range) {
    PTFrameRateMode eff = PTResolveEffectiveFPS(PTState, PTBundleID.UTF8String);
    if (eff == PT_FPS_60) {
        range = CAFrameRateRangeMake(30.0f, 60.0f, 60.0f);
    } else if (eff == PT_FPS_120) {
        range = CAFrameRateRangeMake(80.0f, 120.0f, 120.0f);
    }
    if (orig_setPreferredFrameRateRange) {
        orig_setPreferredFrameRateRange(selfObj, _cmd, range);
    }
}

// --- 2. iPadOS 26/27 Audio Input Picker Lock ---
static void PTApplyPreferredMic(AVAudioSession *session) {
    if (!PTState.enabled || PTState.mic_mode == PT_MIC_AUTO || !session) return;
    @try {
        NSArray<AVAudioSessionPortDescription *> *inputs = session.availableInputs;
        if (!inputs.count) return;
        AVAudioSessionPort targetPort = nil;
        if (PTState.mic_mode == PT_MIC_BUILTIN) targetPort = AVAudioSessionPortBuiltInMic;
        else if (PTState.mic_mode == PT_MIC_USB) targetPort = AVAudioSessionPortUSBAudio;

        AVAudioSessionPortDescription *chosen = nil;
        for (AVAudioSessionPortDescription *desc in inputs) {
            if (targetPort && [desc.portType isEqualToString:targetPort]) {
                chosen = desc;
                break;
            }
            if (PTState.mic_mode == PT_MIC_HEADSET &&
                ([desc.portType isEqualToString:AVAudioSessionPortBluetoothHFP] ||
                 [desc.portType isEqualToString:AVAudioSessionPortHeadsetMic])) {
                chosen = desc;
                break;
            }
        }
        if (chosen) {
            NSError *err = nil;
            [session setPreferredInput:chosen error:&err];
        }
    } @catch (NSException *e) { (void)e; }
}

static BOOL hook_setActiveOptions(id selfObj, SEL _cmd, BOOL active, AVAudioSessionSetActiveOptions opts, NSError **err) {
    BOOL ok = orig_setActiveOptions ? orig_setActiveOptions(selfObj, _cmd, active, opts, err) : YES;
    if (active) PTApplyPreferredMic((AVAudioSession *)selfObj);
    return ok;
}

static BOOL hook_setCategoryModeOptions(id selfObj, SEL _cmd, AVAudioSessionCategory cat,
                                        AVAudioSessionMode mode, AVAudioSessionCategoryOptions opts, NSError **err) {
    BOOL ok = orig_setCategoryModeOptions ? orig_setCategoryModeOptions(selfObj, _cmd, cat, mode, opts, err) : YES;
    PTApplyPreferredMic((AVAudioSession *)selfObj);
    return ok;
}

// --- 3. iPadOS 27 Snappy Window/UI Transition Speed ---
static void PTApplyAnimSpeed(void) {
    double spd = PTResolveAnimSpeed(PTState, PTBundleID.UTF8String);
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
            if (![s isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)s).windows) {
                w.layer.speed = (float)spd;
            }
        }
    });
}

// --- 4. iPadOS 26/27 Background Tasks Keep-Alive (for allowlisted downloader/file/terminal apps) ---
static void PTBeginOrRenewBgTask(void) {
    if (!PTState.enabled || !PTState.bg_keepalive) return;
    if (!PTIsBackgroundTaskCandidate(PTBundleID.UTF8String)) return;

    UIDevice *dev = [UIDevice currentDevice];
    dev.batteryMonitoringEnabled = YES;
    if (dev.batteryLevel >= 0.0f && dev.batteryLevel <= 0.15f &&
        dev.batteryState == UIDeviceBatteryStateUnplugged) {
        return; // Safety floor: never drain a low unplugged battery in background
    }

    UIApplication *app = [UIApplication sharedApplication];
    UIBackgroundTaskIdentifier prev = PTBgTaskID;
    PTBgTaskID = [app beginBackgroundTaskWithName:@"com.tony.protools.bgkeep" expirationHandler:^{
        if (PTBgTaskID != UIBackgroundTaskInvalid) {
            [app endBackgroundTask:PTBgTaskID];
            PTBgTaskID = UIBackgroundTaskInvalid;
        }
    }];
    if (prev != UIBackgroundTaskInvalid) {
        [app endBackgroundTask:prev];
    }
}

static void PTStopBgTask(void) {
    if (PTBgRenewTimer) {
        [PTBgRenewTimer invalidate];
        PTBgRenewTimer = nil;
    }
    if (PTBgTaskID != UIBackgroundTaskInvalid) {
        [[UIApplication sharedApplication] endBackgroundTask:PTBgTaskID];
        PTBgTaskID = UIBackgroundTaskInvalid;
    }
}

__attribute__((constructor)) static void PTInit(void) {
    @autoreleasepool {
        PTBgTaskID = UIBackgroundTaskInvalid;
        PTBundleID = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
        // Skip low-level daemons and VirtualMac completely for maximum stability
        if (PTBundleID.length == 0 || [PTBundleID isEqualToString:@"com.mac.virtual"]) return;
        PTReloadConfig();

        Method mFps = class_getInstanceMethod([CADisplayLink class], @selector(setPreferredFrameRateRange:));
        if (mFps) {
            orig_setPreferredFrameRateRange = (void (*)(id, SEL, CAFrameRateRange))method_setImplementation(mFps, (IMP)hook_setPreferredFrameRateRange);
        }

        Class avCls = objc_getClass("AVAudioSession");
        if (avCls) {
            Method mAct = class_getInstanceMethod(avCls, @selector(setActive:withOptions:error:));
            if (mAct) orig_setActiveOptions = (BOOL (*)(id, SEL, BOOL, AVAudioSessionSetActiveOptions, NSError **))method_setImplementation(mAct, (IMP)hook_setActiveOptions);
            Method mCat = class_getInstanceMethod(avCls, @selector(setCategory:mode:options:error:));
            if (mCat) orig_setCategoryModeOptions = (BOOL (*)(id, SEL, AVAudioSessionCategory, AVAudioSessionMode, AVAudioSessionCategoryOptions, NSError **))method_setImplementation(mCat, (IMP)hook_setCategoryModeOptions);
        }

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
            (void)n;
            PTStopBgTask();
            PTApplyAnimSpeed();
        }];
        [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
            (void)n;
            if (!PTState.enabled || !PTState.bg_keepalive || !PTIsBackgroundTaskCandidate(PTBundleID.UTF8String)) return;
            PTBeginOrRenewBgTask();
            if (!PTBgRenewTimer) {
                PTBgRenewTimer = [NSTimer scheduledTimerWithTimeInterval:20.0 repeats:YES block:^(NSTimer *t) {
                    (void)t;
                    PTBeginOrRenewBgTask();
                }];
            }
        }];

        int token = -1;
        notify_register_dispatch(PT_PREFS_CHANGED, &token, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            PTReloadConfig();
            PTApplyAnimSpeed();
            PTApplyPreferredMic([AVAudioSession sharedInstance]);
        });
    }
}
