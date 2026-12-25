#ifndef GM_RELEASE_H
#define GM_RELEASE_H

#define GM_VERSION "1.0.0"

#define GM_DOMAIN CFSTR("com.tony.gamemode")
#define GM_MOBILE_USER CFSTR("mobile")
#define GM_PREFS_PATH "/var/mobile/Library/Preferences/com.tony.gamemode.plist"
#define GM_PREFS_JB_PATH "/var/jb/var/mobile/Library/Preferences/com.tony.gamemode.plist"

#define GM_PREFS_CHANGED "com.tony.gamemode/preferences.changed"
#define GM_PING  "com.tony.gamemode.daemon.ping"
#define GM_PONG  "com.tony.gamemode.daemon.pong"
#define GM_STATE "com.tony.gamemode.daemon.state"
#define GM_COUNT "com.tony.gamemode.daemon.count"
#define GM_PID   "com.tony.gamemode.daemon.pid"

#define GM_LOG_DIR "/var/mobile/Library/Logs"
#define GM_LOG_PATH "/var/mobile/Library/Logs/gamemoded.log"
#define GM_LOG_OLD_PATH "/var/mobile/Library/Logs/gamemoded.log.1"
#define GM_STATUS_PLIST "/var/mobile/Library/Logs/gamemoded.status.plist"
#define GM_MAX_LOG_BYTES 65536

typedef enum {
    GM_MODE_OFF    = 0,
    GM_MODE_AUTO   = 1, // Automatically engage when an allowlisted game is in foreground
    GM_MODE_MANUAL = 2, // Always engaged until switched back to Auto or Off
} GMMode;

enum {
    GM_STATE_RUNNING    = 1ULL << 0,
    GM_STATE_ENGAGED    = 1ULL << 1,
    GM_STATE_GAME_BOOST = 1ULL << 2,
    GM_STATE_MODE_SHIFT = 8,
    GM_STATE_MODE_MASK  = 0x7ULL << 8,
};

#endif
