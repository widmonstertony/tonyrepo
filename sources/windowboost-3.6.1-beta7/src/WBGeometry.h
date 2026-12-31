#ifndef WB_GEOMETRY_H
#define WB_GEOMETRY_H

#include <math.h>
#include <stdbool.h>

static inline unsigned long WBTouchCorners(unsigned long nativeMask, bool enabled) {
    return enabled && nativeMask && nativeMask <= 15 ? 15 : nativeMask;
}
static inline unsigned long WBVisibleCorners(unsigned long mask, bool enabled) {
    return enabled && mask == 15 ? 8 : mask; // UIRectCornerBottomRight
}

// Only a single window that fits the work area can keep a custom height
// coordinate. Invalid, maximized and oversized proposals stay with the OS.
static inline double WBStageCenterY(double y, double height, double top, double bottom, double native) {
    if (!isfinite(y) || !isfinite(height) || !isfinite(top) || !isfinite(bottom) ||
        height<220 || height>bottom-top || y<=0) return native;
    return fmax(top+height*.5,fmin(y,bottom-height*.5));
}

typedef struct { double width, height, scale, dock; } WBDockSample;

static inline double WBResolveDock(WBDockSample *sample, double width, double height,
                                   double scale, double dock, bool visible, bool dragging) {
    if (!visible || !isfinite(width) || !isfinite(height) || !isfinite(scale) ||
        !isfinite(dock) || width <= 0 || height <= 0 || scale <= 0 || dock < 0 || dock >= height) {
        *sample = (WBDockSample){0};
        return dock;
    }
    if (sample->width != width || sample->height != height || sample->scale != scale)
        *sample = (WBDockSample){0};
    if (dock > 0) *sample = (WBDockSample){width, height, scale, dock};
    if (dragging || dock > 0) return dock;
    return sample->dock;
}

// The user can maximize a resizable scene without setting requiresFullScreen.
// SpringBoard then returns the entire display even with a nonzero floating
// dock measurement. Reducing that area shifts its center up by half a dock.
static inline bool WBFullHeight(double y, double height, double boundsY, double boundsHeight) {
    return boundsHeight > 0 && fabs(y - boundsY) < 0.5 && fabs(height - boundsHeight) < 0.5;
}

// Stage bounds and the returned area share a coordinate space. A system inset
// that already leaves room for the dock must not be applied a second time.
static inline double WBStageHeight(double top, double height, double boundsBottom,
                                   double dockHeight, bool dockHidden, bool fullScreen) {
    if (dockHidden || fullScreen || !isfinite(top) || !isfinite(height) ||
        !isfinite(boundsBottom) || !isfinite(dockHeight) || dockHeight <= 0) return height;
    double room = boundsBottom - dockHeight - top;
    return room >= 220 && room < height ? room : height;
}

// Keep fractional native stops. In particular, do not round up the last
// height or replace a one-size compatibility grid with arbitrary sizes.
static inline bool WBExpandable(double minimum, double maximum) {
    return isfinite(minimum) && isfinite(maximum) && minimum > 0 &&
           maximum > minimum && maximum <= 16384;
}

// Apply only within a resizable range. Never resize a fixed dimension,
// a maximized scene or an invalid proposal. A display pixel is the only step.
static inline double WBContinuous(double proposed, double native, double minimum,
                                  double maximum, double available, double scale) {
    if (!WBExpandable(minimum, maximum) || !isfinite(proposed) || !isfinite(native) ||
        !isfinite(available) || !isfinite(scale) || scale < 1 || scale > 8 ||
        proposed <= 0 || native <= 0 || native < minimum - 0.5 ||
        native > maximum + 0.5 || available < minimum || proposed > available ||
        (native >= available && proposed >= available)) return native;
    maximum = fmin(maximum, available);
    return fmin(maximum, fmax(minimum, round(proposed * scale) / scale));
}

// On a two-preset portrait grid the smaller preset is a scale choice,
// not the minimum layout width. Project a corner drag onto the 3:4 line.
// Round height first so feeding the result back cannot accumulate error.
typedef struct { double width, height; } WBSize;
static inline bool WBPortraitPreset(WBSize native) {
    return WBExpandable(1,native.width) && WBExpandable(1,native.height) &&
           fabs(native.width - native.height * 0.75) <= 2;
}

static inline bool WBPortraitResize(WBSize request, WBSize native, WBSize room,
                                    double scale, WBSize *out) {
    const double aspect = 0.75;
    if (!WBExpandable(0.5,room.width) || !WBExpandable(0.5,room.height) ||
        !isfinite(scale) || scale < 1 || scale > 8 ||
        !WBExpandable(0.01,request.width) || !WBExpandable(0.01,request.height) ||
        !WBPortraitPreset(native)) return false;
    double cap = floor(fmin(room.width / aspect,room.height) * scale);
    double minimum = ceil(320.0 * scale);
    if (cap < minimum) return false;
    double h = (request.width * aspect + request.height) / (aspect*aspect + 1);
    double pixels = fmin(cap,fmax(minimum,round(h*scale)));
    double width = round(pixels * aspect);
    *out = (WBSize){width / scale, pixels / scale};
    return true;
}

// A tall window can contain a landscape-capable application. Use the
// actual device and interface axes, never the shape of the window alone.
static inline bool WBSceneCanvas(WBSize input, double screenLength, long long orientation,
                                 long long device, WBSize *result) {
    if (orientation < 1 || orientation > 4 || device < 1 || device > 4 ||
        (orientation <= 2) == (device <= 2) ||
        !isfinite(screenLength) || !isfinite(input.width) || !isfinite(input.height) ||
        fmin(input.width,input.height) < 220 || fmax(input.width,input.height) >= screenLength - 1)
        return false;
    *result = (WBSize){input.height,input.width};
    return true;
}

// Legacy iPad applications can continue requesting the original 768x1024
// canvas after the layout grid has become resizable. A scene frame uses
// unrotated axes, whereas a window size uses the visible stage axes.
static inline bool WBLegacyCanvas(WBSize input, WBSize window, WBSize screen,
                                  long long orientation, long long device, WBSize *result) {
    if (orientation < 1 || orientation > 4 || device < 1 || device > 4 ||
        !isfinite(input.width) || !isfinite(input.height) ||
        fabs(input.width-768) > 0.5 || fabs(input.height-1024) > 0.5 ||
        !WBExpandable(0.5,screen.width) || !WBExpandable(0.5,screen.height) ||
        !isfinite(window.width) || !isfinite(window.height) ||
        window.width < 240 || window.height < 220) return false;
    double shortSide = fmin(screen.width,screen.height);
    double longSide = fmax(screen.width,screen.height);
    double width = device > 2 ? longSide : shortSide;
    double height = device > 2 ? shortSide : longSide;
    if (window.width > width || window.height >= height - 0.5) return false;
    *result = orientation > 2 ? (WBSize){window.height,window.width} : window;
    return true;
}

// On iPadOS 17 the host may keep scaling a resized landscape scene
// against its old iPad reference. Preserve the reference coordinate axes.
static inline bool WBHostReference(WBSize reference, WBSize window, WBSize screen,
                                   long long orientation, WBSize *result) {
    if (orientation != 3 && orientation != 4) return false;
    bool rotated = reference.width == 768 && reference.height == 1024;
    if (!rotated && !(reference.width == 1024 && reference.height == 768)) return false;
    WBSize canvas;
    if (!WBLegacyCanvas((WBSize){768,1024},window,screen,orientation,orientation,&canvas))
        return false;
    *result = rotated ? canvas : window;
    return true;
}

static inline bool WBStaleMapping(WBSize window,double a,double b,double c,double d) {
    return isfinite(window.width) && isfinite(window.height) &&
           window.width >= 240 && window.height >= 220 &&
           fabs(b)<0.0001 && fabs(c)<0.0001 &&
           fabs(1024*a-window.width)<=1 && fabs(768*d-window.height)<=1 &&
           (fabs(1024-window.width)>1 || fabs(768-window.height)>1);
}

// iPadOS 16 reopens a portrait scene using the height of its landscape
// compatibility canvas, also raising a narrow width to 320 pt. Match both
// axes of that conversion. Leave intentional drags and new widths alone.
static inline bool WBReturnToPortrait(WBSize last, WBSize proposal, WBSize bounds,
                                      double dockLimit, double scale, bool dragging) {
    if (dragging || !isfinite(scale) || scale < 1 || scale > 8 ||
        !WBExpandable(0.5,bounds.height) || !WBExpandable(bounds.height,bounds.width) ||
        !isfinite(dockLimit) || dockLimit <= 0 || dockLimit > bounds.height ||
        !WBExpandable(0.5,last.width) || !WBExpandable(last.width,last.height) ||
        last.height > dockLimit || last.width < 240) return false;
    double landscapeHeight = dockLimit * bounds.height / bounds.width;
    return last.height > landscapeHeight + 1 &&
           fabs(proposal.height - landscapeHeight) * scale <= 1.5 &&
           (fabs(proposal.width-last.width) * scale <= 1 ||
            fabs(proposal.width-fmax(last.width,320)) * scale <= 1);
}
#endif
