#include "../tweak/WMAudioPolicy.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    assert(WMVolume(0)==0 && WMVolume(-1)==0 && WMVolume(NAN)==0);
    assert(WMVolume(2)==1 && WMVolume(.02f)==.02f && WMVolume(.20f)==.20f);
    for (unsigned bits=0;bits<64;++bits) {
        bool lock=bits&1, lit=bits&2, mute=bits&4, zero=bits&8, home=bits&16, screen=bits&32;
        WMAudioOwner v=WMAudioForVideo(lock,lit,mute,zero?0:.2f,home,screen);
        assert((v==WMAudioHome)==(lit && !mute && !zero && !lock && home));
        assert((v==WMAudioLock)==(lit && !mute && !zero && lock && screen));
    }
    puts("PASS 64 Home, lock, screen-off, mute, zero and pause cases");
}
