#include "../daemon/WMFramePolicy.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    for (int user=15;user<=120;user+=15)
    for (int saver=0;saver<=30;saver+=3)
    for (int b=0;b<=1;++b)
    for (int t=0;t<=3;++t) {
        int idle=WMSceneFPS(user,saver,b,t,false), touch=WMSceneFPS(user,saver,b,t,true);
        assert(idle>0 && idle<=touch && touch<=user && (!saver || touch<=saver));
        if (!b && t<2) assert(touch==WMSaverFrameLimit(user,saver));
        if (t>0) assert(touch<=WMSceneFPS(user,saver,b,t-1,true));
    }
    assert(WMSceneFPS(60,0,true,0,true)==30 && WMSceneFPS(60,0,true,0,false)==24);
    assert(WMSceneFPS(60,6,true,0,true)==6);
    assert(WMSceneFPS(120,0,false,2,false)==20 && WMSceneFPS(120,0,false,2,true)==30);
    assert(WMSceneFPS(120,6,false,2,true)==6 && WMSceneFPS(120,0,false,3,true)==6);
    assert(WMSceneFPS(60,0,true,2,false)==15 && WMSceneFPS(60,0,true,2,true)==20);
    assert(WMTabletBudget(true,true,0) && WMTabletBudget(true,true,2));
    assert(!WMTabletBudget(true,true,1) && !WMTabletBudget(true,false,0) && !WMTabletBudget(false,true,0));
    assert(!WMReduceEffects(0) && !WMReduceEffects(1) && WMReduceEffects(2));
    for (int t=0;t<=3;t++) for (int saver=0;saver<=30;saver+=3) {
        int idle=WMTabletFPS(120,saver,t,false), tap=WMTabletFPS(120,saver,t,true);
        assert(idle>0 && tap>=idle && tap<=30 && (!saver || tap<=saver));
        assert(tap<=WMTabletFPS(120,saver,0,true));
        assert(WMTabletFPS(15,saver,t,true)<=15);
    }
    assert(WMTabletFPS(120,0,2,false)==18 && WMTabletFPS(120,0,2,true)==24);
    assert(WMPacedFPS(WMSceneFPS(60,0,true,2,false),125,2,false)==6);
    assert(WMPacedFPS(WMSceneFPS(60,0,true,2,false),32,2,false)==15);
    assert(WMPacedFPS(WMTabletFPS(60,0,0,false),20,0,false)==30);
    assert(WMPacedFPS(WMTabletFPS(60,0,3,true),20,3,true)==6);
    assert(WMPacedFPS(15,50.01,2,false)==10 && WMPacedFPS(18,27.5,2,false)==18);
    assert(WMRetryDelay(1)==0 && WMRetryDelay(2)==30 && WMRetryDelay(20)==90);
    assert(WMPacedFPS(24,40,0,false)==17 && WMPacedFPS(30,40,0,true)==23);
    for (int i=1;i<=120;i++)
        for (int ms=0;ms<=6000;ms+=10) {
            int slow=WMPacedFPS(i,ms,2,false), touch=WMPacedFPS(i,ms,2,true);
            assert(slow>0 && slow<=touch && touch<=i);
            assert(i<4 ? slow==i : slow>=4);
            if(ms<=100) assert(i<8 ? slow==i : slow>=8);
            if(ms>=125 && ms<=190) assert(slow*ms<=880);
            if(ms>=125) assert(WMPacedFPS(i,ms,0,false)==(i<8?i:8));
        }
    assert(WMPacedFPS(15,140,2,false)==6 && WMPacedFPS(20,140,2,true)==8);
    assert(WMPacedFPS(15,160,2,false)==5 && WMPacedFPS(20,160,2,true)==8);
    assert(WMPacedFPS(15,800,2,false)==4 && WMPacedFPS(15,42,2,false)==12);
    assert(WMPhoneCadence(18,60,0,1,false,25.4,18)==20);
    assert(WMPhoneCadence(18,60,0,1,false,27,18)==18);
    assert(WMPhoneCadence(18,60,0,1,false,27,20)==20);
    assert(WMPhoneCadence(18,60,0,1,false,31,20)==18);
    assert(WMPhoneCadence(24,60,0,0,false,18,24)==30);
    assert(WMPhoneCadence(24,60,0,0,false,0,24)==24);
    for(int user=1;user<=120;user++)for(int t=0;t<4;t++)
    for(int saver=0;saver<=30;saver+=3)for(int active=0;active<=1;active++)
    for(int ms=0;ms<90;ms+=3){
        int prior=WMSceneFPS(user,saver,true,t,active);
        int paced=WMPhoneCadence(prior,user,saver,t,active,ms,20);
        assert(paced>=prior && paced<=user && (!saver || paced<=saver));
        if(saver || active || t>=2 || !ms)assert(paced==prior);
        if(paced>prior)assert(paced*ms<=610 && 60%paced==0);
    }
    puts("PASS thermal, interaction, display and saver ceilings");
}
