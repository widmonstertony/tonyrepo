#pragma once
#include "WBTiles.h"

// Target rectangles in the overlay's coordinate space, in points.
// Stowed tabs straddle the outer edge; expand inwards, never offscreen.
static inline WBBox WBDockTarget(WBBox bounds, WBBox panel, bool stowed, bool left) {
    if (!isfinite(bounds.x+bounds.y+bounds.w+bounds.h+panel.x+panel.y+panel.w+panel.h) ||
        bounds.w<310 || bounds.h<250 || panel.w<=0 || panel.h<=0) return (WBBox){0};
    WBBox r=panel;
    if (stowed)
        r=(WBBox){left?bounds.x:bounds.x+bounds.w-64,panel.y+panel.h*.5-51,64,102};
    else r.h=fmin(100,panel.h*.35);
    const double x=fmax(bounds.x,r.x), y=fmax(bounds.y,r.y);
    const double w=fmin(bounds.x+bounds.w,r.x+r.w)-x,h=fmin(bounds.y+bounds.h,r.y+r.h)-y;
    return w>=32 && h>=32 ? (WBBox){x,y,w,h} : (WBBox){0};
}
static inline bool WBDockInside(WBBox target, double x, double y) {
    return x>=target.x && x<target.x+target.w && y>=target.y && y<target.y+target.h;
}
static inline bool WBDockCanCommit(bool sameSession, unsigned long count, bool active, bool accepted, bool unlocked) {
    return sameSession && count==1 && active && !accepted && unlocked;
}
