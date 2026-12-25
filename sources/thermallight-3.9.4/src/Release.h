#ifndef TL_RELEASE_H
#define TL_RELEASE_H

#define TL_VERSION "3.9.4"
#define TL_VERSION_TAG "version=3.9.4"

#define TL_PING "com.tony.thermallight.core.3_9_4.ping"
#define TL_PONG "com.tony.thermallight.core.3_9_4.pong"
#define TL_RESET "com.tony.thermallight.core.3_9_4.reset"

#define TL_STATE "com.tony.thermallight.core.3_9_4.state"
#define TL_HOOKS "com.tony.thermallight.core.3_9_4.hooks"
#define TL_SAMPLE "com.tony.thermallight.core.3_9_4.sample"
#define TL_MAX_NITS "com.tony.thermallight.core.3_9_4.max_nits"
#define TL_COUNT_CLTM "com.tony.thermallight.core.3_9_4.count.cltm"
#define TL_COUNT_PROP "com.tony.thermallight.core.3_9_4.count.prop"
#define TL_COUNT_DYNSLIDER "com.tony.thermallight.core.3_9_4.count.dynslider"
#define TL_COUNT_CPMS "com.tony.thermallight.core.3_9_4.count.cpms"
#define TL_COUNT_CA "com.tony.thermallight.core.3_9_4.count.ca"

#define TL_PREFS "com.tony.thermallight/preferences.changed"
#define TL_DOMAIN CFSTR("com.tony.thermallight")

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
