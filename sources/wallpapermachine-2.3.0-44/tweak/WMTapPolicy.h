#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdbool.h>

// A Cover Sheet tap must finish on the background. Never stream trajectories
// from the lock screen, even if UIKit later cancels a system gesture.
static inline bool WMShortTap(CGPoint start, CGPoint end, double elapsed) {
    return elapsed >= 0 && elapsed <= 0.45 &&
        hypot(end.x - start.x, end.y - start.y) <= 12;
}
static inline bool WMNormalizedPoint(CGPoint p, CGRect bounds, CGPoint *result) {
    if (!result || !isfinite(p.x) || !isfinite(p.y) ||
        !isfinite(bounds.size.width) || !isfinite(bounds.size.height) ||
        bounds.size.width < 10 || bounds.size.height < 10 ||
        !CGRectContainsPoint(bounds, p)) return false;
    *result = CGPointMake((p.x - bounds.origin.x) / bounds.size.width,
                          (p.y - bounds.origin.y) / bounds.size.height);
    return true;
}
