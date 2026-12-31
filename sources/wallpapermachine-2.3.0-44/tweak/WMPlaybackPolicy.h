#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <stdbool.h>
#include <math.h>

// Work in the containing window's coordinates, after all stage transforms
// and clipping. A large off-centre window can have the right size but still
// expose the wallpaper at one edge.
static inline bool WMCoversDisplay(CGRect visible, CGRect display) {
    if (CGRectIsEmpty(display) || CGRectIsEmpty(visible) ||
        CGRectIsInfinite(visible) || CGRectIsInfinite(display)) return false;
    const CGFloat tolerance = 2.0; // rounding when converting rotated views
    return CGRectGetMinX(visible) <= CGRectGetMinX(display) + tolerance &&
           CGRectGetMinY(visible) <= CGRectGetMinY(display) + tolerance &&
           CGRectGetMaxX(visible) >= CGRectGetMaxX(display) - tolerance &&
           CGRectGetMaxY(visible) >= CGRectGetMaxY(display) - tolerance;
}

typedef struct {
    bool home, lock, daemon;
} WMPlaybackPauses;

static inline WMPlaybackPauses WMPlaybackDecision(bool globalPause, bool locked,
        bool showHome, bool showLock, bool pauseOnFullScreen, bool foregroundApp,
        bool stageManager, bool stageCovered) {
    const bool full = stageManager ? stageCovered : foregroundApp;
    const bool home = globalPause || locked || !showHome || (pauseOnFullScreen && full);
    const bool lock = globalPause || !locked || !showLock;
    return (WMPlaybackPauses){ home, lock, home && lock };
}
