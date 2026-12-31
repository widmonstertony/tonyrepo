#pragma once
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import "GameModePrefs.h"

// Query installed, user-facing applications locally. Apple services and
// extensions cannot be selected, even by a stale preference.
@interface NSObject (GMWorkspace)
+ (id)defaultWorkspace;
- (NSArray *)allInstalledApplications;
- (NSString *)applicationType;
- (NSString *)applicationIdentifier;
- (NSNumber *)genreID;
- (NSString *)localizedName;
- (NSURL *)bundleURL;
@end

static inline BOOL GMReservedID(NSString *bid) {
    if (![bid isKindOfClass:NSString.class] || !bid.length || [bid hasPrefix:@"com.apple."] ||
        [bid.lowercaseString containsString:@"virtualmac"]) return YES;
    for (int i=0; i<GM_KNOWN_GAME_COUNT; i++) {
        const GMGameEntry *g=&kGMKnownGames[i];
        const char *alt=GMAlternateBundleID(g);
        if ([bid isEqualToString:@(g->bundle_id)] || (alt && [bid isEqualToString:@(alt)])) return YES;
    }
    return NO;
}

static inline BOOL GMGameGenre(id genre) {
    return ([genre isKindOfClass:NSNumber.class] && [genre isEqualToNumber:@6014]) ||
           ([genre isKindOfClass:NSString.class] && [genre isEqualToString:@"6014"]);
}

static inline BOOL GMIsStoreGame(id proxy, NSString *bid) {
    if ([proxy respondsToSelector:@selector(genreID)] && GMGameGenre([proxy genreID])) return YES;
    if (![proxy respondsToSelector:@selector(bundleURL)]) return NO;
    NSURL *bundle=[proxy bundleURL];
    if (!bundle.isFileURL || ![bundle.pathExtension isEqualToString:@"app"]) return NO;
    // Some mainland titles report gameCenterEnabled=NO. Use the App Store
    // genre, never the Game Center flag, display name or publisher prefix.
    NSURL *url=[bundle.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"iTunesMetadata.plist"];
    NSDictionary *metadata=[NSDictionary dictionaryWithContentsOfURL:url];
    return [bid isEqual:metadata[@"softwareVersionBundleId"]] && GMGameGenre(metadata[@"genreId"]);
}

static inline NSDictionary *GMCandidate(id proxy, NSDictionary *prefs) {
    if (![proxy respondsToSelector:@selector(applicationType)] ||
        ![[proxy applicationType] isEqual:@"User"]) return nil;
    NSString *bid=[proxy respondsToSelector:@selector(bundleIdentifier)] ? [proxy bundleIdentifier] : nil;
    if (!bid && [proxy respondsToSelector:@selector(applicationIdentifier)]) bid=[proxy applicationIdentifier];
    if (GMReservedID(bid)) return nil;
    NSString *key=[@"ExtraGame." stringByAppendingString:bid];
    id configured=prefs[key];
    BOOL automatic=GMIsStoreGame(proxy,bid);
    BOOL enabled=[configured respondsToSelector:@selector(boolValue)] ? [configured boolValue] : automatic;
    NSString *name=[proxy respondsToSelector:@selector(localizedName)] ? [proxy localizedName] : nil;
    if (![name isKindOfClass:NSString.class] || !name.length) name=bid;
    return @{@"id":bid,@"name":name,@"key":key,@"auto":@(automatic),@"on":@(enabled)};
}

static inline NSArray<NSDictionary *> *GMInstalledGames(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices",RTLD_LAZY|RTLD_LOCAL);
    });
    Class cls=objc_getClass("LSApplicationWorkspace");
    if (![cls respondsToSelector:@selector(defaultWorkspace)]) return @[];
    id workspace=[cls defaultWorkspace];
    if (![workspace respondsToSelector:@selector(allInstalledApplications)]) return @[];
    NSMutableArray *rows=[NSMutableArray array];
    NSDictionary *prefs=GMLoadFreshestDiskPrefs();
    for (id proxy in [workspace allInstalledApplications]) {
        @autoreleasepool {
            @try {
                NSDictionary *row=GMCandidate(proxy,prefs);
                if (row) [rows addObject:row];
            } @catch (NSException *e) { (void)e; } // App may be removed during enumeration.
        }
    }
    return [rows sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedStandardCompare:b[@"name"]];
    }];
}
