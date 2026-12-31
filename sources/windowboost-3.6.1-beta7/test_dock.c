#include "src/WBDockPolicy.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    int n=0;
    for (int w=640;w<=1600;w+=32) for (int h=480;h<=1366;h+=32) for (int left=0;left<=1;left++) {
        WBBox bounds={0,0,w,h},panel={left?9:w-389,50,380,390};
        WBBox t=WBDockTarget(bounds,panel,0,left);
        assert(WBDockInside(t,panel.x+190,92));
        assert(!WBDockInside(t,panel.x+190,205));
        assert(!WBDockInside(t,panel.x-1,92));
        assert(!WBDockInside(t,panel.x+380,92));
        WBBox tab={left?-8:w-28,h*.5-33,36,66};
        t=WBDockTarget(bounds,tab,1,left);
        assert(WBDockInside(t,left?14:w-14,h*.5));
        assert(!WBDockInside(t,left?w-14:14,h*.5));
        assert(!WBDockInside(t,left?14:w-14,h*.5+60));
        assert(t.x>=0 && t.y>=0 && t.x+t.w<=w && t.y+t.h<=h);
        ++n;
    }
    for(int flags=0;flags<16;flags++) for(int count=0;count<=3;count++) {
        assert(WBDockCanCommit(flags&1,count,flags&2,flags&4,flags&8)==(flags==11 && count==1));
        ++n;
    }
    WBBox bad=WBDockTarget((WBBox){0,0,1366,1024},(WBBox){NAN,60,55,66},0,0);
    assert(!WBDockInside(bad,0,0));
    printf("PASS %d dock target and drop policy cases\n",n+1);
}
