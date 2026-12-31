#include "../tweak/WMTapPolicy.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    CGPoint p, pt = CGPointMake(100,150);
    assert(WMShortTap(pt,pt,0.03));
    assert(WMShortTap(pt,CGPointMake(108,156),0.33));
    assert(!WMShortTap(pt,CGPointMake(120,150),0.05));
    assert(!WMShortTap(pt,CGPointMake(100,70),0.11));
    assert(!WMShortTap(pt,pt,0.51));
    assert(!WMShortTap(pt,pt,-0.1));
    assert(WMNormalizedPoint(CGPointMake(512,683),CGRectMake(0,0,1024,1366),&p));
    assert(p.x==.5 && p.y==.5);
    assert(WMNormalizedPoint(CGPointMake(683,287.5),CGRectMake(0,31.5,1366,1024),&p));
    assert(p.x==.5 && p.y==.25);
    assert(!WMNormalizedPoint(CGPointMake(0,0),CGRectMake(0,31.5,1366,1024),&p));
    assert(!WMNormalizedPoint(CGPointMake(NAN,0),CGRectMake(0,0,1366,1024),&p));
    assert(!WMNormalizedPoint(pt,CGRectZero,&p));
    puts("PASS short taps, swipes, long presses, portrait, landscape, margins and invalid points");
}
