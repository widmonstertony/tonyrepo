#ifndef MP_RELEASE_H
#define MP_RELEASE_H

#define MP_VERSION "1.0.0"
#define MP_DOMAIN CFSTR("com.tony.macpointer")
#define MP_MOBILE_USER CFSTR("mobile")
#define MP_PREFS_PATH "/var/mobile/Library/Preferences/com.tony.macpointer.plist"
#define MP_PREFS_JB_PATH "/var/jb/var/mobile/Library/Preferences/com.tony.macpointer.plist"
#define MP_PREFS_CHANGED "com.tony.macpointer/preferences.changed"

typedef enum {
    MP_STYLE_CLASSIC_BLACK = 0, // Black fill + crisp white border (macOS / iPadOS 26 default)
    MP_STYLE_CLASSIC_WHITE = 1, // White fill + crisp black border
} MPArrowStyle;

#endif
