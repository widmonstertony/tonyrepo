#include "src/ProToolsPolicy.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    unsigned cases = 0;
    PTConfig cfg = PTDefaultConfig();
    assert(PTIsBackgroundTaskCandidate("com.baidu.netdisk") == true);
    assert(PTIsBackgroundTaskCandidate("com.tigisoftware.Filza") == true);
    assert(PTIsBackgroundTaskCandidate("com.mac.virtual") == false);
    assert(PTIsVideoApp("tv.danmaku.bilianime") == true);
    assert(PTIsVideoApp("com.google.ios.youtube") == true);
    assert(PTResolveEffectiveFPS(cfg, "tv.danmaku.bilianime") == PT_FPS_60);
    assert(PTResolveEffectiveFPS(cfg, "com.apple.mobilesafari") == PT_FPS_AUTO);
    assert(PTResolveAnimSpeed(cfg, "com.mac.virtual") == 1.0);
    assert(PTResolveAnimSpeed(cfg, "com.supercell.magic") == 1.0);
    assert(PTResolveAnimSpeed(cfg, "tv.danmaku.bilianime") == 1.0);
    assert(PTResolveAnimSpeed(cfg, "com.apple.Preferences") > 1.2);
    cases += 11;
    printf("PASS %u Tony ProTools 1.0.0 policy cases.\n", cases);
    return 0;
}
