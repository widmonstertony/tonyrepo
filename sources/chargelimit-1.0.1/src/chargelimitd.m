#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/IOMessage.h>
#import <dispatch/dispatch.h>
#import <notify.h>
#import <signal.h>
#import <sys/stat.h>
#import <stdio.h>
#import <string.h>
#import <time.h>
#import "ChargeIOKit.h"
#import "ChargePolicy.h"
#import "Release.h"

static dispatch_queue_t CLQueue = NULL;
static CLBatteryServiceList CLServices;
static IONotificationPortRef CLNotifyPort = NULL;
static io_object_t CLInterestNotifs[CL_MAX_BATTERY_SERVICES];
static int CLInterestCount = 0;

static CLChargeConfig CLConfig;
static CLPolicyState CLState = { .inhibited = false, .active_method = CL_METHOD_PREDICTIVE };
static bool CLVerifyPending = false;
static uint32_t CLLastWriteKR = 0;
static int CLStateToken = -1;
static int CLLastKRToken = -1;
static NSString *CLLastLogKey = nil;

static void CLLogMessage(NSString *msg) {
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
}

static void CLLogStateOnce(NSString *key, NSString *msg) {
    if (CLLastLogKey && [CLLastLogKey isEqualToString:key]) return;
    CLLastLogKey = [key copy];
    CLLogMessage(msg);
}

static void CLPublishState(const CLBatterySnapshot *snap) {
    if (CLStateToken < 0) return;
    uint64_t packed = CL_STATE_RUNNING;
    if (CLConfig.enabled) packed |= CL_STATE_ENABLED;
    if (CLState.inhibited) packed |= CL_STATE_INHIBITED;
    if (CLServices.has_smart_battery) packed |= CL_STATE_SMART_BAT;
    if (snap && snap->valid && CLClassifyPowerFlow(snap) == CL_FLOW_BYPASS)
        packed |= CL_STATE_BYPASS_OK;
    packed |= (((uint64_t)(CLState.active_method & 0x7)) << CL_STATE_METHOD_SHIFT);
    packed |= (((uint64_t)(CLConfig.limit_percent & 0xFF)) << CL_STATE_LIMIT_SHIFT);
    packed |= (((uint64_t)(CLResumePercent(CLConfig) & 0xFF)) << CL_STATE_RESUME_SHIFT);
    notify_set_state(CLStateToken, packed);
    if (CLLastKRToken >= 0) {
        notify_set_state(CLLastKRToken, (uint64_t)CLLastWriteKR);
    }
}

static void CLScheduleVerifyCheck(void);

static kern_return_t CLApplyInhibitWithErrorEscalation(const char *reason, const CLBatterySnapshot *snap) {
    kern_return_t kr = CLWriteInhibit(&CLServices, CLState.active_method);
    while (kr != KERN_SUCCESS && CLConfig.method == CL_METHOD_AUTO) {
        if (CLState.active_method == CL_METHOD_PREDICTIVE) {
            CLLogMessage([NSString stringWithFormat:
                @"Tier 1 PredictiveChargingInhibit failed (kr=0x%x); escalating to Tier 2 IsCharging", kr]);
            CLState.active_method = CL_METHOD_ISCHARGING;
        } else if (CLState.active_method == CL_METHOD_ISCHARGING) {
            CLLogMessage([NSString stringWithFormat:
                @"Tier 2 IsCharging failed (kr=0x%x); escalating to Tier 3 ExternalConnected(inflow)", kr]);
            CLState.active_method = CL_METHOD_INFLOW;
        } else {
            break;
        }
        kr = CLWriteInhibit(&CLServices, CLState.active_method);
    }
    CLLastWriteKR = (uint32_t)kr;
    NSString *key = [NSString stringWithFormat:@"inhibit:%d:%d:%x",
                     (int)CLState.active_method, snap->capacity >= CLConfig.limit_percent, kr];
    CLLogStateOnce(key, [NSString stringWithFormat:
        @"Inhibit charging (%s) cap=%d%% limit=%d%% method=%s kr=0x%x amp=%dmA services=%d",
        reason, snap->capacity, CLConfig.limit_percent, CLMethodName(CLState.active_method),
        kr, snap->instant_amperage_ma, CLServices.count]);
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

    CLChargeAction action = CLEvaluateChargePolicy(CLConfig, &snap, &CLState);
    if (action == CL_ACTION_INHIBIT_CHARGE) {
        CLDisableSystemSmartCharging();
        kern_return_t kr = CLApplyInhibitWithErrorEscalation(reason, &snap);
        if (kr == KERN_SUCCESS) {
            CLScheduleVerifyCheck();
        }
    } else if (action == CL_ACTION_ALLOW_CHARGE) {
        kern_return_t kr = CLResetCharging(&CLServices);
        CLLastWriteKR = (uint32_t)kr;
        NSString *key = [NSString stringWithFormat:@"allow:%d:%x", CLConfig.enabled ? 1 : 0, kr];
        CLLogStateOnce(key, [NSString stringWithFormat:
            @"Allow charging (%s) cap=%d%% enabled=%d kr=0x%x",
            reason, snap.capacity, CLConfig.enabled ? 1 : 0, kr]);
    } else {
        NSString *key = [NSString stringWithFormat:@"steady:%d:%d:%d:%d:%d",
                         CLConfig.enabled ? 1 : 0, CLState.inhibited ? 1 : 0,
                         snap.adapter_present ? 1 : 0, (int)CLClassifyPowerFlow(&snap),
                         (int)CLState.active_method];
        CLLogStateOnce(key, [NSString stringWithFormat:
            @"Steady state (%s) drv=%s(+%d) cap=%d%% limit=%d%% resume=%d%% flow=%s amp=%dmA method=%s",
            reason, CLServices.classes[0], CLServices.count - 1, snap.capacity,
            CLConfig.limit_percent, CLResumePercent(CLConfig),
            CLPowerFlowName(CLClassifyPowerFlow(&snap)), snap.instant_amperage_ma,
            CLMethodName(CLState.active_method)]);
    }

    CLPublishState(&snap);
}

static void CLScheduleVerifyCheck(void) {
    if (CLVerifyPending) return;
    CLVerifyPending = true;
    // Wait 8 seconds so gas-gauge / PMU IsCharging telemetry settles before escalating tiers.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), CLQueue, ^{
        @autoreleasepool {
            CLVerifyPending = false;
            CLBatterySnapshot snap;
            if (!CLReadBatterySnapshot(&CLServices, &snap)) return;
            if (CLHandleVerifyResult(CLConfig, &snap, &CLState)) {
                kern_return_t kr = CLApplyInhibitWithErrorEscalation("verify-escalate", &snap);
                if (kr == KERN_SUCCESS && CLState.active_method != CL_METHOD_INFLOW) {
                    CLScheduleVerifyCheck();
                }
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
    exit(0);
}

int main(int argc, char **argv) {
    (void)argc; (void)argv;
    @autoreleasepool {
        CLQueue = dispatch_queue_create("com.codex.chargelimit.daemon", DISPATCH_QUEUE_SERIAL);
        CLConfig = CLReadConfig();
        CLState.active_method = CLInitialMethodForConfig(CLConfig, CL_METHOD_PREDICTIVE);

        notify_register_check(CL_STATE, &CLStateToken);
        notify_register_check(CL_LAST_KR, &CLLastKRToken);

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
            @"chargelimitd %s started drivers=[%@] enabled=%d limit=%d%% resume=%d%% method=%s",
            CL_VERSION, [clsList componentsJoinedByString:@","],
            CLConfig.enabled ? 1 : 0, CLConfig.limit_percent, CLResumePercent(CLConfig),
            CLMethodName(CLConfig.method)]);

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
                CLChargeConfig next = CLReadConfig();
                if (next.method != CLConfig.method) {
                    CLState.active_method = CLInitialMethodForConfig(next, CL_METHOD_AUTO);
                }
                CLConfig = next;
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
                CLState.inhibited = false;
                if (CLServices.count > 0) {
                    CLLastWriteKR = (uint32_t)CLResetCharging(&CLServices);
                }
                CLLogMessage(@"Manual reset requested; default charging restored");
                CLBatterySnapshot snap;
                CLPublishState(CLReadBatterySnapshot(&CLServices, &snap) ? &snap : NULL);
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
