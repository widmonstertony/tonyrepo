#ifndef WM_RELEASE_H
#define WM_RELEASE_H

#define WM_VERSION "1.0.0"
#define WM_DOMAIN CFSTR("com.tony.wallpapermachine")
#define WM_PREFS_PATH "/var/mobile/Library/Preferences/com.tony.wallpapermachine.plist"
#define WM_PREFS_JB_PATH "/var/jb/var/mobile/Library/Preferences/com.tony.wallpapermachine.plist"
#define WM_PREFS_CHANGED "com.tony.wallpapermachine/preferences.changed"
#define WM_LIBRARY_DIR "/var/mobile/Media/WallpaperMachine"
#define WM_DEFAULT_WALLPAPER "00_Aurora_Live"

typedef enum {
    WM_TYPE_UNKNOWN = 0,
    WM_TYPE_VIDEO   = 1,
    WM_TYPE_WEB     = 2,
    WM_TYPE_SCENE   = 3,
} WMProjectType;

typedef enum {
    WM_FILL_ASPECT_FILL = 0, // Fill screen (default)
    WM_FILL_ASPECT_FIT  = 1, // Fit inside screen
} WMFillMode;

#endif
