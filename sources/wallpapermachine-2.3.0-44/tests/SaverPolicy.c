#include "../tweak/WMSaverPolicy.h"
#include <assert.h>
#include <stdio.h>
int main(void){
    WMSaverOptions p = {0,15,30,true,true};
    WMSaverInputs s = {.lit=true,.locked=true,.activeWallpaper=true,.visible=true,.externalPower=true};
    assert(WMDecideSaver(p,s)==0);
    p.mode=1; assert(WMDecideSaver(p,s)==1);
    p.mode=2; assert(WMDecideSaver(p,s)==1);
    s.elapsed=s.idle=15; assert(WMDecideSaver(p,s)==2);
    s.idle=3; assert(WMDecideSaver(p,s)==1);
    p.delay=0; assert(WMDecideSaver(p,s)==2);
    s.elapsed=1800; assert(WMDecideSaver(p,s)==0);
    p.duration=0; assert(WMDecideSaver(p,s)==2);
    s.externalPower=false; assert(WMDecideSaver(p,s)==0);
    p.chargingOnly=false; assert(WMDecideSaver(p,s)==2);
    p.mode=0; s.trial=true; s.elapsed=19.9; assert(WMDecideSaver(p,s)==1);
    s.elapsed=20; assert(WMDecideSaver(p,s)==2);
    s.elapsed=60; assert(WMDecideSaver(p,s)==0);
    s.elapsed=24;
    for(int n=0;n<2;n++){
        s.trial=n; p.mode=2;
#define BLOCK(field,value) do{bool old=s.field;s.field=value;assert(WMDecideSaver(p,s)==0);s.field=old;}while(0)
        BLOCK(locked,false); BLOCK(lit,false); BLOCK(visible,false);
        BLOCK(activeWallpaper,false); BLOCK(lowPower,true); BLOCK(hot,true); BLOCK(dismissed,true);
    }
    assert(WMSaverFrameLimit(60,15)==15 && WMSaverFrameLimit(30,0)==30 && WMSaverFrameLimit(15,30)==15);
    assert(WMSaverBudget(0,false)==30 && WMSaverBudget(0,true)==15);
    assert(WMSaverBudget(1,false)==15 && WMSaverBudget(2,false)==6);
    assert(!WMSaverBudget(3,false) && !WMSaverBudget(-1,false));
    assert(WMSaverFrameLimit(60,6)==6);
    puts("PASS lock lifecycle, two modes, delays, charging, timeout, preview, thermal and battery stops");
}
