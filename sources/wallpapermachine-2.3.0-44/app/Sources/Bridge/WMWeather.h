#pragma once
#import <Foundation/Foundation.h>
#include "SceneWallpaperBindings.h"

static inline NSDictionary * _Nullable WMWeatherSettings(NSString * _Nullable overrides) {
    if (!overrides.length || ![overrides containsString:@"_wmWeather"]) return nil;
    NSDictionary *prefs = [NSJSONSerialization JSONObjectWithData:[overrides dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if (![prefs isKindOfClass:NSDictionary.class] || ![prefs[@"_wmWeatherLayers"] isKindOfClass:NSString.class]) return nil;
    NSData *data = [prefs[@"_wmWeatherLayers"] dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *layers = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![layers isKindOfClass:NSDictionary.class] || ![prefs[@"_wmWeather"] isKindOfClass:NSString.class]) return nil;
    return @{@"mode":prefs[@"_wmWeather"], @"fog":layers[@"fog"] ?: @[], @"rain":layers[@"rain"] ?: @[]};
}

// Each choice controls authored particle layers only. An empty layer set
// releases the imported visibility values back to the scene.
static inline NSString * _Nonnull WMWeatherPhase(NSDictionary * _Nullable settings, NSTimeInterval now) {
    NSString *mode = settings[@"mode"];
    if (![mode isKindOfClass:NSString.class]) return @"original";
    if (![mode isEqualToString:@"cycle"]) return mode;
    NSMutableArray *states = [NSMutableArray arrayWithObject:@"clear"];
    if ([settings[@"fog"] isKindOfClass:NSArray.class] && [settings[@"fog"] count]) [states addObject:@"fog"];
    if ([settings[@"rain"] isKindOfClass:NSArray.class] && [settings[@"rain"] count]) [states addObject:@"rain"];
    return states[((NSUInteger)now / 30) % states.count];
}
static inline int WMApplyWeather(owe_scene_wallpaper * _Nonnull scene, NSDictionary * _Nullable settings,
                                NSString * _Nonnull phase) {
    NSMutableArray *rows = [NSMutableArray array];
    if (![phase isEqualToString:@"original"]) {
        if (![@[@"rain", @"fog", @"clear"] containsObject:phase]) return -1;
        for (NSString *key in @[@"rain", @"fog"]) {
            NSArray *ids = settings[key];
            if (![ids isKindOfClass:NSArray.class] || ids.count > 512) return -1;
            for (NSNumber *number in ids) {
                if (![number isKindOfClass:NSNumber.class]) return -1;
                [rows addObject:@[number, @([phase isEqualToString:key]), NSNull.null]];
            }
        }
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"version":@1, @"layers":rows} options:0 error:nil];
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return json ? owe_scene_wallpaper_apply_layer_state(scene, json.UTF8String) : -1;
}
