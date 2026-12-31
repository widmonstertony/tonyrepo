#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/IOMessage.h>
#import <dispatch/dispatch.h>
#import <notify.h>
#import <signal.h>
#import <sys/stat.h>
#import <unistd.h>
#import <stdio.h>
#import <string.h>
#import <time.h>
#import <sys/sysctl.h>
#import "ChargeIOKit.h"
#import "ChargePolicy.h"
#import "Release.h"

static dispatch_queue_t CLQueue = NULL;
static CLBatteryServiceList CLServices;
static IONotificationPortRef CLNotifyPort = NULL;
static io_object_t CLInterestNotifs[CL_MAX_BATTERY_SERVICES];
static int CLInterestCount = 0;

static CLChargeConfig CLConfig;
static CLPolicyState CLState = { .inhibited = false, .active_method = CL_METHOD_PREDICTIVE, .charge_to_full_once = false };
static bool CLVerifyPending = false;
static CLTaperState CLTaper;
static bool CLTaperSupported;
static void CLUpdateTaper(CLBatterySnapshot *snap) {
    CLObserveTaper(&CLTaper, snap, CLConfig, &CLState, CLTaperSupported,
                   clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1000000ULL);
}
static bool CLNearPending = false;
static unsigned CLVerifyGeneration = 0;
static void CLCancelVerify(void) { ++CLVerifyGeneration; CLVerifyPending=false; }
static void CLEvaluateNow(const char *reason);
static void CLWatchNearLimit(const CLBatterySnapshot *snap) {
    if (CLNearPending || !CLShouldPollSoon(CLConfig,snap,&CLState)) return;
    CLNearPending=true;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2*NSEC_PER_SEC), CLQueue, ^{
        @autoreleasepool { CLNearPending=false; CLEvaluateNow("near-limit"); }
    });
}
static uint32_t CLLastWriteKR = 0;
static int CLStateToken = -1;
static int CLLastKRToken = -1;
static int CLPidToken = -1;
static NSString *CLLastLogKey = nil;

static void CLLogMessage(NSString *msg) {
    mkdir(CL_LOG_DIR, 0755);
    struct stat st;
    if (stat(CL_LOG_PATH, &st) == 0 && st.st_size >= CL_MAX_LOG_BYTES) {
        rename(CL_LOG_PATH, CL_LOG_OLD_PATH);
    }
    FILE *fp = fopen(CL_LOG_PATH, "a");
    if (!fp) return;
    time_t now = time(NULL);
    struct tm tmNow;
    localtime_r(&now, &tmNow);
    char ts[32];
    strftime(ts, sizeof(ts), "%Y-%m-%d %H:%M:%S", &tmNow);
    fprintf(fp, "[%s] %s\n", ts, msg.UTF8String);
    fclose(fp);
    chmod(CL_LOG_PATH, 0644);
}

static void CLLogStateOnce(NSString *key, NSString *msg) {
    if (CLLastLogKey && [CLLastLogKey isEqualToString:key]) return;
    CLLastLogKey = [key copy];
    CLLogMessage(msg);
}

static NSString *CLFormatServiceKRs(const CLBatteryServiceList *list) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (int i = 0; i < list->count; i++) {
        [parts addObject:[NSString stringWithFormat:@"%s=0x%x", list->classes[i], (unsigned)list->last_kr[i]]];
    }
    return [parts componentsJoinedByString:@","];
}

static void CLPublishState(const CLBatterySnapshot *snap) {
    if (CLStateToken < 0) return;
    uint64_t packed = CL_STATE_RUNNING;
    if (CLConfig.enabled) packed |= CL_STATE_ENABLED;
    if (CLStopConfirmed(snap, &CLState) && CLLastWriteKR==KERN_SUCCESS) packed |= CL_STATE_INHIBITED;
    if (CLServices.has_smart_battery) packed |= CL_STATE_SMART_BAT;
    if (CLHasIOKitWriterSymbol()) packed |= CL_STATE_DLSYM_OK;
    if (CLServices.used_single_key) packed |= CL_STATE_SINGLE_KEY;
    if (CLState.charge_to_full_once) packed |= CL_STATE_FULL_ONCE;
    if (snap && snap->valid && !CLChargeStillFlowing(snap) && CLClassifyPowerFlow(snap) == CL_FLOW_BYPASS)
        packed |= CL_STATE_BYPASS_OK;
    packed |= (((uint64_t)(CLState.active_method & 0x7)) << CL_STATE_METHOD_SHIFT);
    packed |= (((uint64_t)(CLConfig.limit_percent & 0xFF)) << CL_STATE_LIMIT_SHIFT);
    packed |= (((uint64_t)(CLResumePercent(CLConfig) & 0xFF)) << CL_STATE_RESUME_SHIFT);
    packed |= ((uint64_t)CLTaper.resume << CL_STATE_TAPER_SHIFT);
    notify_set_state(CLStateToken, packed);
    if (CLLastKRToken >= 0) {
        notify_set_state(CLLastKRToken, (uint64_t)CLLastWriteKR);
    }
    if (CLPidToken >= 0) {
        notify_set_state(CLPidToken, (uint64_t)getpid());
    }
}

static NSString *CLGaugeLog(const CLBatterySnapshot *s) {
    return [NSString stringWithFormat:@"raw=%dmAh rawMax=%d nominal=%d guard=%.2f%% mV=%d target=%d request=%dmA taperResume=%d",
            s->raw_current_capacity_mah, s->raw_max_capacity_mah,
            s->nominal_capacity_mah, CLGuardLevel(s) / 100.0, s->voltage_mv,
            s->target_mv, s->requested_ma, s->taper_resume];
}

static void CLScheduleVerifyCheck(void);

static kern_return_t CLApplyInhibitWithErrorEscalation(const char *reason, const CLBatterySnapshot *snap) {
    CLState.active_method = CLInitialMethodForConfig(CLConfig, CLState.active_method);
    kern_return_t kr = CLWriteInhibit(&CLServices, CLState.active_method);
    while (kr != KERN_SUCCESS && CLConfig.method == CL_METHOD_AUTO) {
        if (CLState.active_method == CL_METHOD_PREDICTIVE) {
            CLLogMessage([NSString stringWithFormat:
                @"Tier 1 Predictive failed ([%@]); escalating to Tier 2 IsCharging",
                CLFormatServiceKRs(&CLServices)]);
            CLState.active_method = CL_METHOD_ISCHARGING;
        } else {
            break;
        }
        kr = CLWriteInhibit(&CLServices, CLState.active_method);
    }
    CLLastWriteKR = (uint32_t)kr;
    NSString *key = [NSString stringWithFormat:@"inhibit:%d:%d:%x:%d",
                     (int)CLState.active_method, CLGuardLevel(snap) >= CLConfig.limit_percent * 100,
                     kr, CLServices.used_single_key ? 1 : 0];
    CLLogStateOnce(key, [NSString stringWithFormat:
        @"Inhibit (%s) cap=%d%% limit=%d%% method=%@ kr=0x%x [%@] single=%d chg=%d ext=%d amp=%dmA %@",
        reason, snap->capacity, CLConfig.limit_percent, @(CLMethodName(CLState.active_method)),
        kr, CLFormatServiceKRs(&CLServices), CLServices.used_single_key ? 1 : 0,
        snap->is_charging ? 1 : 0, snap->external_connected ? 1 : 0, snap->instant_amperage_ma, CLGaugeLog(snap)]);
    return kr;
}

static void CLEvaluateNow(const char *reason) {
    if (CLServices.count == 0) {
        CLOpenBatteryServices(&CLServices);
        if (CLServices.count == 0) {
            CLLogStateOnce(@"no_service", @"No IOPMPowerSource or AppleSmartBattery service found");
            CLPublishState(NULL);
            return;
        }
    }

    CLBatterySnapshot snap;
    if (!CLReadBatterySnapshot(&CLServices, &snap)) {
        CLPublishState(NULL);
        return;
    }

    CLUpdateTaper(&snap);
    CLWatchNearLimit(&snap);
    bool wasInhibited = CLState.inhibited;
    CLControlMethod previous = CLState.active_method;
    CLChargeAction action = CLEvaluateChargePolicy(CLConfig, &snap, &CLState);
    if (!CLState.inhibited || previous!=CLState.active_method) CLCancelVerify();
    // Retry a failed release even when the driver does not echo its latch.
    if (action == CL_ACTION_NONE && !CLState.inhibited && CLLastWriteKR != KERN_SUCCESS &&
        snap.adapter_present && CLCanResume(CLConfig, &snap) && !CLChargeStillFlowing(&snap))
        action = CL_ACTION_ALLOW_CHARGE;
    if (action == CL_ACTION_NONE && CLState.inhibited && snap.adapter_present &&
        CLLastWriteKR != KERN_SUCCESS) action = CL_ACTION_INHIBIT_CHARGE;
    if (action == CL_ACTION_INHIBIT_CHARGE) {
        // Avoid hammering the PMU during the verification window on rapid IOKit bursts.
        bool force = (strcmp(reason, "prefs") == 0 || strcmp(reason, "startup") == 0);
        if (wasInhibited && CLVerifyPending && !force) {
            CLPublishState(&snap);
            return;
        }
        CLApplyInhibitWithErrorEscalation(reason, &snap);
        // Even a failed final write needs a measured retry.
        CLScheduleVerifyCheck();
    } else if (action == CL_ACTION_ALLOW_CHARGE) {
        kern_return_t kr = CLResetCharging(&CLServices);
        CLLastWriteKR = (uint32_t)kr;
        NSString *key = [NSString stringWithFormat:@"allow:%d:%x", CLConfig.enabled ? 1 : 0, kr];
        CLLogStateOnce(key, [NSString stringWithFormat:
            @"Allow charging (%s) cap=%d%% enabled=%d kr=0x%x [%@] %@",
            reason, snap.capacity, CLConfig.enabled ? 1 : 0, kr, CLFormatServiceKRs(&CLServices), CLGaugeLog(&snap)]);
    } else {
        NSString *key = [NSString stringWithFormat:@"steady:%d:%d:%d:%d:%d:%d:%d",
                         CLConfig.enabled ? 1 : 0, CLState.inhibited ? 1 : 0,
                         snap.adapter_present ? 1 : 0, (int)CLClassifyPowerFlow(&snap),
                         (int)CLState.active_method, snap.capacity, CLGuardLevel(&snap)/100];
        CLLogStateOnce(key, [NSString stringWithFormat:
            @"Steady (%s) drv=%s(+%d) cap=%d%% limit=%d%% resume=%d%% flow=%@ chg=%d ext=%d amp=%dmA method=%@ %@",
            reason, CLServices.classes[0], CLServices.count - 1, snap.capacity,
            CLConfig.limit_percent, CLResumePercent(CLConfig),
            @(CLPowerFlowName(CLClassifyPowerFlow(&snap))),
            snap.is_charging ? 1 : 0, snap.external_connected ? 1 : 0,
            snap.instant_amperage_ma, @(CLMethodName(CLState.active_method)), CLGaugeLog(&snap)]);
    }

    CLPublishState(&snap);
}

static void CLScheduleVerifyCheck(void) {
    if (CLVerifyPending) return;
    CLVerifyPending = true;
    const unsigned generation=++CLVerifyGeneration;
    const CLControlMethod method=CLState.active_method;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2*NSEC_PER_SEC), CLQueue, ^{
        @autoreleasepool {
            if (generation!=CLVerifyGeneration) return;
            CLVerifyPending=false;
            if (!CLConfig.enabled || !CLState.inhibited || CLState.charge_to_full_once ||
                method!=CLState.active_method) return;
            CLBatterySnapshot snap;
            if (!CLReadBatterySnapshot(&CLServices,&snap)) {CLPublishState(NULL);return;}
            CLUpdateTaper(&snap);
            if (CLCanResume(CLConfig, &snap) || (!snap.adapter_present && method!=CL_METHOD_INFLOW)) {
                CLEvaluateNow("verify-policy");
                return;
            }
            if (CLHandleVerifyResult(CLConfig,&snap,&CLState)) {
                CLApplyInhibitWithErrorEscalation("verify-escalate",&snap);
                CLScheduleVerifyCheck();
            } else if (!CLStopConfirmed(&snap,&CLState) || CLLastWriteKR!=KERN_SUCCESS) {
                CLLogStateOnce(@"stop-unconfirmed",[NSString stringWithFormat:
                    @"Stop unconfirmed cap=%d%% chg=%d hasAmp=%d amp=%dmA raw=%dmAh kr=0x%x",
                    snap.capacity,snap.is_charging,snap.has_amperage,snap.instant_amperage_ma,
                    snap.raw_current_capacity_mah,CLLastWriteKR]);
                // No higher tier or manually selected method. Rate limit
                // repeated commands, re-read policy before each retry.
                CLVerifyPending=true;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3*NSEC_PER_SEC),CLQueue,^{
                    @autoreleasepool {
                        if (generation!=CLVerifyGeneration) return;
                        CLVerifyPending=false;
                        CLEvaluateNow("retry");
                    }
                });
            } else {
                CLLogStateOnce([NSString stringWithFormat:@"verified:%d:%d",snap.capacity,method],
                    [NSString stringWithFormat:@"Stop verified cap=%d%% chg=%d ext=%d amp=%dmA %@ method=%@",
                     snap.capacity,snap.is_charging,snap.external_connected,snap.instant_amperage_ma,
                     CLGaugeLog(&snap),@(CLMethodName(method))]);
            }
            CLPublishState(&snap);
        }
    });
}

static void CLBatteryInterestCallback(void *refcon, io_service_t service,
                                      uint32_t messageType, void *messageArgument) {
    (void)refcon; (void)service; (void)messageType; (void)messageArgument;
    @autoreleasepool {
        CLEvaluateNow("iokit");
    }
}

static void CLShutdownCleanly(int sig) {
    if (CLServices.count > 0) {
        CLResetCharging(&CLServices);
    }
    CLLogMessage([NSString stringWithFormat:@"chargelimitd exiting on signal %d; charging restored", sig]);
    if (CLStateToken >= 0) {
        notify_set_state(CLStateToken, 0);
    }
    if (CLPidToken >= 0) {
        notify_set_state(CLPidToken, 0);
    }
    exit(0);
}

int main(int argc, char **argv) {
    (void)argc; (void)argv;
    @autoreleasepool {
        CLQueue = dispatch_queue_create("com.tony.chargelimit.daemon", DISPATCH_QUEUE_SERIAL);
        CLConfig = CLReadConfig();
        char model[64] = {0};
        size_t size = sizeof(model);
        CLTaperSupported = sysctlbyname("hw.machine", model, &size, NULL, 0) == 0 &&
                           strcmp(model, "iPhone10,6") == 0;
        CLState.active_method = CLInitialMethodForConfig(CLConfig, CL_METHOD_PREDICTIVE);

        notify_register_check(CL_STATE, &CLStateToken);
        notify_register_check(CL_LAST_KR, &CLLastKRToken);
        notify_register_check(CL_DAEMON_PID, &CLPidToken);

        signal(SIGTERM, SIG_IGN);
        signal(SIGINT, SIG_IGN);
        dispatch_source_t sigTerm = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, CLQueue);
        dispatch_source_set_event_handler(sigTerm, ^{ CLShutdownCleanly(SIGTERM); });
        dispatch_resume(sigTerm);
        dispatch_source_t sigInt = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0, CLQueue);
        dispatch_source_set_event_handler(sigInt, ^{ CLShutdownCleanly(SIGINT); });
        dispatch_resume(sigInt);

        CLOpenBatteryServices(&CLServices);
        NSMutableArray<NSString *> *clsList = [NSMutableArray array];
        for (int i = 0; i < CLServices.count; i++) {
            [clsList addObject:@(CLServices.classes[i])];
        }
        CLLogMessage([NSString stringWithFormat:
            @"chargelimitd %s started pid=%d uid=%u dlsym=%d drivers=[%@] enabled=%d limit=%d%% resume=%d%% method=%@",
            CL_VERSION, (int)getpid(), (unsigned)geteuid(), CLHasIOKitWriterSymbol() ? 1 : 0,
            [clsList componentsJoinedByString:@","],
            CLConfig.enabled ? 1 : 0, CLConfig.limit_percent, CLResumePercent(CLConfig),
            @(CLMethodName(CLConfig.method))]);

        if (CLServices.count > 0) {
            CLNotifyPort = IONotificationPortCreate(kIOMainPortDefault);
            if (CLNotifyPort) {
                IONotificationPortSetDispatchQueue(CLNotifyPort, CLQueue);
                for (int i = 0; i < CLServices.count; i++) {
                    io_object_t notif = IO_OBJECT_NULL;
                    if (IOServiceAddInterestNotification(CLNotifyPort, CLServices.services[i],
                                                         kIOGeneralInterest,
                                                         CLBatteryInterestCallback, NULL, &notif) == KERN_SUCCESS &&
                        notif != IO_OBJECT_NULL) {
                        CLInterestNotifs[CLInterestCount++] = notif;
                    }
                }
            }
        }

        int prefsToken = -1;
        notify_register_dispatch(CL_PREFS_CHANGED, &prefsToken, CLQueue, ^(int token) {
            (void)token;
            @autoreleasepool {
                CLCancelVerify();
                CLChargeConfig next = CLReadConfig();
                if (next.method != CLConfig.method) {
                    if (CLState.active_method == CL_METHOD_INFLOW && CLServices.count > 0) {
                        CLResetCharging(&CLServices);
                    }
                    CLState.active_method = CLInitialMethodForConfig(next, CL_METHOD_AUTO);
                    CLState.inhibited = false;
                }
                if (next.limit_percent != CLConfig.limit_percent ||
                    next.hysteresis != CLConfig.hysteresis || next.method != CLConfig.method ||
                    next.enabled != CLConfig.enabled) CLTaper = (CLTaperState){0};
                CLConfig = next;
                CLLogMessage([NSString stringWithFormat:
                    @"Prefs updated: enabled=%d limit=%d%% resume=%d%% method=%@",
                    CLConfig.enabled ? 1 : 0, CLConfig.limit_percent,
                    CLResumePercent(CLConfig), @(CLMethodName(CLConfig.method))]);
                CLEvaluateNow("prefs");
            }
        });

        int pingToken = -1;
        notify_register_dispatch(CL_PING, &pingToken, CLQueue, ^(int token) {
            (void)token;
            @autoreleasepool {
                CLBatterySnapshot snap;
                if (CLReadBatterySnapshot(&CLServices, &snap)) {
                    CLPublishState(&snap);
                } else {
                    CLPublishState(NULL);
                }
                notify_post(CL_PONG);
            }
        });

        int resetToken = -1;
        notify_register_dispatch(CL_RESET, &resetToken, CLQueue, ^(int token) {
            (void)token;
            @autoreleasepool {
                CLCancelVerify();
                CLState.inhibited = false;
                CLState.charge_to_full_once = false;
                if (CLServices.count > 0) {
                    CLLastWriteKR = (uint32_t)CLResetCharging(&CLServices);
                }
                CLLogMessage([NSString stringWithFormat:
                    @"Manual reset requested; charging restored kr=0x%x", CLLastWriteKR]);
                CLBatterySnapshot snap;
                CLPublishState(CLReadBatterySnapshot(&CLServices, &snap) ? &snap : NULL);
            }
        });

        int fullOnceToken = -1;
        notify_register_dispatch(CL_FULL_ONCE, &fullOnceToken, CLQueue, ^(int token) {
            (void)token;
            @autoreleasepool {
                CLCancelVerify();
                CLState.charge_to_full_once = !CLState.charge_to_full_once;
                CLLogMessage([NSString stringWithFormat:
                    @"Charge-to-100%%-once toggled -> %s",
                    CLState.charge_to_full_once ? "ON" : "OFF"]);
                CLEvaluateNow("fullonce");
            }
        });

        // 15s safety heartbeat in case powerd / PowerUI clears PredictiveChargingInhibit.
        dispatch_source_t heartbeat = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, CLQueue);
        dispatch_source_set_timer(heartbeat, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC),
                                  15 * NSEC_PER_SEC, 2 * NSEC_PER_SEC);
        dispatch_source_set_event_handler(heartbeat, ^{
            @autoreleasepool { CLEvaluateNow("heartbeat"); }
        });
        dispatch_resume(heartbeat);

        dispatch_async(CLQueue, ^{
            @autoreleasepool { CLEvaluateNow("startup"); }
        });

        dispatch_main();
    }
    return 0;
}
