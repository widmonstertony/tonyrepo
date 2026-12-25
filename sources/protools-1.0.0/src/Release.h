#ifndef PT_RELEASE_H
#define PT_RELEASE_H

#define PT_VERSION "1.0.0"
#define PT_DOMAIN CFSTR("com.tony.protools")
#define PT_PREFS_PATH "/var/mobile/Library/Preferences/com.tony.protools.plist"
#define PT_PREFS_JB_PATH "/var/jb/var/mobile/Library/Preferences/com.tony.protools.plist"
#define PT_PREFS_CHANGED "com.tony.protools/preferences.changed"

typedef enum {
    PT_FPS_AUTO = 0,
    PT_FPS_60   = 1,
    PT_FPS_120  = 2,
} PTFrameRateMode;

typedef enum {
    PT_MIC_AUTO     = 0,
    PT_MIC_BUILTIN  = 1,
    PT_MIC_HEADSET  = 2,
    PT_MIC_USB      = 3,
} PTAudioInputMode;

#endif
