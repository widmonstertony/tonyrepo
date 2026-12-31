#pragma once
#include <math.h>
#include <stdbool.h>

static inline float WMVolume(float value) {
    return isfinite(value) && value > 0 ? (value > 1 ? 1 : value) : 0;
}

typedef enum { WMAudioSilent, WMAudioHome, WMAudioLock } WMAudioOwner;

// Only the current, playing surface may emit sound. A paused lock screen
// must never make the hidden Home player take over.
static inline WMAudioOwner WMAudioForVideo(bool locked, bool lit, bool muted, float volume,
                                         bool homePlaying, bool lockPlaying) {
    if (!lit || muted || !WMVolume(volume)) return WMAudioSilent;
    if (locked) return lockPlaying ? WMAudioLock : WMAudioSilent;
    return homePlaying ? WMAudioHome : WMAudioSilent;
}
