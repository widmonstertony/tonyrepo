#pragma once
#include <math.h>
static inline double TLPanelNits(double milli, double fixed) {
    double cap = milli / 1000.;
    if (isfinite(cap) && cap >= 50. && cap <= 10000.) return cap;
    cap = fixed / 65536.;
    return isfinite(cap) && cap >= 50. && cap <= 10000. ? cap : 0.;
}
