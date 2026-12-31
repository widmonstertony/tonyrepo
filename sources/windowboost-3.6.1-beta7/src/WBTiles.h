#pragma once
#include <math.h>
#include <stdbool.h>
typedef enum {WBNormal, WBLeft, WBRight, WBTop, WBBottom, WBCenter, WBTL, WBTR, WBBL, WBBR,
              WBThirdLeft, WBThirdMiddle, WBThirdRight, WBUndo} WBPlace;
typedef struct { double x,y,w,h; } WBBox;
static inline bool WBTile(WBBox area,double w,double h,WBPlace place,
                          double minW,double minH,WBBox *out) {
    if (!out || place<=WBNormal || place>=WBUndo || !isfinite(area.x+area.y+area.w+area.h+w+h)
        || w<=0 || h<=0 || area.w<minW || area.h<minH || minW<=0 || minH<=0) return false;
    const double gap=10;
    int cols=place>=WBThirdLeft?3:((place<=WBRight || place>=WBTL)?2:1);
    int rows=(place==WBTop || place==WBBottom || (place>=WBTL && place<=WBBR))?2:1;
    int x=cols==3?(int)place-WBThirdLeft:(place==WBRight || place==WBTR || place==WBBR);
    int y=place==WBBottom || place==WBBL || place==WBBR;
    double dx=(area.w+gap)/cols,dy=(area.h+gap)/rows;
    WBBox r={area.x+round(x*dx),area.y+round(y*dy),round((x+1)*dx)-round(x*dx)-gap,
             round((y+1)*dy)-round(y*dy)-gap};
    if (place==WBCenter) {
        r.w=fmin(w,area.w);r.h=fmin(h,area.h);
        r.x=area.x+round((area.w-r.w)/2);r.y=area.y+round((area.h-r.h)/2);
    }
    if (r.w<minW || r.h<minH) return false;
    *out=r;
    return true;
}

// Drag the corner facing the available space. The opposite corner stays put.
static inline WBBox WBResizeBox(WBBox area,WBBox r,double dx,double dy,bool left,bool top) {
    if (!isfinite(area.x+area.y+area.w+area.h+r.x+r.y+r.w+r.h+dx+dy) ||
        r.w<220 || r.h<190 || area.w<220 || area.h<190) return r;
    double maxW=left?r.x+r.w-area.x:area.x+area.w-r.x;
    double maxH=top?r.y+r.h-area.y:area.y+area.h-r.y;
    double w=fmin(maxW,fmax(220,r.w+round(left?-dx:dx)));
    double h=fmin(maxH,fmax(190,r.h+round(top?-dy:dy)));
    return (WBBox){r.x+(left?r.w-w:0),r.y+(top?r.h-h:0),w,h};
}

// Side-anchored content rectangle. The inset glass is outside this box.
// Keep the remote scene's aspect ratio for both rendering and touch routing.
static inline WBBox WBSlideBox(WBBox safe,double w,double h,double requested,
                               double y,bool left,bool phone) {
    if (!isfinite(safe.x+safe.y+safe.w+safe.h+w+h+requested+y) ||
        safe.w<210 || safe.h<200 || w<=0 || h<=0) return (WBBox){0};
    const double gap=phone?12:19;
    double max=fmin(safe.w-2*gap,(safe.h-2*gap)*w/h);
    double min=fmin(max,fmin(phone?152:244,safe.w*.52));
    double desired=phone?safe.w*.5:fmin(safe.w*.375,safe.h*.84*w/h);
    double width=fmin(max,fmax(min,requested>0?requested:desired));
    // Resizing has a fixed top edge. Do not shift it up as the finger
    // reaches the bottom of the workspace.
    if (requested>0 && y>=safe.y+gap && y<=safe.y+safe.h-gap-min*h/w)
        width=fmin(width,(safe.y+safe.h-gap-y)*w/h);
    double height=width*h/w;
    double top=safe.y+gap,bottom=safe.y+safe.h-height-gap;
    if (y<0) y=safe.y+(safe.h-height)/2;
    return (WBBox){left?safe.x+gap:safe.x+safe.w-width-gap,fmax(top,fmin(y,bottom)),width,height};
}
// Leave the bottom grip above the iPad Dock on first presentation.
// Do not constrain subsequent user resizes or change the remote scale.
static inline double WBSlideOpeningTop(WBBox area, WBBox panel, double screenHeight) {
    return fmax(area.y+19, fmin(panel.y,screenHeight-144-panel.h));
}
// Keep the initial drag strip clear of Stage Manager's titlebar
// gesture zone. Never shrink a panel or change a user-selected height.
static inline double WBSlideClearTitle(WBBox area, WBBox panel, double title) {
    if (!isfinite(title) || panel.y>=title+44 || panel.y+21<=title-24) return panel.y;
    const double low=area.y+19, high=area.y+area.h-19-panel.h;
    if (title-48>=low && title-48<=high) return title-48;
    if (title+48<=high && title+48>=low) return title+48;
    return panel.y;
}
typedef enum {WBSlideLeft,WBSlideRight,WBSlideHideLeft,WBSlideHideRight,WBSlideExit} WBSlideTarget;
static inline WBSlideTarget WBDropSlide(double mid,double width,double stage,double delta,double vx) {
    if ((mid-width*.5< -35 && delta< -30) || (vx < -860 && delta < -36 && mid<stage*.35)) return WBSlideHideLeft;
    if ((mid+width*.5>stage+35 && delta>30) || (vx>860 && delta>36 && mid>stage*.65)) return WBSlideHideRight;
    if (fabs(mid-stage*.5)<stage*.09 && fabs(delta)>stage*.12) return WBSlideExit;
    return mid+vx*.09<stage*.5?WBSlideLeft:WBSlideRight;
}

// Enlarge only the logical viewport. The presenter scales both axes
// equally and maps touch using that same transform.
static inline double WBLayoutScale(double w,double h,bool fit) {
    if (!fit || !isfinite(w+h) || w<200 || h<180) return 1;
    return fmax(1,fmin(fmin(3.25,2400/fmax(w,h)),fmax(768/w,600/h)));
}

// During a horizontal split the two apps have a common, fixed height.
// Recalculating a minimum-width zoom on every divider movement changes
// the logical height of cached list controllers while the user drags X.
static inline double WBSplitScale(double w,double h,double displayHeight,bool fit) {
    if (!fit || !isfinite(w+h+displayHeight) || h<180 || w<200 || displayHeight<h) return 1;
    // Preserve a 768-point tablet layout down to a 512-point pane.
    // Below that threshold, fit the columns instead of clipping them.
    // The same upper bound as standalone mode limits the backing surface.
    double limit=fmax(1,fmin(3.25,2400/fmax(w,h)));
    return fmin(limit,fmax(1.5,WBLayoutScale(w,h,true)));
}

// Shared geometry keeps both canvases pixel-aligned at the same seam.
static inline bool WBSplitFrames(WBBox area,double mid,WBBox *left,WBBox *right) {
    if (!left || !right || !isfinite(area.x+area.y+area.w+area.h+mid) ||
        area.w<504 || area.h<220) return false;
    const double gap=16;
    double width=fmin(area.w-gap-244,fmax(244,round(mid-area.x-gap*.5)));
    *left=(WBBox){area.x,area.y,width,area.h};
    *right=(WBBox){area.x+width+gap,area.y,area.w-width-gap,area.h};
    return true;
}
