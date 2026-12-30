#pragma once
#include <math.h>
// Unit X and Y of the shape view measured on its display. Snap to quarter
// turns, ignoring transient skew from pointer hover animations.
static inline int MPCompensation(double xx, double xy, double yx, double yy) {
    if (!isfinite(xx) || !isfinite(xy) || !isfinite(yx) || !isfinite(yy) ||
        xx * yy - xy * yx <= 0.000001) return 0;
    double a = xx + yy, b = xy - yx;
    if (fabs(a) >= fabs(b)) return a >= 0 ? 0 : 2;
    return b > 0 ? -1 : 1;
}
