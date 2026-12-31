#ifndef GM_PREFS_H
#define GM_PREFS_H

#import <Foundation/Foundation.h>
#import <sys/stat.h>
#import "GameModePolicy.h"
#import "Release.h"

typedef struct {
    GMMode mode;
    bool game_enabled[GM_KNOWN_GAME_COUNT];
    bool boost_game_cpu;
} GMConfig;

static inline NSDictionary *GMLoadFreshestDiskPrefs(void) {
    struct stat stStd, stJb;
    bool hasStd = (stat(GM_PREFS_PATH, &stStd) == 0);
    bool hasJb  = (stat(GM_PREFS_JB_PATH, &stJb) == 0);
    const char *primary = NULL, *secondary = NULL;
    if (hasStd && hasJb) {
        if (stJb.st_mtime > stStd.st_mtime) { primary = GM_PREFS_JB_PATH; secondary = GM_PREFS_PATH; }
        else { primary = GM_PREFS_PATH; secondary = GM_PREFS_JB_PATH; }
    } else if (hasStd) primary = GM_PREFS_PATH;
    else if (hasJb) primary = GM_PREFS_JB_PATH;

    NSMutableDictionary *merged = [NSMutableDictionary dictionary];
    if (secondary) {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:@(secondary)];
        if ([d isKindOfClass:[NSDictionary class]]) [merged addEntriesFromDictionary:d];
    }
    if (primary) {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:@(primary)];
        if ([d isKindOfClass:[NSDictionary class]]) [merged addEntriesFromDictionary:d];
    }
    return merged.count > 0 ? merged : nil;
}

static inline id GMCopyPrefValue(CFStringRef key, NSDictionary *disk) {
    if (disk) {
        id v = disk[(__bridge NSString *)key];
        if (v) return v;
    }
    CFPropertyListRef val = CFPreferencesCopyValue(key, GM_DOMAIN, GM_MOBILE_USER, kCFPreferencesAnyHost);
    if (val) return (__bridge_transfer id)val;
    val = CFPreferencesCopyAppValue(key, GM_DOMAIN);
    if (val) return (__bridge_transfer id)val;
    return nil;
}

static inline GMConfig GMReadConfig(void) {
    GMConfig cfg;
    cfg.mode = GM_MODE_AUTO;
    cfg.boost_game_cpu = true;
    for (int i = 0; i < GM_KNOWN_GAME_COUNT; i++) cfg.game_enabled[i] = true;

    CFPreferencesSynchronize(GM_DOMAIN, GM_MOBILE_USER, kCFPreferencesAnyHost);
    NSDictionary *disk = GMLoadFreshestDiskPrefs();

    id modeObj = GMCopyPrefValue(CFSTR("Mode"), disk);
    if ([modeObj respondsToSelector:@selector(intValue)]) {
        cfg.mode = GMNormalizeMode([modeObj intValue]);
    }
    id boostObj = GMCopyPrefValue(CFSTR("BoostGameCPU"), disk);
    if ([boostObj respondsToSelector:@selector(boolValue)]) {
        cfg.boost_game_cpu = [boostObj boolValue];
    }
    for (int i = 0; i < GM_KNOWN_GAME_COUNT; i++) {
        CFStringRef k = (__bridge CFStringRef)@(kGMKnownGames[i].pref_key);
        id gv = GMCopyPrefValue(k, disk);
        if ([gv respondsToSelector:@selector(boolValue)]) {
            cfg.game_enabled[i] = [gv boolValue];
        }
    }
    return cfg;
}

static inline BOOL GMSaveMobilePref(CFStringRef key, id value) {
    CFPreferencesSetValue(key, (__bridge CFPropertyListRef)value,
                          GM_DOMAIN, GM_MOBILE_USER, kCFPreferencesAnyHost);
    BOOL synced = CFPreferencesSynchronize(GM_DOMAIN, GM_MOBILE_USER, kCFPreferencesAnyHost) ? YES : NO;

    NSMutableDictionary *dict = [[NSDictionary dictionaryWithContentsOfFile:@GM_PREFS_PATH] mutableCopy]
                                ?: [NSMutableDictionary dictionary];
    dict[(__bridge NSString *)key] = value;
    BOOL wrote = [dict writeToFile:@GM_PREFS_PATH atomically:YES];
    if (wrote) chmod(GM_PREFS_PATH, 0644);
    return synced || wrote;
}

#endif
