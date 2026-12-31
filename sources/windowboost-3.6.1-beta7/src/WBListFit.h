#pragma once
#include <stdbool.h>
#include <math.h>
// Coordinates are in the app's window, before the compositing scale.
typedef struct { double x,y,w,h; } WBListBox;
typedef struct { double w,h,zoom; } WBListTarget;
// Replay only an actual bottom anchor. A stale height from an earlier,
// taller scene must not be subtracted twice when the host releases it.
static inline double WBListRestoreHeight(double h,double y,double before,double now) {
    double gap=before-y-h;
    return gap>=0 && gap<=96 ? fmax(1,now-y-gap) : fmin(h,fmax(1,now-y));
}
static inline bool WBListPlan(WBListBox area,WBListBox column,double leading,double trailing,
                              double footer,bool plainTable,WBListTarget *out) {
    if (!out || !isfinite(area.w+area.h+column.x+column.y+column.w+column.h+leading+trailing+footer) ||
        area.w<(plainTable?600:540) || area.h<420 || area.w>2400 || area.h>2400 ||
        column.x<0 || column.y<0 || column.y>120 || column.w<280 || column.h<190 ||
        (plainTable && column.x+column.w>area.w+2) || footer<0 || footer>120) return false;
    if (column.x>24) {
        if (leading<80 || fabs(leading-column.x)>32 || column.x>area.w*.5) return false;
    } else if (!plainTable || column.w<area.w*.52) return false;
    double end=area.w;
    if (trailing>0) end=trailing;
    if (end>area.w) return false;
    // Below the three-column breakpoint, the app already stacks the
    // pager in front of the trailing rail. Use all the remaining width,
    // so that a cropped strip of the underlying rail never peeks through.
    if (!plainTable && end-column.x<column.w*.75) end=area.w;
    if (!plainTable && end-column.x<column.w*.55) return false;
    double width=plainTable?fmax(column.w,end-column.x):end-column.x;
    double height=area.h-column.y-footer;
    if(height<300) return false;
    // Native tables can reflow. Keep the coordinate width of legacy pagers:
    // changing item widths directly would misalign page offsets and touches.
    double zoom=plainTable?1:fmin(1.8,fmin(width/column.w,fmax(1,height/420)));
    *out=(WBListTarget){plainTable?width:column.w,height/zoom,zoom};
    return true;
}
