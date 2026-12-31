#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <math.h>

typedef struct {
    CGSize bounds;
    CGFloat contentsScale;
} WMRemoteGeometry;

// A remote context has no UIWindow to supply a native backing scale. Export
// its root in pixels on 3x displays. SpringBoard's host already fits the
// published bounds to its viewport. The renderer keeps the display DPR.
static inline WMRemoteGeometry WMRemoteGeometryForDisplay(CGSize points, CGFloat scale) {
    if (scale >= 3.0)
        return (WMRemoteGeometry){CGSizeMake(round(points.width * scale), round(points.height * scale)), 1};
    return (WMRemoteGeometry){points, scale};
}
