#pragma once
#import "Release.h"
// Rootless preferences may contain a newer, partial copy of an older domain.
// The settings pane writes the canonical plist. Resolve each key independently.
static inline NSDictionary *WBPrefsSnapshot(void) {
    NSDictionary *standard=[NSDictionary dictionaryWithContentsOfFile:@WB_PREFS_PATH];
    NSDictionary *mirror=[NSDictionary dictionaryWithContentsOfFile:@WB_PREFS_JB_PATH];
    if (!mirror.count) return standard;
    if (!standard.count) return mirror;
    NSMutableDictionary *merged=[mirror mutableCopy];
    [merged addEntriesFromDictionary:standard];
    return merged;
}
static inline id WBPrefValue(NSDictionary *disk, NSString *key) {
    if (disk[key]) return disk[key];
    return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,WB_DOMAIN));
}
