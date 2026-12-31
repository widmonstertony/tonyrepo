#include "src/WBTiles.h"
#include "src/WindowBoostPolicy.h"
#include "src/WBGeometry.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    unsigned cases = 0;
    WBBox safe={0,26,1366,998}, initial={835,150,512,751};
    assert(WBSlideClearTitle(safe,initial,132)==84);
    assert(WBSlideClearTitle(safe,initial,30)==150);
    assert(WBSlideClearTitle(safe,initial,NAN)==150);
    assert(WBSlideClearTitle(safe,(WBBox){835,243,512,751},243)==195);
    assert(WBSlideClearTitle(safe,(WBBox){835,45,512,960},45)==45);
    initial.y=WBSlideClearTitle(safe,initial,132);
    assert(WBSlideOpeningTop(safe,initial,1024)==84);
    assert(WBSlideOpeningTop(safe,(WBBox){835,182,512,751},1024)==129);
    assert(WBSlideOpeningTop(safe,(WBBox){835,221,512,588},1024)==221);
    for (int h=220;h<=838;h++){
        WBBox r={835,(1024-h)*.5,512,h};
        double y=WBSlideOpeningTop(safe,r,1024);
        assert(y>=45 && y+h<=883);
        ++cases;
    }
    cases+=8;
    for(int i=0;i<4;i++) for(int j=0;j<3;j++) for(int side=0;side<2;side++){
        double widths[]={1366,1024,375,724},heights[]={994,1290,734,296},sizes[]={0,33,5000};
        WBBox r=WBSlideBox((WBBox){0,26,widths[i],heights[i]},580,832,sizes[j],j==1?1400:-1,side,i>1);
        assert(r.w>0 && r.h>0 && fabs(r.w*832-r.h*580)<.00001);
        assert(r.y>=26 && r.y+r.h<=heights[i]+26 && r.x>=0 && r.x+r.w<=widths[i]);
        assert(side?r.x<=20:r.x+r.w>=widths[i]-20);
        ++cases;
    }
    for (int side=0;side<=1;side++) {
        for(int k=1;k<960;k+=3) {
            WBBox r=WBSlideBox((WBBox){0,26,1366,998},580,832,k,149,side,0);
            assert(fabs(r.y-149)<.01 && fabs((side?r.x:1366-r.x-r.w)-19)<.01);
            assert(r.y+r.h<=1005.01 && fabs(r.w*832-r.h*580)<.01);
            ++cases;
        }
    }
    // A horizontal pull changes width alone. A vertical pull changes
    // height alone. Keep the opposite top corner fixed for either side.
    for(int left=0;left<2;left++){
        WBBox area={19,45,1328,960};
        WBBox r={left?19:835,150,512,751};
        for(int delta=-160;delta<=160;delta++){
            WBBox w=WBResizeBox(area,r,left?delta:-delta,0,!left,false);
            WBBox h=WBResizeBox(area,r,0,delta,!left,false);
            assert(w.w==512+delta && w.h==751 && w.y==150);
            assert(left?w.x==19:w.x+w.w==1347);
            assert(h.h==fmin(855,751+delta) && h.w==512 && h.y==150 && h.x==r.x);
            WBBox laid=WBSlideBox((WBBox){0,26,1366,998},w.w,w.h,w.w,150,left,0);
            assert(laid.w==w.w && laid.h==w.h && laid.x==w.x && laid.y==w.y);
            ++cases;
        }
    }
    assert(WBDropSlide(683,532,1366,-405,-540)==WBSlideExit);
    assert(WBDropSlide(686,532,1366,405,670)==WBSlideExit);
    assert(WBDropSlide(40,400,1366,-100,-600)==WBSlideHideLeft);
    assert(WBDropSlide(1230,400,1366,120,600)==WBSlideHideRight);
    assert(WBDropSlide(670,400,1366,322,60)==WBSlideExit);
    assert(WBDropSlide(250,400,1366,-700,-50)==WBSlideLeft);
    assert(WBDropSlide(1110,400,1366,750,30)==WBSlideRight);
    assert(!WBSlideBox((WBBox){0,0,500,400},0,2,0,0,0,0).w);
    WBBox bounds={6,84,363,690},original={62,212,270,344};
    for(int mask=0;mask<4;mask++) for(int dx=-600;dx<=600;dx+=50) for(int dy=-700;dy<=700;dy+=50){
        WBBox a=WBResizeBox(bounds,original,dx,dy,mask&1,mask&2);
        assert(a.x>=6 && a.y>=84 && a.w>=220 && a.h>=190 && a.x+a.w<=369 && a.y+a.h<=774);
        assert((mask&1)?a.x+a.w==332:a.x==62);
        assert((mask&2)?a.y+a.h==556:a.y==212);
        cases++;
    }
    assert(WBResizeBox(bounds,original,NAN,0,0,0).w==original.w);
    WBBox t[WBUndo+1];
    for(int i=0;i<6;i++){
        double widths[]={1366,1024,1194,834,375,812},heights[]={1024,1366,834,1194,812,375};
        WBBox r={i<4?132:8,28,widths[i]-(i<4?144:16),heights[i]-(i<4?164:64)};
        for(int j=WBLeft;j<WBUndo;j++){
            if (!WBTile(r,460,570,j,240,220,&t[j])) {assert(i>=4 || (i==3 && j>=WBThirdLeft));continue;}
            assert(t[j].x>=r.x && t[j].y>=r.y && t[j].x+t[j].w<=r.x+r.w && t[j].y+t[j].h<=r.y+r.h);
            ++cases;
        }
        if (i<4){
            assert(t[WBLeft].x+t[WBLeft].w+10==t[WBRight].x);
            assert(t[WBTL].y+t[WBTL].h+10==t[WBBR].y);
            if(i<3)assert(t[WBThirdLeft].x+t[WBThirdLeft].w+10==t[WBThirdMiddle].x);
        }
    }
    assert(!WBTile((WBBox){0,0,NAN,670},400,500,WBLeft,240,220,t));

    for (unsigned long mask=0; mask<32; ++mask) {
        unsigned long touch=WBTouchCorners(mask,true);
        assert(touch==(mask>0 && mask<16 ? 15 : mask));
        assert(WBVisibleCorners(touch,true)==(mask>0 && mask<16 ? 8 : mask));
        assert(WBVisibleCorners(mask,false)==mask && WBTouchCorners(mask,false)==mask);
        ++cases;
    }
    assert(WBStageCenterY(353,461,24,888,456)==353);
    assert(WBStageCenterY(595,461,24,888,456)==595);
    assert(WBStageCenterY(900,461,24,888,456)==657.5);
    assert(WBStageCenterY(10,461,24,888,456)==254.5);
    assert(WBStageCenterY(600,1024,24,888,512)==512);
    assert(WBStageCenterY(NAN,461,24,888,456)==456);
    cases+=6;
    // 1. Device classification (A10X vs M2)
    assert(WBIsLegacyNonMDevice("iPad7,2") == true);
    assert(WBIsLegacyNonMDevice("iPad8,1") == true);
    assert(WBIsLegacyNonMDevice("iPad14,6") == false);
    assert(WBIsLegacyNonMDevice("iPad13,8") == false);
    WBConfig a10x = WBDefaultConfig("iPad7,2");
    assert(a10x.unlock_stage_manager == true && a10x.max_windows == 6);
    WBConfig m2 = WBDefaultConfig("iPad14,6");
    assert(m2.unlock_stage_manager == false && m2.max_windows == 8);
    cases += 6;

    // 2. Clamping & VirtualMac protection
    WBConfig c = WBNormalizeConfig((WBConfig){.max_windows = 2});
    assert(c.max_windows == 4);
    c = WBNormalizeConfig((WBConfig){.max_windows = 99});
    assert(c.max_windows == 12);
    assert(WBShouldHideOverlayForBundle("com.mac.virtual", true) == true);
    assert(WBShouldHideOverlayForBundle("com.mac.virtual", false) == false);
    assert(WBShouldHideOverlayForBundle("com.apple.mobilesafari", true) == false);
    // Prologue stub guard: reject tail-call `b _internal` (0x14000123), allow normal PAC/STP
    assert(WBIsSafeHookPrologue(0x14000123U, 0xD503201FU) == false);
    assert(WBIsSafeHookPrologue(0xD503237FU, 0xA9BD7BFDU) == true);
    assert(a10x.status_app_label == false && m2.status_app_label == false);
    cases += 8;

    // 3. MobileGestalt Stage Manager keys
    assert(WBIsChamoisCapabilityKey("nVh/gwNpy7Jv1NOk00CMrw", false) == true);
    assert(WBIsChamoisCapabilityKey("DeviceSupportsChamois", false) == true);
    assert(WBIsChamoisCapabilityKey("gI6iTAvSJCDNhROMoo0oRA", false) == false);
    assert(WBIsChamoisCapabilityKey("gI6iTAvSJCDNhROMoo0oRA", true) == true);
    assert(WBIsChamoisCapabilityKey("UniqueDeviceID", true) == false);
    cases += 5;

    // Simulate focus changes in the same stage. The native result may
    // already have deducted the dock or may cover the entire display.
    WBDockSample sample = {0};
    assert(WBResolveDock(&sample, 1366, 1024, 2, 96, true, false) == 96);
    for (unsigned i = 0; i < 1000; ++i) {
        double dock = WBResolveDock(&sample, 1366, 1024, 2, i % 2 ? 96 : 0, true, false);
        assert(dock == 96);
        double h = WBStageHeight(24, i % 2 ? 904 : 1000, 1024, dock, false, false);
        assert(h == 904);
        assert(WBStageHeight(24, h, 1024, dock, false, false) == h);
    }
    assert(WBResolveDock(&sample, 1366, 1024, 2, 0, true, true) == 0);
    assert(WBResolveDock(&sample, 1024, 1366, 2, 0, true, false) == 0);
    assert(WBResolveDock(&sample, 1024, 1366, 2, 80, true, false) == 80);
    assert(WBResolveDock(&sample, 1024, 1366, 1, 0, true, false) == 0);
    assert(WBResolveDock(&sample, 1024, 1366, 1, 88, true, false) == 88);
    assert(WBResolveDock(&sample, 1024, 1366, 1, 0, false, false) == 0);
    assert(WBResolveDock(&sample, 1024, 1366, 1, 0, true, false) == 0);
    assert(WBStageHeight(24, 1000, 1024, 96, true, false) == 1000);
    assert(WBStageHeight(24, 1000, 1024, 96, false, true) == 1000);
    assert(WBStageHeight(24, 1000, 1024, NAN, false, false) == 1000);
    assert(WBStageHeight(24, 1000, 1024, 96.5, false, false) == 903.5);
    assert(WBStageHeight(30, 880, 1024, 96, false, false) == 880);
    assert(WBStageHeight(64, 960, 1024, 950, false, false) == 960);
    for (int i = 0; i <= 1288; ++i) {
        double requested = 220.0 + i * 0.5;
        double snapped = round(requested / 8) * 8;
        if (snapped < 220) snapped = 220;
        double effective = WBContinuous(requested, snapped, 220, 864, 1024, 2);
        assert(effective == requested);
        assert(WBContinuous(effective, snapped, 220, 864, 1024, 2) == effective);
    }
    assert(WBContinuous(802.3, 800, 320, 864, 1024, 2) == 802.5);
    assert(WBContinuous(500, 480, 480, 480, 1366, 2) == 480);
    assert(WBContinuous(1024, 1024, 220, 864, 1024, 2) == 1024);
    assert(WBContinuous(980, 864, 220, 864, 1024, 2) == 864);
    assert(WBContinuous(NAN, 450, 220, 864, 1024, 2) == 450);
    assert(WBContinuous(202, 320, 320, 864, 1024, 2) == 320);
    assert(WBContinuous(333, 330, 220, 864, 1024, NAN) == 330);
    cases += 7;
    assert(!WBExpandable(220, INFINITY) && !WBExpandable(220, 220));
    assert(WBExpandable(220, 904));
    cases += 17;
    assert(WBFullHeight(0, 1024, 0, 1024));
    assert(WBFullHeight(10, 1366, 10, 1366));
    assert(!WBFullHeight(24, 1000, 0, 1024));
    assert(!WBFullHeight(0, 912, 0, 1024));
    assert(WBStageHeight(0, 1024, 1024, 112, false, WBFullHeight(0, 1024, 0, 1024)) == 1024);
    assert(WBStageHeight(48, 976, 1024, 112, false, WBFullHeight(48, 976, 0, 1024)) == 864);
    cases += 6;
    WBSize a = {637,850}, m = {647,864}, room = {1366,850}, out;
    assert(WBPortraitResize((WBSize){428,561},a,room,2,&out));
    assert(out.width == 423.5 && out.height == 564.5);
    assert(WBPortraitResize((WBSize){4,751},m,room,2,&out));
    assert(out.width == 362 && out.height == 482.5);
    assert(WBPortraitResize((WBSize){1,1},a,room,2,&out));
    assert(out.width == 240 && out.height == 320);
    assert(WBPortraitResize((WBSize){1300,999},a,room,2,&out));
    assert(out.height == 850);
    assert(!WBPortraitResize((WBSize){400,500},(WBSize){600,600},room,2,&out));
    assert(!WBPortraitResize((WBSize){NAN,500},a,room,2,&out));
    assert(!WBPortraitResize(a,m,(WBSize){200,250},2,&out));
    assert(!WBPortraitResize(a,m,room,0,&out));
    for (int px=640; px<=1700; ++px) {
        WBSize request = {0.375*px,0.5*px};
        assert(WBPortraitResize(request,a,room,2,&out));
        assert(out.height == request.height && fabs(out.width-request.width) <= 0.25);
        WBSize again;
        assert(WBPortraitResize(out,m,room,2,&again));
        assert(out.height == again.height && out.width == again.width);
    }
    assert(WBSceneCanvas((WBSize){788.5,334},1366,1,3,&out));
    assert(out.width == 334 && out.height == 788.5);
    assert(!WBSceneCanvas(out,1366,1,2,&out));
    assert(WBSceneCanvas((WBSize){864,360},1366,1,3,&out));
    assert(out.width == 360 && out.height == 864);
    assert(!WBSceneCanvas((WBSize){1366,1024},1366,1,3,&out));
    assert(!WBSceneCanvas((WBSize){700,0},1366,1,3,&out));
    assert(!WBSceneCanvas((WBSize){700,NAN},1366,1,3,&out));
    for (int px=480; px<1700; ++px) {
        assert(WBSceneCanvas((WBSize){850,px/2.0},1366,1,3,&out));
        assert(out.height==850 && out.width==px/2.0);
        assert(!WBSceneCanvas(out,1366,1,2,&out));
    }
    WBSize screen = {1366,1024}, before = {362,788.5}, after = {362,647.5};
    assert(WBReturnToPortrait(before,after,screen,864,2,false));
    assert(WBReturnToPortrait((WBSize){303,857.5},(WBSize){320,647.5},screen,864,2,false));
    assert(!WBReturnToPortrait(before,after,screen,864,2,true));
    assert(!WBReturnToPortrait(before,(WBSize){400,647.5},screen,864,2,false));
    assert(!WBReturnToPortrait(before,(WBSize){362,654},screen,864,2,false));
    assert(!WBReturnToPortrait(before,after,screen,700,2,false));
    assert(!WBReturnToPortrait(before,after,(WBSize){1024,1366},864,2,false));
    assert(!WBReturnToPortrait(before,after,screen,NAN,2,false));
    for (int device=0; device<=6; ++device) {
        for (int content=0; content<=4; ++content) {
            bool mixed = (device==1 || device==2) ? content>=3 :
                         (device==3 || device==4) && (content==1 || content==2);
            WBSize tall = {362,788.5}, wide = {788.5,362};
            assert(WBSceneCanvas(tall,1366,content,device,&out) == mixed);
            if (mixed) assert(out.width == 788.5 && out.height == 362);
            assert(WBSceneCanvas(wide,1366,content,device,&out) == mixed);
            if (mixed) assert(out.width == 362 && out.height == 788.5);
        }
    }
    WBSize legacy = {768,1024}, target = {848,687.5};
    WBSize square = {717,710};
    assert(WBStaleMapping(square,717./1024,0,0,710./768));
    assert(!WBStaleMapping(square,1,0,0,1));
    assert(!WBStaleMapping(square,717./1024,1,0,710./768));
    assert(!WBStaleMapping(square,NAN,0,0,710./768));
    assert(!WBStaleMapping(target,717./1024,0,0,710./768));
    assert(!WBStaleMapping((WBSize){1024,768},1,0,0,1));
    cases+=14;
    assert(WBHostReference((WBSize){1024,768},square,screen,3,&out));
    assert(out.width == 717 && out.height == 710);
    assert(WBHostReference(legacy,square,screen,4,&out));
    assert(out.width == 710 && out.height == 717);
    assert(!WBHostReference(legacy,square,screen,1,&out));
    assert(!WBHostReference(legacy,screen,screen,3,&out));
    assert(!WBHostReference(square,target,screen,3,&out));
    assert(!WBHostReference(legacy,(WBSize){NAN,612},screen,3,&out));
    assert(WBLegacyCanvas(legacy,target,screen,3,3,&out));
    assert(out.width == 687.5 && out.height == 848);
    assert(WBLegacyCanvas(legacy,target,screen,1,3,&out));
    assert(out.width == 848 && out.height == 687.5);
    assert(WBLegacyCanvas(legacy,target,screen,1,1,&out));
    assert(!WBLegacyCanvas(legacy,screen,screen,3,3,&out));
    assert(!WBLegacyCanvas(legacy,(WBSize){0,0},screen,3,3,&out));
    assert(!WBLegacyCanvas(target,legacy,screen,3,3,&out));
    assert(!WBLegacyCanvas(legacy,target,screen,0,3,&out));
    assert(!WBLegacyCanvas(legacy,(WBSize){NAN,700},screen,3,3,&out));
    cases += 28+70+10;
    printf("PASS %u WindowBoost policy cases with 1220 native scene widths, 1061 portrait and 1289 standard resize positions and 1000 simulated stage changes.\n", cases);
    return 0;
}
