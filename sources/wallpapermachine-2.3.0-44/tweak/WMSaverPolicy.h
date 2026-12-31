#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef enum { WMSaverOff = 0, WMSaverClock = 1, WMSaverArt = 2 } WMSaverMode;
typedef struct {
    int mode, delay, duration;
    bool chargingOnly, night;
} WMSaverOptions;
typedef struct {
    bool locked, lit, visible, activeWallpaper, externalPower, lowPower, hot;
    bool dismissed, trial;
    double elapsed, idle;
} WMSaverInputs;

static inline int WMSaverDelay(int n) {
    switch(n) {
        case 0: case 15: case 60: case 180: case 300: case 600: return n;
        default: return 15;
    }
}
static inline int WMSaverMinutes(int n) {
    switch(n) {
        case 0: case 5: case 15: case 30: case 60: case 120: return n;
        default: return 30;
    }
}
static inline WMSaverMode WMDecideSaver(WMSaverOptions p, WMSaverInputs s) {
    if (!s.locked || !s.lit || !s.visible || !s.activeWallpaper ||
        s.hot || s.lowPower || s.dismissed || s.elapsed < 0) return WMSaverOff;
    if (s.trial) {
        if (s.elapsed >= 60) return WMSaverOff;
        return s.elapsed >= 20 ? WMSaverArt : WMSaverClock;
    }
    if (p.mode < 1 || p.mode > 2 || (p.chargingOnly && !s.externalPower)) return WMSaverOff;
    int duration = WMSaverMinutes(p.duration);
    if (duration && s.elapsed >= duration * 60) return WMSaverOff;
    if (p.mode == WMSaverArt && s.idle >= WMSaverDelay(p.delay)) return WMSaverArt;
    return WMSaverClock;
}
// NSProcessInfoThermalState: nominal, fair, serious, critical.
// Throttle early. Critical always releases the lock-screen idle timer.
static inline int WMSaverBudget(int thermal, bool night) {
    if (thermal<0 || thermal>=3) return 0;
    if (thermal==2) return 6;
    return (night || thermal==1) ? 15 : 30;
}
static inline int WMSaverFrameLimit(int normal, int ceiling) {
    return ceiling > 0 && ceiling < normal ? ceiling : normal;
}
