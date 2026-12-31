#pragma once
#include "../tweak/WMSaverPolicy.h"

// A saver or user ceiling always wins. Thermal protection also applies when
// quality is selected manually. Use the platform's thermal state, not a
// device-specific battery temperature or a hardcoded wallpaper identifier.
static inline int WMSceneFPS(int user, int saver, bool balanced, int thermal, bool interacting) {
    int ceiling = WMSaverFrameLimit(user, saver);
    if (thermal >= 3) return WMSaverFrameLimit(ceiling, 6);
    // With cheaper effect chains the old fixed 8 Hz ceiling would hide the
    // saving. The measured GPU time still gates sustained load below.
    if (thermal == 2) {
        int limit = balanced ? (interacting ? 20 : 15) : (interacting ? 30 : 20);
        return WMSaverFrameLimit(ceiling, limit);
    }
    if (!balanced) return ceiling;
    if (thermal == 1) return WMSaverFrameLimit(ceiling, interacting ? 24 : 18);
    return WMSaverFrameLimit(ceiling, interacting ? 30 : 24);
}

// Frame pacing never changes the user-selected scene resolution.
static inline bool WMTabletBudget(bool tablet, bool olderGPU, int mode) {
    return tablet && olderGPU && (mode == 0 || mode == 2);
}

static inline bool WMReduceEffects(int mode) {
    return mode == 2; // explicit performance preference only
}

static inline int WMTabletFPS(int user, int saver, int thermal, bool active) {
    int cap = thermal >= 3 ? 6 : thermal == 2 ? (active ? 24 : 18)
            : thermal == 1 ? (active ? 30 : 24) : 30;
    return WMSaverFrameLimit(WMSaverFrameLimit(user,saver),cap);
}

// On a 60 Hz phone, 20 and 30 fps hold each frame for exactly three
// or two refreshes. Only spend the extra ticks in automatic mode with
// measured headroom. Back off before the regular 660 ms/s pacing limit.
// The separate entry and exit thresholds avoid oscillating near a boundary.
static inline int WMPhoneCadence(int ceiling, int user, int saver, int thermal,
                                 bool active, double gpuMs, int current) {
    if (saver || active || thermal<0 || thermal>=2 || !(gpuMs>0)) return ceiling;
    int step=thermal==0 ? 30 : 20;
    if (user<step || ceiling>=step) return ceiling;
    double allowance=thermal==0 ? 570.0 : 520.0;
    if (current==step) allowance+=40.0;
    return gpuMs*step<=allowance ? step : ceiling;
}

// Leave GPU time for the system compositor. Use only observed GPU time,
// never alter texture data or the scene's projection/scale.
static inline int WMPacedFPS(int ceiling, double milliseconds, int thermal, bool active) {
    if (!(milliseconds > 0.0)) return ceiling;
    // The 8 Hz floor assumes GPU service fits inside 125 ms. If it
    // doesn't, ticks can fall on a busy worker and halve the real rate.
    // Leave room for encoding and the compositor during thermal overload.
    // As soon as service recovers, resume the normal policy below.
    if (!active && thermal >= 2 && milliseconds > 90.0) {
        int sustainable = (int)(780.0 / milliseconds + 0.5);
        if (sustainable < 4) sustainable = 4;
        if (sustainable < 8) return sustainable < ceiling ? sustainable : ceiling;
    }
    if (ceiling <= 8) return ceiling;
    double budget = active ? 900.0 : (thermal >= 2 ? 500.0 : 660.0);
    if (milliseconds * ceiling <= budget) return ceiling;
    // Round to the nearest tick. Truncating 499.9 / 50 loses an
    // entire frame per second even for a sub-millisecond variation.
    int cap = (int)(budget / milliseconds + 0.5);
    return cap < 8 ? 8 : cap;
}

// Only a short-lived renderer dying with a live scene counts. A normal
// teardown publishes an empty path. No periodic heavy load during a loop.
static inline int WMRetryDelay(int count) {
    return count >= 3 ? 90 : count == 2 ? 30 : 0;
}
