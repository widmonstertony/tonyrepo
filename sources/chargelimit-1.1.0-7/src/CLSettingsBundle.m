// Native PreferenceBundle for ChargeLimitControl 1.1.0.
// Pure two-level dyld4-safe Mach-O (ZERO -undefined dynamic_lookup): registers
// CLSettingsController : PSListController dynamically at load time.
// Brings iPadOS 18/26 Battery Health, live current/wattage bypass telemetry, and
// one-tap "Charge to 100% Once" override directly into Settings.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <notify.h>
#import <sys/sysctl.h>
#import "ChargeIOKit.h"
#import "ChargePolicy.h"
#import "Release.h"

typedef NS_ENUM(NSInteger, CLPSCellType) {
    CLPSGroupCell      = 0,
    CLPSTitleValueCell = 4,
    CLPSSliderCell     = 5,
    CLPSSwitchCell     = 6,
    CLPSSegmentCell    = 9,
    CLPSButtonCell     = 13,
};

@interface NSObject (CLPreferencesRuntime)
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

static inline void CLSpecSetProp(id spec, id val, NSString *key) {
    ((void (*)(id, SEL, id, id))objc_msgSend)(spec, sel_registerName("setProperty:forKey:"), val, key);
}

static const void *kCLLiveAssocKey = &kCLLiveAssocKey;
static const void *kCLSpecsAssocKey = &kCLSpecsAssocKey;

@interface CLSettingsLiveBox : NSObject {
@public
    CLBatterySnapshot snap;
    CLChargeConfig cfg;
    uint64_t dstate;
    uint64_t dpid;
    BOOL daemonRunning, checking;
    NSUInteger generation;
    char driverName[64];
    char model[64];
    char build[32];
}
@end

@implementation CLSettingsLiveBox
@end

static uint64_t CLReadNotifyU64(const char *name) {
    int token = -1;
    uint64_t val = 0;
    if (notify_register_check(name, &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &val);
        notify_cancel(token);
    }
    return val;
}

static BOOL CLQuickPingDaemon(uint64_t *stateOut, uint64_t *pidOut) {
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    int token = -1;
    if (notify_register_dispatch(CL_PONG, &token,
        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int t) {
            (void)t;
            dispatch_semaphore_signal(sem);
        }) != NOTIFY_STATUS_OK)
        return NO;
    if (notify_post(CL_PING) != NOTIFY_STATUS_OK) { notify_cancel(token); return NO; }
    long res = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 800 * NSEC_PER_MSEC));
    notify_cancel(token);
    uint64_t st = CLReadNotifyU64(CL_STATE);
    if (stateOut) *stateOut = st;
    if (pidOut) *pidOut = CLReadNotifyU64(CL_DAEMON_PID);
    return res == 0 && (st & CL_STATE_RUNNING) != 0;
}

static CLSettingsLiveBox *CLGetOrRefreshBox(id selfObj, BOOL forceRefresh) {
    CLSettingsLiveBox *box = objc_getAssociatedObject(selfObj, kCLLiveAssocKey);
    if (!box || forceRefresh) {
        if (!box) {
            box = [CLSettingsLiveBox new];
            objc_setAssociatedObject(selfObj, kCLLiveAssocKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        memset(&box->snap, 0, sizeof(box->snap));
        strlcpy(box->driverName, "-", sizeof(box->driverName));
        strlcpy(box->model, "unknown", sizeof(box->model));
        strlcpy(box->build, "unknown", sizeof(box->build));
        size_t ml = sizeof(box->model), bl = sizeof(box->build);
        sysctlbyname("hw.machine", box->model, &ml, NULL, 0);
        sysctlbyname("kern.osversion", box->build, &bl, NULL, 0);

        box->cfg = CLReadConfig();
        // A sleeping daemon or a slow IOKit read can outlast the first ping.
        // Never block Preferences or publish a reply belonging to a previous refresh.
        NSUInteger generation = ++box->generation;
        box->checking = YES;
        __weak id owner = selfObj;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            uint64_t state = 0, pid = 0;
            BOOL live = CLQuickPingDaemon(&state, &pid);
            if (!live) live = CLQuickPingDaemon(&state, &pid);
            dispatch_async(dispatch_get_main_queue(), ^{
                id controller = owner;
                if (!controller || box->generation != generation ||
                    objc_getAssociatedObject(controller, kCLLiveAssocKey) != box) return;
                box->checking = NO;
                box->daemonRunning = live;
                box->dstate = live ? state : 0;
                box->dpid = live ? pid : 0;
                [controller reloadSpecifiers];
            });
        });

        CLBatteryServiceList list;
        if (CLOpenBatteryServices(&list) > 0) {
            strlcpy(box->driverName, list.classes[0], sizeof(box->driverName));
            CLReadBatterySnapshot(&list, &box->snap);
            CLReleaseBatteryServices(&list);
        }
    }
    return box;
}

static void CLViewDidLoad(id selfObj, SEL _cmd) {
    struct objc_super sup = {
        .receiver = selfObj,
        .super_class = class_getSuperclass(object_getClass(selfObj)),
    };
    ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, _cmd);
    [(UIViewController *)selfObj setTitle:@"Charge Limit / 充电上限"];
}

static void CLViewWillAppear(id selfObj, SEL _cmd, BOOL animated) {
    struct objc_super sup = {
        .receiver = selfObj,
        .super_class = class_getSuperclass(object_getClass(selfObj)),
    };
    ((void (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&sup, _cmd, animated);
    CLGetOrRefreshBox(selfObj, YES);
    [selfObj reloadSpecifiers];
}

static id CLSpecifiers(id selfObj, SEL _cmd) {
    (void)_cmd;
    CLSettingsLiveBox *box = CLGetOrRefreshBox(selfObj, NO);
    Class psSpecCls = objc_getClass("PSSpecifier");
    if (!psSpecCls) return @[];

    NSMutableArray *list = [NSMutableArray array];

    // Group 1: iPadOS 18/26 Battery Health & Live Power Telemetry
    id healthGroup = [psSpecCls groupSpecifierWithName:@"电池健康与实时供电 / Battery Health"];
    NSString *healthFooter = [NSString stringWithFormat:
        @"机型 %s (%s) · 驱动 %s。旁路直供电时电流约 0 mA，电量读数可能随系统估算变化。",
        box->model, box->build, box->driverName];
    CLSpecSetProp(healthGroup, healthFooter, @"footerText");
    [list addObject:healthGroup];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"电池健康度（最大容量）"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readBatteryHealth:")
                                                 detail:Nil cell:CLPSTitleValueCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"循环次数 / 温度"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readCycleTemp:")
                                                 detail:Nil cell:CLPSTitleValueCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"当前电量 / 供电状态"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readChargeFlow:")
                                                 detail:Nil cell:CLPSTitleValueCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"实时电流 / 功率"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readCurrentPower:")
                                                 detail:Nil cell:CLPSTitleValueCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"外接充电器"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readAdapterInfo:")
                                                 detail:Nil cell:CLPSTitleValueCell edit:Nil]];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"守护进程 / 当前层级"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readDaemonState:")
                                                 detail:Nil cell:CLPSTitleValueCell edit:Nil]];

    // Group 2: Charge Limit Controls
    id ctrlGroup = [psSpecCls groupSpecifierWithName:@"充电上限设置 / Charge Limit"];
    CLSpecSetProp(ctrlGroup,
        @"电量显示可能滞后。原始容量有效时按两者较高值判断，充电时提前 1 个百分点停充，2 秒后核对电流。两者均降至回充线才恢复。部分 iPhone X 自动模式下，若接近充满的特征持续 3 分钟，可能提前停在 69% 等较低电量，本次回充线随之下调。自动模式保留外接供电，手动禁流可能影响配件识别。",
        @"footerText");
    [list addObject:ctrlGroup];

    id enableSpec = [psSpecCls preferenceSpecifierNamed:@"开启充电上限"
                                                 target:selfObj
                                                    set:sel_registerName("setEnabledVal:specifier:")
                                                    get:sel_registerName("readEnabledVal:")
                                                 detail:Nil cell:CLPSSwitchCell edit:Nil];
    [list addObject:enableSpec];

    [list addObject:[psSpecCls preferenceSpecifierNamed:@"当前限充策略"
                                                 target:selfObj set:NULL
                                                    get:sel_registerName("readPolicySummary:")
                                                 detail:Nil cell:CLPSTitleValueCell edit:Nil]];

    id limitSlider = [psSpecCls preferenceSpecifierNamed:@"停充上限 (%)"
                                                  target:selfObj
                                                     set:sel_registerName("setLimitVal:specifier:")
                                                     get:sel_registerName("readLimitVal:")
                                                  detail:Nil cell:CLPSSliderCell edit:Nil];
    CLSpecSetProp(limitSlider, @(50.0), @"min");
    CLSpecSetProp(limitSlider, @(95.0), @"max");
    CLSpecSetProp(limitSlider, @YES, @"showValue");
    CLSpecSetProp(limitSlider, @NO, @"isContinuous");
    [list addObject:limitSlider];

    id hystSlider = [psSpecCls preferenceSpecifierNamed:@"回充差值 (%)"
                                                 target:selfObj
                                                    set:sel_registerName("setHystVal:specifier:")
                                                    get:sel_registerName("readHystVal:")
                                                 detail:Nil cell:CLPSSliderCell edit:Nil];
    CLSpecSetProp(hystSlider, @(2.0), @"min");
    CLSpecSetProp(hystSlider, @(15.0), @"max");
    CLSpecSetProp(hystSlider, @YES, @"showValue");
    CLSpecSetProp(hystSlider, @NO, @"isContinuous");
    [list addObject:hystSlider];

    id methodSpec = [psSpecCls preferenceSpecifierNamed:@"停充模式"
                                                 target:selfObj
                                                    set:sel_registerName("setMethodVal:specifier:")
                                                    get:sel_registerName("readMethodVal:")
                                                 detail:Nil cell:CLPSSegmentCell edit:Nil];
    [methodSpec setValues:@[@(0), @(1), @(2), @(3)]
                   titles:@[@"自动", @"旁路", @"停充", @"禁流"]];
    [list addObject:methodSpec];

    // Group 3: Quick Actions (including iPadOS 18+ "Charge to 100% Once")
    id actGroup = [psSpecCls groupSpecifierWithName:@"快捷操作 / Quick Actions"];
    BOOL fullOnce = box->daemonRunning && (box->dstate & CL_STATE_FULL_ONCE) != 0;
    CLSpecSetProp(actGroup,
        fullOnce ? @"「本次临时充到 100%」生效中：充满 100% 或拔掉电源线后会自动恢复原上限。"
                 : @"出门前可点「本次临时充到 100%」临时放开上限一次，充满或拔线后自动恢复。",
        @"footerText");
    [list addObject:actGroup];

    NSString *fullBtnTitle = fullOnce
        ? @"取消临时充满（恢复充电上限）"
        : @"本次临时充到 100%";
    id fullBtn = [psSpecCls preferenceSpecifierNamed:fullBtnTitle
                                              target:selfObj set:NULL get:NULL
                                              detail:Nil cell:CLPSButtonCell edit:Nil];
    [fullBtn setButtonAction:sel_registerName("actionToggleFullOnce:")];
    CLSpecSetProp(fullBtn, @(!box->checking && box->daemonRunning), @"enabled");
    [list addObject:fullBtn];

    id refreshBtn = [psSpecCls preferenceSpecifierNamed:@"刷新实时电池数据"
                                                 target:selfObj set:NULL get:NULL
                                                 detail:Nil cell:CLPSButtonCell edit:Nil];
    [refreshBtn setButtonAction:sel_registerName("actionRefreshNow:")];
    [list addObject:refreshBtn];

    id resetBtn = [psSpecCls preferenceSpecifierNamed:@"复位充电状态（立即恢复充电）"
                                               target:selfObj set:NULL get:NULL
                                               detail:Nil cell:CLPSButtonCell edit:Nil];
    [resetBtn setButtonAction:sel_registerName("actionResetNow:")];
    [list addObject:resetBtn];

    NSArray *copy = [list copy];
    objc_setAssociatedObject(selfObj, kCLSpecsAssocKey, copy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    Ivar iv = class_getInstanceVariable(class_getSuperclass(object_getClass(selfObj)), "_specifiers");
    if (iv) {
        object_setIvar(selfObj, iv, copy);
    }
    return copy;
}

static id CLReadBatteryHealth(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    const CLBatterySnapshot *s = &CLGetOrRefreshBox(selfObj, NO)->snap;
    if (!s->valid) return @"读取失败";
    if (s->health_percent > 0.0) {
        return [NSString stringWithFormat:@"%.1f%% (%d/%d mAh)",
                s->health_percent, s->nominal_capacity_mah, s->design_capacity_mah];
    }
    return @"驱动未上报设计容量";
}

static id CLReadCycleTemp(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    const CLBatterySnapshot *s = &CLGetOrRefreshBox(selfObj, NO)->snap;
    if (!s->valid) return @"-";
    return [NSString stringWithFormat:@"%d 次 · %.1f°C", s->cycle_count, s->temperature_c];
}

static id CLReadChargeFlow(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    CLSettingsLiveBox *box = CLGetOrRefreshBox(selfObj, NO);
    const CLBatterySnapshot *s = &box->snap;
    if (!s->valid) return @"-";
    CLPowerFlowKind flow = CLClassifyPowerFlow(s);
    if (box->daemonRunning && (box->dstate & CL_STATE_FULL_ONCE)) {
        return [NSString stringWithFormat:@"%d%% · 临时充至100%%", s->capacity];
    }
    if (box->cfg.enabled && CLAtStopThreshold(box->cfg,s) && CLChargeStillFlowing(s))
        return [NSString stringWithFormat:@"%d%% · 尚未停充",s->capacity];
    return [NSString stringWithFormat:@"%d%% · %@", s->capacity, @(CLPowerFlowName(flow))];
}

static id CLReadCurrentPower(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    const CLBatterySnapshot *s = &CLGetOrRefreshBox(selfObj, NO)->snap;
    if (!s->valid) return @"-";
    if (!s->has_amperage) return @"等待电流读数";
    double watts = ((double)s->voltage_mv * (double)s->instant_amperage_ma) / 1000000.0;
    return [NSString stringWithFormat:@"%d mA · %.2f V (%.1f W)",
            s->instant_amperage_ma, s->voltage_mv / 1000.0, watts];
}

static id CLReadAdapterInfo(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    const CLBatterySnapshot *s = &CLGetOrRefreshBox(selfObj, NO)->snap;
    if (!s->valid) return @"-";
    if (!s->adapter_present) return @"未插电";
    if (s->adapter_watts > 0) {
        return [NSString stringWithFormat:@"%dW (%s)",
                s->adapter_watts, s->adapter_desc[0] ? s->adapter_desc : "AC"];
    }
    return s->adapter_desc[0] ? @(s->adapter_desc) : @"已接外接电源";
}

static id CLReadDaemonState(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    CLSettingsLiveBox *box = CLGetOrRefreshBox(selfObj, NO);
    if (box->checking) return @"正在检测…";
    if (!box->daemonRunning) return @"未收到响应，点刷新重试";
    CLControlMethod active = (CLControlMethod)((box->dstate & CL_STATE_METHOD_MASK) >> CL_STATE_METHOD_SHIFT);
    return [NSString stringWithFormat:@"运行中 %s · %@", CL_VERSION, @(CLMethodName(active))];
}

static id CLReadPolicySummary(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    CLSettingsLiveBox *box = CLGetOrRefreshBox(selfObj, NO);
    CLChargeConfig cfg = box->cfg;
    int resume = (int)((box->dstate >> CL_STATE_TAPER_SHIFT) & 0xff);
    if (box->daemonRunning && resume)
        return [NSString stringWithFormat:@"提前保护 · %d%% 回充", resume];
    return [NSString stringWithFormat:@"上限 %d%% / %d%% 回充",
            cfg.limit_percent, CLResumePercent(cfg)];
}

static id CLReadEnabledVal(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    return @(CLGetOrRefreshBox(selfObj, NO)->cfg.enabled);
}

static void CLApplyAndRefresh(id selfObj) {
    notify_post(CL_PREFS_CHANGED);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 450 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        CLGetOrRefreshBox(selfObj, YES);
        [selfObj reloadSpecifiers];
    });
}

static void CLSetEnabledVal(id selfObj, SEL _cmd, id val, id spec) {
    (void)_cmd; (void)spec;
    BOOL on = [val respondsToSelector:@selector(boolValue)] ? [val boolValue] : YES;
    CLSaveMobilePref(CFSTR("Enabled"), @(on));
    if (!on) notify_post(CL_RESET);
    CLApplyAndRefresh(selfObj);
}

static id CLReadLimitVal(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    return @(CLGetOrRefreshBox(selfObj, NO)->cfg.limit_percent);
}

static void CLSetLimitVal(id selfObj, SEL _cmd, id val, id spec) {
    (void)_cmd; (void)spec;
    int v = [val respondsToSelector:@selector(intValue)] ? (int)lround([val doubleValue]) : 80;
    if (v < 50) v = 50;
    if (v > 95) v = 95;
    CLSaveMobilePref(CFSTR("LimitPercent"), @(v));
    CLApplyAndRefresh(selfObj);
}

static id CLReadHystVal(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    return @(CLGetOrRefreshBox(selfObj, NO)->cfg.hysteresis);
}

static void CLSetHystVal(id selfObj, SEL _cmd, id val, id spec) {
    (void)_cmd; (void)spec;
    int v = [val respondsToSelector:@selector(intValue)] ? (int)lround([val doubleValue]) : 5;
    if (v < 2) v = 2;
    if (v > 15) v = 15;
    CLSaveMobilePref(CFSTR("Hysteresis"), @(v));
    CLApplyAndRefresh(selfObj);
}

static id CLReadMethodVal(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    return @((int)CLGetOrRefreshBox(selfObj, NO)->cfg.method);
}

static void CLSetMethodVal(id selfObj, SEL _cmd, id val, id spec) {
    (void)_cmd; (void)spec;
    int m = [val respondsToSelector:@selector(intValue)] ? [val intValue] : 0;
    if (m < 0 || m > 3) m = 0;
    CLSaveMobilePref(CFSTR("Method"), @(m));
    CLApplyAndRefresh(selfObj);
}

static void CLActionToggleFullOnce(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    notify_post(CL_FULL_ONCE);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 550 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        CLGetOrRefreshBox(selfObj, YES);
        [selfObj reloadSpecifiers];
    });
}

static void CLActionRefreshNow(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    CLGetOrRefreshBox(selfObj, YES);
    [selfObj reloadSpecifiers];
}

static void CLActionResetNow(id selfObj, SEL _cmd, id spec) {
    (void)_cmd; (void)spec;
    notify_post(CL_RESET);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 550 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        CLGetOrRefreshBox(selfObj, YES);
        [selfObj reloadSpecifiers];
    });
}

__attribute__((constructor)) static void CLRegisterSettingsController(void) {
    if (objc_getClass("CLSettingsController")) return;
    Class superCls = objc_getClass("PSListController");
    if (!superCls) {
        dlopen("/System/Library/PrivateFrameworks/Preferences.framework/Preferences", RTLD_NOW | RTLD_GLOBAL);
        superCls = objc_getClass("PSListController");
    }
    if (!superCls) return;
    Class cls = objc_allocateClassPair(superCls, "CLSettingsController", 0);
    if (!cls) return;

    class_addMethod(cls, @selector(viewDidLoad), (IMP)CLViewDidLoad, "v@:");
    class_addMethod(cls, @selector(viewWillAppear:), (IMP)CLViewWillAppear, "v@:B");
    class_addMethod(cls, sel_registerName("specifiers"), (IMP)CLSpecifiers, "@@:");
    class_addMethod(cls, sel_registerName("readBatteryHealth:"), (IMP)CLReadBatteryHealth, "@@:@");
    class_addMethod(cls, sel_registerName("readCycleTemp:"), (IMP)CLReadCycleTemp, "@@:@");
    class_addMethod(cls, sel_registerName("readChargeFlow:"), (IMP)CLReadChargeFlow, "@@:@");
    class_addMethod(cls, sel_registerName("readCurrentPower:"), (IMP)CLReadCurrentPower, "@@:@");
    class_addMethod(cls, sel_registerName("readAdapterInfo:"), (IMP)CLReadAdapterInfo, "@@:@");
    class_addMethod(cls, sel_registerName("readDaemonState:"), (IMP)CLReadDaemonState, "@@:@");
    class_addMethod(cls, sel_registerName("readPolicySummary:"), (IMP)CLReadPolicySummary, "@@:@");
    class_addMethod(cls, sel_registerName("readEnabledVal:"), (IMP)CLReadEnabledVal, "@@:@");
    class_addMethod(cls, sel_registerName("setEnabledVal:specifier:"), (IMP)CLSetEnabledVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readLimitVal:"), (IMP)CLReadLimitVal, "@@:@");
    class_addMethod(cls, sel_registerName("setLimitVal:specifier:"), (IMP)CLSetLimitVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readHystVal:"), (IMP)CLReadHystVal, "@@:@");
    class_addMethod(cls, sel_registerName("setHystVal:specifier:"), (IMP)CLSetHystVal, "v@:@@");
    class_addMethod(cls, sel_registerName("readMethodVal:"), (IMP)CLReadMethodVal, "@@:@");
    class_addMethod(cls, sel_registerName("setMethodVal:specifier:"), (IMP)CLSetMethodVal, "v@:@@");
    class_addMethod(cls, sel_registerName("actionToggleFullOnce:"), (IMP)CLActionToggleFullOnce, "v@:@");
    class_addMethod(cls, sel_registerName("actionRefreshNow:"), (IMP)CLActionRefreshNow, "v@:@");
    class_addMethod(cls, sel_registerName("actionResetNow:"), (IMP)CLActionResetNow, "v@:@");

    objc_registerClassPair(cls);
}
