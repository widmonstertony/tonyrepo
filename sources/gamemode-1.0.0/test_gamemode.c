#include "src/GameModePolicy.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    unsigned cases = 0;

    // 1. Critical processes must ALWAYS be protected and NEVER throttled
    assert(GMIsProtectedProcess("VirtualMac") == true);
    assert(GMIsProtectedProcess("SpringBoard") == true);
    assert(GMIsProtectedProcess("backboardd") == true);
    assert(GMIsProtectedProcess("chargelimitd") == true);
    assert(GMIsProtectedProcess("ios-mcp") == true);
    assert(GMIsProtectedProcess("pointeruid") == true);
    assert(GMIsThrottleableHog("VirtualMac") == false);
    assert(GMIsThrottleableHog("SpringBoard") == false);
    assert(GMIsThrottleableHog("backboardd") == false);
    cases += 9;

    // 2. Known background CPU hogs must be classified as throttleable
    assert(GMIsThrottleableHog("suggestd") == true);
    assert(GMIsThrottleableHog("duetexpertd") == true);
    assert(GMIsThrottleableHog("spotlightknowledged") == true);
    assert(GMIsThrottleableHog("photoanalysisd") == true);
    assert(GMIsThrottleableHog("cloudd") == true);
    assert(GMIsThrottleableHog("bird") == true);
    assert(GMIsThrottleableHog("triald") == true);
    assert(GMIsThrottleableHog("Clash of Clans") == false);
    cases += 8;

    // 3. Mode normalization & engagement matrix
    assert(GMNormalizeMode(0) == GM_MODE_OFF);
    assert(GMNormalizeMode(1) == GM_MODE_AUTO);
    assert(GMNormalizeMode(2) == GM_MODE_MANUAL);
    assert(GMNormalizeMode(99) == GM_MODE_AUTO);
    assert(GMShouldEngage(GM_MODE_OFF, true) == false);
    assert(GMShouldEngage(GM_MODE_AUTO, false) == false);
    assert(GMShouldEngage(GM_MODE_AUTO, true) == true);
    assert(GMShouldEngage(GM_MODE_MANUAL, false) == true);
    cases += 8;

    printf("PASS %u Tony GameMode 1.0.0 policy cases.\n", cases);
    return 0;
}
