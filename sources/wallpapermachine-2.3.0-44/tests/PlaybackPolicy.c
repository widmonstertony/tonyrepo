#include "../tweak/WMPlaybackPolicy.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    CGRect portrait = CGRectMake(0, 0, 1024, 1366);
    CGRect landscape = CGRectMake(0, 0, 1366, 1024);
    assert(WMCoversDisplay(landscape, landscape));
    assert(WMCoversDisplay(portrait, portrait));
    assert(WMCoversDisplay(CGRectInset(landscape, 1, 1), landscape));
    assert(!WMCoversDisplay(CGRectOffset(landscape, 0, 8), landscape));
    assert(!WMCoversDisplay(CGRectMake(0, 0, 1366, 930), landscape));
    assert(!WMCoversDisplay(CGRectMake(30, 40, 754, 729), landscape));
    assert(!WMCoversDisplay(CGRectMake(20, 30, 74, 134), landscape));
    assert(!WMCoversDisplay(CGRectNull, portrait));
    assert(!WMCoversDisplay(CGRectInfinite, portrait));
    assert(!WMCoversDisplay(CGRectZero, landscape));
    assert(!WMCoversDisplay(CGRectMake(NAN, 0, 1366, 1024), landscape));
    CGAffineTransform rotation = CGAffineTransformMake(0, 1, -1, 0, 1024, 0);
    assert(WMCoversDisplay(CGRectApplyAffineTransform(landscape, rotation), portrait));
    // Window -> maximize -> restore -> Home. The foreground API may return
    // no bundle while the switcher still owns the live full-screen scene.
    WMPlaybackPauses p = WMPlaybackDecision(false,false,true,true,true,true,true,false);
    assert(!p.home && p.lock && !p.daemon);
    p = WMPlaybackDecision(false,false,true,true,true,false,true,true);
    assert(p.home && p.lock && p.daemon);
    p = WMPlaybackDecision(false,false,true,true,true,true,true,false);
    assert(!p.home && !p.daemon);
    p = WMPlaybackDecision(false,false,true,true,true,false,true,false);
    assert(!p.home && !p.daemon);
    p = WMPlaybackDecision(false,false,true,true,true,true,false,false);
    assert(p.home && p.daemon);
    p = WMPlaybackDecision(false,false,true,true,false,true,true,true);
    assert(!p.home && !p.daemon);
    p = WMPlaybackDecision(false,true,true,true,true,true,true,true);
    assert(p.home && !p.lock && !p.daemon);
    p = WMPlaybackDecision(false,true,true,false,true,true,true,true);
    assert(p.home && p.lock && p.daemon);
    p = WMPlaybackDecision(true,false,true,true,false,false,true,false);
    assert(p.home && p.lock && p.daemon);
    puts("PASS coverage, rotation, full screen, restore, Home, lock and pause policies");
}
