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

    // TonTon uses one bundle for all embedded titles. Settings and the
    // foreground monitor must share one unambiguous entry for that bundle.
    unsigned tonton = 0;
    for (int i = 0; i < GM_KNOWN_GAME_COUNT; ++i) {
        const GMGameEntry *g = &kGMKnownGames[i];
        for (int j = 0; j < i; ++j) {
            assert(strcmp(g->bundle_id, kGMKnownGames[j].bundle_id) != 0);
            assert(strcmp(g->pref_key, kGMKnownGames[j].pref_key) != 0);
        }
        if (strcmp(g->bundle_id, "com.tonytan.nxgamelibrary.paid") != 0) continue;
        ++tonton;
        assert(strcmp(g->pref_key, "Game_TonTon") == 0);
        assert(strcmp(g->proc_hint, "DmIOS") == 0);
        assert(!GMIsThrottleableHog(g->proc_hint));
    }
    assert(tonton == 1);
    cases += 4;

    unsigned hsr = 0, aliases = 0;
    for (int i = 0; i < GM_KNOWN_GAME_COUNT; ++i) {
        const GMGameEntry *game = &kGMKnownGames[i];
        const char *alternate = GMAlternateBundleID(game);
        if (strcmp(game->pref_key, "Game_HSR") == 0) {
            ++hsr;
            assert(!strcmp(game->bundle_id, "com.HoYoverse.hkrpgoversea"));
            assert(alternate && !strcmp(alternate, "com.miHoYo.hkrpg"));
            for (int j = 0; j < GM_KNOWN_GAME_COUNT; ++j)
                assert(strcmp(alternate, kGMKnownGames[j].bundle_id));
        }
        if (!alternate) continue;
        ++aliases;
        if (!strcmp(game->pref_key,"Game_CoC")) assert(!strcmp(alternate,"com.supercell.magic.china"));
        if (!strcmp(game->pref_key,"Game_ZZZ")) assert(!strcmp(alternate,"com.miHoYo.Nap"));
        if (!strcmp(game->pref_key,"Game_WuWa")) assert(!strcmp(alternate,"com.kurogame.mingchao"));
        for (int j=0; j<GM_KNOWN_GAME_COUNT; ++j) {
            assert(strcmp(alternate,kGMKnownGames[j].bundle_id));
            const char *other=GMAlternateBundleID(&kGMKnownGames[j]);
            if (other && j!=i) assert(strcmp(alternate,other));
        }
    }
    assert(aliases == 4 && hsr == 1);
    cases += 4;

    printf("PASS %u Tony GameMode 1.0.0 policy cases.\n", cases);
    return 0;
}
