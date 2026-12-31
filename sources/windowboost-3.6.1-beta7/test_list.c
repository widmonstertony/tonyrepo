#include "src/WBListFit.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    WBListTarget t;
    WBListBox screen={0,0,1197,1254},col={235,24,525,744};
    assert(WBListPlan(screen,col,250,933,0,0,&t));
    assert(t.w==525 && fabs(t.w*t.zoom-698)<.01 && fabs(t.h*t.zoom-1230)<.01);
    assert(!WBListPlan(screen,col,0,933,0,0,&t));
    assert(!WBListPlan(screen,col,330,933,0,0,&t));
    assert(!WBListPlan(screen,(WBListBox){0,0,300,500},0,0,0,1,&t));
    assert(!WBListPlan(screen,(WBListBox){0,0,525,744},0,0,0,0,&t));
    assert(!WBListPlan(screen,(WBListBox){0,0,525,NAN},0,0,0,1,&t));
    assert(WBListPlan(screen,(WBListBox){0,44,1024,724},0,0,24,1,&t));
    assert(t.w==1197 && t.h==1186 && t.zoom==1);
    assert(WBListRestoreHeight(744,24,1254,626)==602);
    assert(WBListRestoreHeight(1181,24,1254,626)==553);
    assert(WBListRestoreHeight(744,24,768,1254)==1230);
    assert(WBListPlan((WBListBox){0,0,925,817},col,250,661,0,0,&t));
    assert(fabs(t.zoom*525-426)<.01);
    assert(WBListPlan((WBListBox){0,0,553,622},col,250,289,0,0,&t));
    assert(fabs(t.zoom*525-318)<.01);
    assert(WBListPlan((WBListBox){0,0,771,1254},col,250,507,0,0,&t));
    assert(fabs(t.zoom*525-536)<.01);
    unsigned count=0;
    for(int width=768;width<1650;width+=3) for(int h=620;h<=1800;h+=9) {
        assert(WBListPlan((WBListBox){0,0,width,h},col,250,width-264,12,0,&t));
        WBListTarget prev;
        assert(WBListPlan((WBListBox){0,0,width-1,h},col,250,width-265,12,0,&prev));
        if (width!=893) assert(t.zoom>=prev.zoom && t.zoom-prev.zoom<.003);
        if (width<893) assert(fabs(235+t.zoom*525-width)<.01);
        assert(t.zoom>=.75 && t.zoom<=1.8 && t.w==col.w && t.h>=420);
        assert(fabs(t.h*t.zoom+24+12-h)<.01);
        assert(t.w*t.zoom+235<=width+.01);
        if(width>=893)assert(t.w*t.zoom+235<=width-264+.01);
        double dx=(t.w-4)*t.zoom+235,dy=(t.h-9)*t.zoom+24;
        assert(fabs((dx-235)/t.zoom-(t.w-4))<1e-6 && fabs((dy-24)/t.zoom-(t.h-9))<1e-6);
        count++;
    }
    printf("PASS %u fixed column, native table, and coordinate cases\n",count);
}
