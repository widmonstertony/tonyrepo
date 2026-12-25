#ifndef CL_RELEASE_H
#define CL_RELEASE_H

#define CL_VERSION "1.0.3"

#define CL_DOMAIN CFSTR("com.codex.chargelimit")
#define CL_MOBILE_USER CFSTR("mobile")
#define CL_PREFS_PATH "/var/mobile/Library/Preferences/com.codex.chargelimit.plist"
#define CL_PREFS_JB_PATH "/var/jb/var/mobile/Library/Preferences/com.codex.chargelimit.plist"

#define CL_PREFS_CHANGED "com.codex.chargelimit/preferences.changed"
#define CL_PING  "com.codex.chargelimit.daemon.ping"
#define CL_PONG  "com.codex.chargelimit.daemon.pong"
#define CL_RESET "com.codex.chargelimit.daemon.reset"
#define CL_STATE "com.codex.chargelimit.daemon.state"
#define CL_LAST_KR "com.codex.chargelimit.daemon.lastkr"
#define CL_DAEMON_PID "com.codex.chargelimit.daemon.pid"

#define CL_LOG_DIR "/var/mobile/Library/Logs"
#define CL_LOG_PATH "/var/mobile/Library/Logs/chargelimitd.log"
#define CL_LOG_OLD_PATH "/var/mobile/Library/Logs/chargelimitd.log.1"
#define CL_MAX_LOG_BYTES 65536

// Bit layout packed into CL_STATE (uint64_t)
enum {
    CL_STATE_RUNNING    = 1ULL << 0,
    CL_STATE_ENABLED    = 1ULL << 1,
    CL_STATE_INHIBITED  = 1ULL << 2,
    CL_STATE_BYPASS_OK  = 1ULL << 3,
    CL_STATE_SMART_BAT  = 1ULL << 4,
    CL_STATE_DLSYM_OK   = 1ULL << 5,
    CL_STATE_SINGLE_KEY = 1ULL << 6,
    // Active method encoded in bits 8..10 (0=auto, 1=predictive, 2=ischarging, 3=inflow)
    CL_STATE_METHOD_SHIFT = 8,
    CL_STATE_METHOD_MASK  = 0x7ULL << 8,
    // Limit encoded in bits 16..23, resume in bits 24..31
    CL_STATE_LIMIT_SHIFT  = 16,
    CL_STATE_RESUME_SHIFT = 24,
};

#endif
