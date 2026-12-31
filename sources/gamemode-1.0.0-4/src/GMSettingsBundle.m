// Native PreferenceBundle for Tony GameMode 1.0.0 (pure two-level dyld4-safe Mach-O).
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <sys/sysctl.h>
#import "GameModePolicy.h"
#import "GameModePrefs.h"
#import "GMInstalledGames.h"
#import "Release.h"

typedef NS_ENUM(NSInteger, GMPSCellType) {
    GMPSGroupCell      = 0,
    GMPSTitleValueCell = 4,
    GMPSSwitchCell     = 6,
    GMPSSegmentCell    = 9,
    GMPSButtonCell     = 13,
};

@interface NSObject (GMPreferencesRuntime)
+ (id)groupSpecifierWithName:(NSString *)name;
+ (id)preferenceSpecifierNamed:(NSString *)name
                        target:(id)target
                           set:(SEL)setter
                           get:(SEL)getter
                        detail:(Class)detail
                          cell:(NSInteger)cellType
                          edit:(Class)edit;
- (void)setButtonAction:(SEL)action;
- (void)setValues:(NSArray *)values titles:(NSArray *)titles;
- (void)reloadSpecifiers;
@end

static inline void GMSpecSetProp(id spec, id val, NSString *key) {
    ((void (*)(id, SEL, id, id))objc_msgSend)(spec, sel_registerName("setProperty:forKey:"), val, key);
}

static const void *kGMLiveKey = &kGMLiveKey;
static const void *kGMSpecsKey = &kGMSpecsKey;

@interface GMLiveBox : NSObject {
@public
    GMConfig cfg;
    uint64_t state;
    uint64_t throttledCount;
    uint64_t daemonPID;
    BOOL running;
    NSString *activeGame;
    NSArray<NSDictionary *> *installed;
    BOOL expandOthers;
    char model[64];
    char build[32];
}
@end
@implementation GMLiveBox @end

static uint64_t GMReadTokenU64(const char *name) {
    int token = -1;
    uint64_t v = 0;
    if (notify_register_check(name, &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &v);
        notify_cancel(token);
    }
    return v;
}

static BOOL GMQuickPing(uint64_t *stOut, uint64_t *cntOut, uint64_t *pidOut) {
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    int token = -1;
    if (notify_register_dispatch(GM_PONG, &token,
        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int t) {
            (void)t;
            dispatch_semaphore_signal(sem);
        }) != NOTIFY_STATUS_OK)
        return NO;
    notify_post(GM_PING);
    long r = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC));
    notify_cancel(token);
    uint64_t st = GMReadTokenU64(GM_STATE);
    if (stOut) *stOut = st;
    if (cntOut) *cntOut = GMReadTokenU64(GM_COUNT);
    if (pidOut) *pidOut = GMReadTokenU64(GM_PID);
    return r == 0 && (st & GM_STATE_RUNNING) != 0;
}

static GMLiveBox *GMGetBox(id selfObj, BOOL force) {
    GMLiveBox *box = objc_getAssociatedObject(selfObj, kGMLiveKey);
    if (!box || force) {
        if (!box) {
            box = [GMLiveBox new];
            objc_setAssociatedObject(selfObj, kGMLiveKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        strlcpy(box->model, "unknown", sizeof(box->model));
        strlcpy(box->build, "unknown", sizeof(box->build));
        size_t ml = sizeof(box->model), bl = sizeof(box->build);
        sysctlbyname("hw.machine", box->model, &ml, NULL, 0);
        sysctlbyname("kern.osversion", box->build, &bl, NULL, 0);
        box->cfg = GMReadConfig();
        box->installed = GMInstalledGames();
        box->running = GMQuickPing(&box->state, &box->throttledCount, &box->daemonPID);
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:@GM_STATUS_PLIST];
        box->activeGame = [info[@"ActiveGame"] isKindOfClass:[NSString class]] ? info[@"ActiveGame"] : @"";
    }
    return box;
}

static void GMViewDidLoad(id selfObj, SEL _cmd) {
    struct objc_super sup = { selfObj, class_getSuperclass(object_getClass(selfObj)) };
    ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, _cmd);
    [(UIViewController *)selfObj setTitle:@"Game Mode / 游戏模式"];
}

static void GMViewWillAppear(id selfObj, SEL _cmd, BOOL animated) {
    struct objc_super sup = { selfObj, class_getSuperclass(object_getClass(selfObj)) };
    ((void (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&sup, _cmd, animated);
    GMGetBox(selfObj, YES);
    [selfObj reloadSpecifiers];
}

static id GMSpecifiers(id selfObj, SEL _cmd) {
    (void)_cmd;
    GMLiveBox *box = GMGetBox(selfObj, NO);
    Class psSpecCls = objc_getClass("PSSpecifier");
    if (!psSpecCls) return @[];

    NSMutableArray *list = [NSMutableArray array];

    id stGroup = [psSpecCls groupSpecifierWithName:@"实时运行状态 / Game Mode Status"];
    NSString *stFooter = [NSString stringWithFormat:
        @"机型 %s (%s) · 移植 iPadOS 18/26 游戏模式：游玩时自动降级 suggestd / duetexpertd / spotlight / photoanalysisd 等后台高占用进程，绝不干预 VirtualMac / SpringBoard / backboardd。",
        box->model, box->build];
    GMSpecSetProp(stGroup, stFooter, @"footerText");
    [list addObject:stGroup];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"当前状态"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readStatusText:")
                                                 detail:Nil cell:GMPSTitleValueCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"已降级后台进程"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readThrottledText:")
                                                 detail:Nil cell:GMPSTitleValueCell edit:Nil]];

    id modeGroup = [psSpecCls groupSpecifierWithName:@"模式与调度 / Mode & Priority"];
    GMSpecSetProp(modeGroup, @"「自动」检测到下方勾选的游戏切到前台时自动开启，退出游戏后自动恢复原优先级；「手动常开」可随时压制后台噪点。", @"footerText");
    [list addObject:modeGroup];

    id modeSpec = [psSpecCls preferenceSpecifierNamed:@"运行模式"
                                               target:selfObj
                                                  set:sel_registerName("setModeVal:specifier:")
                                                  get:sel_registerName("readModeVal:")
                                               detail:Nil cell:GMPSSegmentCell edit:Nil];
    [modeSpec setValues:@[@(0), @(1), @(2)] titles:@[@"关闭", @"自动(游戏)", @"手动常开"]];
    [list addObject:modeSpec];

    id boostSpec = [psSpecCls preferenceSpecifierNamed:@"前台游戏 CPU 优先调度"
                                                target:selfObj
                                                   set:sel_registerName("setBoostVal:specifier:")
                                                   get:sel_registerName("readBoostVal:")
                                                detail:Nil cell:GMPSSwitchCell edit:Nil];
    [list addObject:boostSpec];

    id refBtn = [psSpecCls preferenceSpecifierNamed:@"刷新实时状态"
                                             target:selfObj set:NULL get:NULL
                                             detail:Nil cell:GMPSButtonCell edit:Nil];
    [refBtn setButtonAction:sel_registerName("actionRefresh:")];
    [list addObject:refBtn];

    id gamesGroup = [psSpecCls groupSpecifierWithName:@"自动触发游戏列表 / Monitored Games"];
    GMSpecSetProp(gamesGroup, @"星穹铁道、绝区零、鸣潮和部落冲突的国服与国际服共用各自的开关。原神两服可单独设置。", @"footerText");
    [list addObject:gamesGroup];
    for (int i = 0; i < GM_KNOWN_GAME_COUNT; i++) {
        id gSpec = [psSpecCls preferenceSpecifierNamed:@(kGMKnownGames[i].display_name)
                                                target:selfObj
                                                   set:sel_registerName("setGameToggle:specifier:")
                                                   get:sel_registerName("readGameToggle:")
                                                detail:Nil cell:GMPSSwitchCell edit:Nil];
        GMSpecSetProp(gSpec, @(kGMKnownGames[i].pref_key), @"gmPrefKey");
        GMSpecSetProp(gSpec, @(i), @"gmIndex");
        [list addObject:gSpec];
    }

    id extra=[psSpecCls groupSpecifierWithName:@"本机其他游戏"];
    GMSpecSetProp(extra, @"按 App Store 游戏分类自动识别。渠道服或未分类的游戏可展开下方列表手动开启。", @"footerText");
    [list addObject:extra];
    for (int pass=0;pass<2;pass++) {
        if (pass) {
            id toggle=[psSpecCls preferenceSpecifierNamed:box->expandOthers ? @"收起其他 App" : @"选择其他 App"
                target:selfObj set:NULL get:NULL detail:Nil cell:GMPSButtonCell edit:Nil];
            [toggle setButtonAction:sel_registerName("toggleOtherApps:")];
            [list addObject:toggle];
            if (!box->expandOthers) break;
        }
        for (NSDictionary *row in box->installed) {
            BOOL visible=[row[@"auto"] boolValue] || [row[@"on"] boolValue];
            if (visible != (pass==0)) continue;
            id spec=[psSpecCls preferenceSpecifierNamed:row[@"name"] target:selfObj
                    set:sel_registerName("setGameToggle:specifier:") get:sel_registerName("readGameToggle:")
                    detail:Nil cell:GMPSSwitchCell edit:Nil];
            GMSpecSetProp(spec,row[@"key"],@"gmPrefKey");
            GMSpecSetProp(spec,row[@"on"],@"gmEnabled");
            [list addObject:spec];
        }
    }

    NSArray *copy = [list copy];
    objc_setAssociatedObject(selfObj, kGMSpecsKey, copy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    Ivar iv = class_getInstanceVariable(class_getSuperclass(object_getClass(selfObj)), "_specifiers");
    if (iv) object_setIvar(selfObj, iv, copy);
    return copy;
}

static id GMReadStatusText(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    GMLiveBox *box = GMGetBox(selfObj, NO);
    if (!box->running) return @"守护进程未运行";
    if (box->state & GM_STATE_ENGAGED) {
        if (box->activeGame.length > 0) {
            return [NSString stringWithFormat:@"已激活 · %@", box->activeGame];
        }
        return @"已激活";
    }
    return [NSString stringWithFormat:@"待机 · %@", @(GMModeName(box->cfg.mode))];
}

static id GMReadThrottledText(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    GMLiveBox *box = GMGetBox(selfObj, NO);
    if (!box->running) return @"-";
    return [NSString stringWithFormat:@"%llu 个进程", (unsigned long long)box->throttledCount];
}

static void GMApplyAndReload(id selfObj) {
    notify_post(GM_PREFS_CHANGED);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 450 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        GMGetBox(selfObj, YES);
        [selfObj reloadSpecifiers];
    });
}

static id GMReadModeVal(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    return @((int)GMGetBox(selfObj, NO)->cfg.mode);
}

static void GMSetModeVal(id selfObj, SEL _cmd, id val, id spec) {
    (void)_cmd; (void)spec;
    int m = [val respondsToSelector:@selector(intValue)] ? [val intValue] : 1;
    GMSaveMobilePref(CFSTR("Mode"), @((int)GMNormalizeMode(m)));
    GMApplyAndReload(selfObj);
}

static id GMReadBoostVal(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    return @(GMGetBox(selfObj, NO)->cfg.boost_game_cpu);
}

static void GMSetBoostVal(id selfObj, SEL _cmd, id val, id spec) {
    (void)_cmd; (void)spec;
    BOOL on = [val respondsToSelector:@selector(boolValue)] ? [val boolValue] : YES;
    GMSaveMobilePref(CFSTR("BoostGameCPU"), @(on));
    GMApplyAndReload(selfObj);
}

static id GMReadGameToggle(id selfObj, SEL _cmd, id spec) {
    (void)_cmd;
    id idxObj = ((id (*)(id, SEL, id))objc_msgSend)(spec, sel_registerName("propertyForKey:"), @"gmIndex");
    int idx = [idxObj respondsToSelector:@selector(intValue)] ? [idxObj intValue] : -1;
    if (idx < 0 || idx >= GM_KNOWN_GAME_COUNT)
        return ((id (*)(id,SEL,id))objc_msgSend)(spec,sel_registerName("propertyForKey:"),@"gmEnabled") ?: @NO;
    return @(GMGetBox(selfObj, NO)->cfg.game_enabled[idx]);
}

static void GMSetGameToggle(id selfObj, SEL _cmd, id val, id spec) {
    (void)_cmd;
    id keyObj = ((id (*)(id, SEL, id))objc_msgSend)(spec, sel_registerName("propertyForKey:"), @"gmPrefKey");
    if (![keyObj isKindOfClass:[NSString class]]) return;
    BOOL on = [val respondsToSelector:@selector(boolValue)] ? [val boolValue] : YES;
    GMSaveMobilePref((__bridge CFStringRef)keyObj, @(on));
    GMApplyAndReload(selfObj);
}

static void GMToggleOtherApps(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    GMLiveBox *box=GMGetBox(selfObj,NO);
    box->expandOthers=!box->expandOthers;
    [selfObj reloadSpecifiers];
}

static void GMActionRefresh(id selfObj, SEL _cmd, id spec) {
    notify_post(GM_PREFS_CHANGED);
    (void)_cmd; (void)spec;
    GMGetBox(selfObj, YES);
    [selfObj reloadSpecifiers];
}

__attribute__((constructor)) static void GMRegisterSettingsController(void) {
    if (objc_getClass("GMSettingsController")) return;
    Class superCls = objc_getClass("PSListController");
    if (!superCls) {
        dlopen("/System/Library/PrivateFrameworks/Preferences.framework/Preferences", RTLD_NOW | RTLD_GLOBAL);
        superCls = objc_getClass("PSListController");
    }
    if (!superCls) return;
    Class cls = objc_allocateClassPair(superCls, "GMSettingsController", 0);
    if (!cls) return;

    class_addMethod(cls, @selector(viewDidLoad), (IMP)GMViewDidLoad, "v@:");
    class_addMethod(cls, @selector(viewWillAppear:), (IMP)GMViewWillAppear, "v@:B");
    class_addMethod(cls, sel_registerName("specifiers"), (IMP)GMSpecifiers, "@@:");
    class_addMethod(cls, sel_registerName("readStatusText:"), (IMP)GMReadStatusText, "@@:@");
    class_addMethod(cls, sel_registerName("readThrottledText:"), (IMP)GMReadThrottledText, "@@:@");
    class_addMethod(cls, sel_registerName("readModeVal:"), (IMP)GMReadModeVal, "@@:@");
    class_addMethod(cls, sel_registerName("setModeVal:specifier:"), (IMP)GMSetModeVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readBoostVal:"), (IMP)GMReadBoostVal, "@@:@");
    class_addMethod(cls, sel_registerName("setBoostVal:specifier:"), (IMP)GMSetBoostVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readGameToggle:"), (IMP)GMReadGameToggle, "@@:@");
    class_addMethod(cls, sel_registerName("setGameToggle:specifier:"), (IMP)GMSetGameToggle, "v@:@@");
    class_addMethod(cls, sel_registerName("actionRefresh:"), (IMP)GMActionRefresh, "v@:@");

    class_addMethod(cls,sel_registerName("toggleOtherApps:"),(IMP)GMToggleOtherApps,"v@:@");
    objc_registerClassPair(cls);
}
