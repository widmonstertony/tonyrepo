// Pure C11 policy & safety classification for Tony ProTools 1.0.0.
#ifndef PT_POLICY_H
#define PT_POLICY_H

#include <stdbool.h>
#include <string.h>
#include "Release.h"

typedef struct {
    bool enabled;
    bool bg_keepalive;         // Keep downloader/file/terminal apps alive in background
    PTFrameRateMode fps_mode;  // 0=auto, 1=60Hz power save, 2=120Hz ProMotion boost
    bool video_apps_60hz;      // Lock video apps (Bilibili/YouTube/Youku) to 60Hz automatically
    PTAudioInputMode mic_mode; // 0=auto, 1=Built-in Mic, 2=Bluetooth/Headset, 3=USB Audio
    double anim_speed;         // 1.00 .. 1.60 (iPadOS 27 snappy feel, SpringBoard/UI only)
} PTConfig;

static inline PTConfig PTDefaultConfig(void) {
    PTConfig c = {
        .enabled = true,
        .bg_keepalive = true,
        .fps_mode = PT_FPS_AUTO,
        .video_apps_60hz = true,
        .mic_mode = PT_MIC_AUTO,
        .anim_speed = 1.25,
    };
    return c;
}

static inline PTConfig PTNormalizeConfig(PTConfig c) {
    if (c.fps_mode < PT_FPS_AUTO || c.fps_mode > PT_FPS_120) c.fps_mode = PT_FPS_AUTO;
    if (c.mic_mode < PT_MIC_AUTO || c.mic_mode > PT_MIC_USB) c.mic_mode = PT_MIC_AUTO;
    if (c.anim_speed < 1.0) c.anim_speed = 1.0;
    if (c.anim_speed > 1.6) c.anim_speed = 1.6;
    return c;
}

static inline bool PTIsVirtualMacOrGame(const char *bid) {
    if (!bid || !bid[0]) return false;
    static const char *const kProtected[] = {
        "com.mac.virtual",
        "com.supercell.",
        "com.nianticlabs.",
        "com.miHoYo.",
        "com.HoYoverse.",
        "com.kurogame.",
        "com.tencent.smoba",
        "com.tencent.tmgp.",
    };
    for (size_t i = 0; i < sizeof(kProtected) / sizeof(kProtected[0]); i++) {
        if (strncmp(bid, kProtected[i], strlen(kProtected[i])) == 0) return true;
    }
    return false;
}

static inline bool PTIsBackgroundTaskCandidate(const char *bid) {
    if (!bid || !bid[0]) return false;
    static const char *const kBgApps[] = {
        "com.baidu.netdisk",
        "com.tigisoftware.Filza",
        "org.coolstar.SileoStore",
        "com.apple.DocumentsApp",
        "com.xunlei.",
        "com.alicloud.smartdrive",
        "AsheKube.app.a-Shell",
        "sh.blink.blinkshell",
        "com.termius.",
    };
    for (size_t i = 0; i < sizeof(kBgApps) / sizeof(kBgApps[0]); i++) {
        if (strncmp(bid, kBgApps[i], strlen(kBgApps[i])) == 0) return true;
    }
    return false;
}

static inline bool PTIsVideoApp(const char *bid) {
    if (!bid || !bid[0]) return false;
    static const char *const kVideo[] = {
        "tv.danmaku.bilianime",
        "com.bilibili.",
        "com.google.ios.youtube",
        "com.youku.",
        "com.tencent.live4iphone",
        "com.qiyi.",
        "com.netflix.",
        "com.apple.tv",
    };
    for (size_t i = 0; i < sizeof(kVideo) / sizeof(kVideo[0]); i++) {
        if (strncmp(bid, kVideo[i], strlen(kVideo[i])) == 0) return true;
    }
    return false;
}

static inline PTFrameRateMode PTResolveEffectiveFPS(PTConfig cfg, const char *bid) {
    cfg = PTNormalizeConfig(cfg);
    if (!cfg.enabled) return PT_FPS_AUTO;
    if (cfg.video_apps_60hz && PTIsVideoApp(bid)) return PT_FPS_60;
    return cfg.fps_mode;
}

static inline double PTResolveAnimSpeed(PTConfig cfg, const char *bid) {
    cfg = PTNormalizeConfig(cfg);
    if (!cfg.enabled || cfg.anim_speed <= 1.01) return 1.0;
    // Never speed up VirtualMac, games, or video players!
    if (PTIsVirtualMacOrGame(bid) || PTIsVideoApp(bid)) return 1.0;
    return cfg.anim_speed;
}

#endif
