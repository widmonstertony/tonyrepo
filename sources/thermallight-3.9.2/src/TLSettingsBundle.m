// Native PreferenceBundle for ThermalLightControl 3.9.2.
// Displays live max full-blood nit (BLNitsCap / panel SDR & HDR max), current actual nit,
// hook status, interception counters, enable switch, and refresh/reset actions inside Settings.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <notify.h>
#import "Release.h"
#import "TLTelemetry.h"

typedef NS_ENUM(NSInteger, PSCellType) {
    PSGroupCell = 0,
    PSLinkCell = 1,
    PSLinkListCell = 2,
    PSListItemCell = 3,
    PSTitleValueCell = 4,
    PSSliderCell = 5,
    PSSwitchCell = 6,
    PSStaticTextCell = 7,
    PSEditTextCell = 8,
    PSSegmentCell = 9,
    PSGiantIconCell = 10,
    PSGiantCell = 11,
    PSSecureEditTextCell = 12,
    PSButtonCell = 13,
};

@interface PSSpecifier : NSObject
+ (instancetype)emptyGroupSpecifier;
+ (instancetype)groupSpecifierWithName:(NSString *)name;
+ (instancetype)preferenceSpecifierNamed:(NSString *)name
                                  target:(id)target
                                     set:(SEL)setter
                                     get:(SEL)getter
                                  detail:(Class)detail
                                    cell:(PSCellType)cellType
                                    edit:(Class)edit;
- (void)setProperty:(id)property forKey:(NSString *)key;
- (id)propertyForKey:(NSString *)key;
@property (nonatomic, assign) SEL buttonAction;
@end

@interface PSListController : UIViewController
- (void)reloadSpecifiers;
- (id)readPreferenceValue:(PSSpecifier *)specifier;
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier;
@end

@interface TLSettingsController : PSListController {
    TLLiveSnapshot _snap;
    BOOL _hasSnap;
}
@property (nonatomic, strong) NSArray *tlSpecifiers;
@end

@implementation TLSettingsController

- (void)refreshSnapshot {
    TLCollectLiveSnapshot(&_snap);
    _hasSnap = YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"ThermalLight / 满血亮度";
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshSnapshot];
    [self reloadSpecifiers];
}

- (NSArray *)specifiers {
    if (!_hasSnap) {
        [self refreshSnapshot];
    }
    NSMutableArray *list = [NSMutableArray array];

    // Group 1: Live Max Full-Blood Nit & Real-time Brightness
    PSSpecifier *liveGroup = [PSSpecifier groupSpecifierWithName:@"实时满血亮度 / Live Brightness"];
    NSString *liveFooter = [NSString stringWithFormat:
        @"机型 %s (%s) · 每次进入页面自动刷新，拉动亮度条后点下方「刷新实时亮度」可立即查看最新 nit。",
        _snap.model, _snap.build];
    [liveGroup setProperty:liveFooter forKey:@"footerText"];
    [list addObject:liveGroup];

    PSSpecifier *maxNitSpec = [PSSpecifier preferenceSpecifierNamed:@"当前最高满血上限"
                                                             target:self
                                                                set:NULL
                                                                get:@selector(readMaxFullNit:)
                                                             detail:Nil
                                                               cell:PSTitleValueCell
                                                               edit:Nil];
    [list addObject:maxNitSpec];

    PSSpecifier *panelNitSpec = [PSSpecifier preferenceSpecifierNamed:@"面板 SDR / 峰值上限"
                                                               target:self
                                                                  set:NULL
                                                                  get:@selector(readPanelCeiling:)
                                                               detail:Nil
                                                                 cell:PSTitleValueCell
                                                                 edit:Nil];
    [list addObject:panelNitSpec];

    PSSpecifier *curNitSpec = [PSSpecifier preferenceSpecifierNamed:@"当前屏幕实测亮度"
                                                             target:self
                                                                set:NULL
                                                                get:@selector(readCurrentNit:)
                                                             detail:Nil
                                                               cell:PSTitleValueCell
                                                               edit:Nil];
    [list addObject:curNitSpec];

    PSSpecifier *cbCapSpec = [PSSpecifier preferenceSpecifierNamed:@"CoreBrightness 上限"
                                                            target:self
                                                               set:NULL
                                                               get:@selector(readCoreBrightnessCap:)
                                                            detail:Nil
                                                              cell:PSTitleValueCell
                                                              edit:Nil];
    [list addObject:cbCapSpec];

    // Group 2: Core Status & Counters
    PSSpecifier *statusGroup = [PSSpecifier groupSpecifierWithName:@"核心运行状态 / Core Status"];
    NSString *statusFooter = _snap.core_loaded
        ? [NSString stringWithFormat:
            @"拦截统计：DynSlider %llu · CLTM %llu · CPMS %llu · 软硬限流 %llu · CA %llu",
            (unsigned long long)_snap.count_dynslider,
            (unsigned long long)_snap.count_cltm,
            (unsigned long long)_snap.count_cpms,
            (unsigned long long)_snap.count_prop,
            (unsigned long long)_snap.count_ca]
        : @"核心尚未加载：安装或升级后请先保存虚拟机（如有），再在 Dopamine 中手动重启用户空间（Reboot Userspace）。";
    [statusGroup setProperty:statusFooter forKey:@"footerText"];
    [list addObject:statusGroup];

    PSSpecifier *coreSpec = [PSSpecifier preferenceSpecifierNamed:@"核心状态"
                                                           target:self
                                                              set:NULL
                                                              get:@selector(readCoreStatus:)
                                                           detail:Nil
                                                             cell:PSTitleValueCell
                                                             edit:Nil];
    [list addObject:coreSpec];

    // Group 3: Controls
    PSSpecifier *ctrlGroup = [PSSpecifier groupSpecifierWithName:@"开关与操作 / Controls"];
    [ctrlGroup setProperty:@"仅放开亮度上限，保留系统 CPU/GPU 温控降频与临界安全保护。开关修改即时生效，无需重启。"
                    forKey:@"footerText"];
    [list addObject:ctrlGroup];

    PSSpecifier *enableSpec = [PSSpecifier preferenceSpecifierNamed:@"阻止温控降亮度"
                                                             target:self
                                                                set:@selector(setEnabledValue:specifier:)
                                                                get:@selector(readEnabledValue:)
                                                             detail:Nil
                                                               cell:PSSwitchCell
                                                               edit:Nil];
    [enableSpec setProperty:@"com.codex.thermallight" forKey:@"defaults"];
    [enableSpec setProperty:@"Enabled" forKey:@"key"];
    [enableSpec setProperty:@YES forKey:@"default"];
    [list addObject:enableSpec];

    PSSpecifier *refreshBtn = [PSSpecifier preferenceSpecifierNamed:@"刷新实时满血亮度"
                                                             target:self
                                                                set:NULL
                                                                get:NULL
                                                             detail:Nil
                                                               cell:PSButtonCell
                                                               edit:Nil];
    refreshBtn.buttonAction = @selector(actionRefreshNow:);
    [list addObject:refreshBtn];

    PSSpecifier *resetBtn = [PSSpecifier preferenceSpecifierNamed:@"立即重置亮度上限"
                                                           target:self
                                                              set:NULL
                                                              get:NULL
                                                           detail:Nil
                                                             cell:PSButtonCell
                                                             edit:Nil];
    resetBtn.buttonAction = @selector(actionResetCaps:);
    [list addObject:resetBtn];

    self.tlSpecifiers = [list copy];
    Ivar iv = class_getInstanceVariable([PSListController class], "_specifiers");
    if (iv) {
        object_setIvar(self, iv, self.tlSpecifiers);
    }
    return self.tlSpecifiers;
}

- (id)readMaxFullNit:(PSSpecifier *)specifier {
    (void)specifier;
    if (_snap.full_blood_max_nits > 0.0) {
        return [NSString stringWithFormat:@"%.1f nit", _snap.full_blood_max_nits];
    }
    return @"待核心加载";
}

- (id)readPanelCeiling:(PSSpecifier *)specifier {
    (void)specifier;
    if (_snap.core_loaded && _snap.core_sdr_max_nits > 0.0f) {
        if (_snap.core_hdr_max_nits > _snap.core_sdr_max_nits + 1.0f) {
            return [NSString stringWithFormat:@"%.0f / %.0f nit",
                    _snap.core_sdr_max_nits, _snap.core_hdr_max_nits];
        }
        return [NSString stringWithFormat:@"%.0f nit", _snap.core_sdr_max_nits];
    }
    if (_snap.has_primary_bl_cap) {
        return [NSString stringWithFormat:@"%.0f nit (驱动)", _snap.primary_bl_cap_nits];
    }
    return @"-";
}

- (id)readCurrentNit:(PSSpecifier *)specifier {
    (void)specifier;
    if (_snap.has_cb) {
        return [NSString stringWithFormat:@"%.1f nit (%.0f%%)",
                _snap.current_actual_nits, _snap.cb_brightness * 100.0];
    }
    return [NSString stringWithFormat:@"%.1f nit", _snap.current_actual_nits];
}

- (id)readCoreBrightnessCap:(PSSpecifier *)specifier {
    (void)specifier;
    if (!_snap.has_cb) return @"不可读";
    if (_snap.cb_nits_cap > 0.0 || _snap.cb_dyn_slider_cap > 0.0) {
        return [NSString stringWithFormat:@"Cap %.1f / Dyn %.1f",
                _snap.cb_nits_cap, _snap.cb_dyn_slider_cap];
    }
    return @"无室内压暗限制";
}

- (id)readCoreStatus:(PSSpecifier *)specifier {
    (void)specifier;
    if (_snap.core_loaded) {
        int active = TLCountActiveHooks(_snap.hooks_mask);
        return [NSString stringWithFormat:@"已加载 %s (%d/7 链路)", TL_VERSION, active];
    }
    return @"未加载";
}

- (id)readEnabledValue:(PSSpecifier *)specifier {
    (void)specifier;
    CFPreferencesAppSynchronize(TL_DOMAIN);
    CFPropertyListRef val = CFPreferencesCopyAppValue(CFSTR("Enabled"), TL_DOMAIN);
    if (!val) return @YES;
    id obj = (__bridge_transfer id)val;
    if ([obj respondsToSelector:@selector(boolValue)]) {
        return @([obj boolValue]);
    }
    return @YES;
}

- (void)setEnabledValue:(id)value specifier:(PSSpecifier *)specifier {
    (void)specifier;
    BOOL enabled = [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : YES;
    CFPreferencesSetAppValue(CFSTR("Enabled"),
                             enabled ? kCFBooleanTrue : kCFBooleanFalse,
                             TL_DOMAIN);
    CFPreferencesAppSynchronize(TL_DOMAIN);
    notify_post(TL_PREFS);
    if (enabled) {
        notify_post(TL_RESET);
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 350 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [self refreshSnapshot];
        [self reloadSpecifiers];
    });
}

- (void)actionRefreshNow:(PSSpecifier *)specifier {
    (void)specifier;
    [self refreshSnapshot];
    [self reloadSpecifiers];
}

- (void)actionResetCaps:(PSSpecifier *)specifier {
    (void)specifier;
    TLTriggerCapResetCommon();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [self refreshSnapshot];
        [self reloadSpecifiers];
    });
}

@end
