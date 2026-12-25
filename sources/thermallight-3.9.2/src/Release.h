#ifndef TL_RELEASE_H
#define TL_RELEASE_H

#define TL_VERSION "3.9.2"
#define TL_VERSION_TAG "version=3.9.2"

#define TL_PING "com.codex.thermallight.core.3_9_2.ping"
#define TL_PONG "com.codex.thermallight.core.3_9_2.pong"
#define TL_RESET "com.codex.thermallight.core.3_9_2.reset"

#define TL_STATE "com.codex.thermallight.core.3_9_2.state"
#define TL_HOOKS "com.codex.thermallight.core.3_9_2.hooks"
#define TL_SAMPLE "com.codex.thermallight.core.3_9_2.sample"
#define TL_MAX_NITS "com.codex.thermallight.core.3_9_2.max_nits"
#define TL_COUNT_CLTM "com.codex.thermallight.core.3_9_2.count.cltm"
#define TL_COUNT_PROP "com.codex.thermallight.core.3_9_2.count.prop"
#define TL_COUNT_DYNSLIDER "com.codex.thermallight.core.3_9_2.count.dynslider"
#define TL_COUNT_CPMS "com.codex.thermallight.core.3_9_2.count.cpms"
#define TL_COUNT_CA "com.codex.thermallight.core.3_9_2.count.ca"

#define TL_PREFS "com.codex.thermallight/preferences.changed"
#define TL_DOMAIN CFSTR("com.codex.thermallight")

// State bitmask published on TL_STATE
enum {
    TL_STATE_LOADED   = 1ULL << 0,
    TL_STATE_ENABLED  = 1ULL << 1,
    TL_STATE_CRITICAL = 1ULL << 2,
    TL_STATE_DISPLAY  = 1ULL << 3,
    TL_STATE_CHANGED  = 1ULL << 4,
    TL_STATE_RESET_OK = 1ULL << 5,
};

// Installed hook coverage bitmask published on TL_HOOKS
enum {
    TL_HOOK_NATIVE_CLTM   = 1ULL << 0,
    TL_HOOK_BSI_PROPS     = 1ULL << 1,
    TL_HOOK_DISPLAY_MOD   = 1ULL << 2,
    TL_HOOK_BRIGHTNESS_CA = 1ULL << 3,
    TL_HOOK_CPMS_AGENT    = 1ULL << 4,
    TL_HOOK_EDR_SBIM      = 1ULL << 5,
    TL_HOOK_BLCONTROL     = 1ULL << 6,
};

#endif
