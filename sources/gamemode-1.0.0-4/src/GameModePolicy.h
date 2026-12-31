// Pure C11 Game Mode process classification & safety policy.
// Guarantees critical system processes (VirtualMac, SpringBoard, backboardd, etc.)
// are NEVER throttled, while known noisy background indexing/analytics daemons are
// safely deprioritized during active gameplay and restored afterward.
#ifndef GM_POLICY_H
#define GM_POLICY_H

#include <stdbool.h>
#include <string.h>
#include <strings.h>
#include "Release.h"

typedef struct {
    const char *bundle_id;
    const char *pref_key;
    const char *display_name;
    const char *proc_hint; // substring match on executable name for boost
} GMGameEntry;

static const GMGameEntry kGMKnownGames[] = {
    { "com.supercell.magic",        "Game_CoC",      "Clash of Clans", "Clash of Clans" },
    { "com.nianticlabs.pokemongo",  "Game_PoGO",     "Pokémon GO",     "pokemongo" },
    { "com.miHoYo.GenshinImpact",   "Game_Genshin",  "原神 (国际服)",  "GenshinImpact" },
    { "com.miHoYo.Yuanshen",        "Game_Yuanshen", "原神 (国服)",    "YuanShen" },
    { "com.HoYoverse.hkrpgoversea", "Game_HSR",      "崩坏：星穹铁道", "StarRail" },
    { "com.kurogame.wutheringwaves","Game_WuWa",     "鸣潮",           "Client-IOS" },
    { "com.tencent.smoba",          "Game_HoK",      "王者荣耀",       "smoba" },
    { "com.tencent.tmgp.pubgmhd",   "Game_PUBG",     "和平精英",       "ShadowTracker" },
    { "com.HoYoverse.Nap",          "Game_ZZZ",      "绝区零",         "ZenlessZoneZero" },
    { "com.tonytan.nxgamelibrary.paid", "Game_TonTon", "TonTon 游戏匣", "DmIOS" },
};

#define GM_KNOWN_GAME_COUNT ((int)(sizeof(kGMKnownGames) / sizeof(kGMKnownGames[0])))

// Regional installations share a single Settings switch. Query the
// actual foreground bundle for the PID, never a partial name or prefix.
static inline const char *GMAlternateBundleID(const GMGameEntry *game) {
    if (!strcmp(game->pref_key, "Game_HSR")) return "com.miHoYo.hkrpg";
    if (!strcmp(game->pref_key, "Game_ZZZ")) return "com.miHoYo.Nap";
    if (!strcmp(game->pref_key, "Game_WuWa")) return "com.kurogame.mingchao";
    if (!strcmp(game->pref_key, "Game_CoC")) return "com.supercell.magic.china";
    return NULL;
}

// Strict NEVER-TOUCH safety list: never throttle, never alter priority.
static inline bool GMIsProtectedProcess(const char *name) {
    if (!name || !name[0]) return true;
    static const char *const kProtected[] = {
        "kernel_task", "launchd", "SpringBoard", "backboardd",
        "VirtualMac", "chargelimitd", "gamemoded", "ios-mcp",
        "WindowServer", "mediaserverd", "audiomxd", "wifid",
        "bluetoothd", "runningboardd", "assertiond", "pointeruid",
        "Preferences", "Sileo", "Dopamine",
    };
    for (size_t i = 0; i < sizeof(kProtected) / sizeof(kProtected[0]); i++) {
        if (strcasecmp(name, kProtected[i]) == 0 || strstr(name, kProtected[i]) != NULL) {
            return true;
        }
    }
    return false;
}

// Known noisy background indexing/analytics/sync daemons (safe to nice +20 while gaming).
static inline bool GMIsThrottleableHog(const char *name) {
    if (!name || !name[0]) return false;
    if (GMIsProtectedProcess(name)) return false;
    static const char *const kHogs[] = {
        "suggestd",
        "duetexpertd",
        "spotlightknowledged",
        "photoanalysisd",
        "mediaanalysisd",
        "cloudd",
        "bird",
        "backupd",
        "itunescloudd",
        "triald",
        "parsec-fbf",
        "proactived",
        "knowledge-agent",
        "mobileassetd",
        "searchpartyd",
        "icloudsubscriptionoptimizerd",
        "ContainerMetadataExtractor",
        "MobileDocumentsFileProvider",
        "mediaartworkd",
        "corespotlightd",
    };
    for (size_t i = 0; i < sizeof(kHogs) / sizeof(kHogs[0]); i++) {
        if (strcasecmp(name, kHogs[i]) == 0 || strstr(name, kHogs[i]) != NULL) {
            return true;
        }
    }
    return false;
}

static inline GMMode GMNormalizeMode(int raw) {
    if (raw == GM_MODE_OFF || raw == GM_MODE_AUTO || raw == GM_MODE_MANUAL) {
        return (GMMode)raw;
    }
    return GM_MODE_AUTO;
}

static inline bool GMShouldEngage(GMMode mode, bool has_foreground_game) {
    mode = GMNormalizeMode((int)mode);
    if (mode == GM_MODE_OFF) return false;
    if (mode == GM_MODE_MANUAL) return true;
    return has_foreground_game;
}

static inline const char *GMModeName(GMMode mode) {
    switch (mode) {
        case GM_MODE_OFF:    return "关闭";
        case GM_MODE_MANUAL: return "手动常开";
        default:             return "自动(游戏)";
    }
}

#endif
