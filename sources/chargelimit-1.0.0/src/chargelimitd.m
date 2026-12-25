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
static io_service_t CLBatteryServ = IO_OBJECT_NULL;
static IONotificationPortRef CLNotifyPort = NULL;
static io_object_t CLInterestNotif = IO_OBJECT_NULL;
static bool CLIsSmartBattery = false;
static char CLMatchedClass[128] = {0};

static CLChargeConfig CLConfig;
static CLPolicyState CLState = { .inhibited = false, .active_method = CL_METHOD_PREDICTIVE };
static bool CLVerifyPending = false;
static int CLStateToken = -1;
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
    if (CLIsSmartBattery) packed |= CL_STATE_SMART_BAT;
    if (snap && snap->valid && CLClassifyPowerFlow(snap) == CL_FLOW_BYPASS)
        packed |= CL_STATE_BYPASS_OK;
    packed |= (((uint64_t)(CLState.active_method & 0x3)) << CL_STATE_METHOD_SHIFT);
    packed |= (((uint64_t)(CLConfig.limit_percent & 0xFF)) << CL_STATE_LIMIT_SHIFT);
    packed |= (((uint64_t)(CLResumePercent(CLConfig) & 0xFF)) << CL_STATE_RESUME_SHIFT);
    notify_set_state(CLStateToken, packed);
}

static void CLScheduleVerifyCheck(void);

static void CLEvaluateNow(const char *reason) {
    if (CLBatteryServ == IO_OBJECT_NULL) {
        CLBatteryServ = CLOpenBatteryService(CLMatchedClass, sizeof(CLMatchedClass), &CLIsSmartBattery);
        if (CLBatteryServ == IO_OBJECT_NULL) {
            CLLogStateOnce(@"no_service", @"No AppleSmartBattery or IOPMPowerSource service found");
            CLPublishState(NULL);
            return;
        }
    }

    CLBatterySnapshot snap;
    if (!CLReadBatterySnapshot(CLBatteryServ, &snap)) {
        CLPublishState(NULL);
        return;
    }

    CLChargeAction action = CLEvaluateChargePolicy(CLConfig, &snap, &CLState);
    if (action == CL_ACTION_INHIBIT_CHARGE) {
        kern_return_t kr = CLWriteInhibit(CLBatteryServ, CLState.active_method);
        if (kr != KERN_SUCCESS && CLConfig.method == CL_METHOD_AUTO &&
            CLState.active_method == CL_METHOD_PREDICTIVE) {
            CLLogMessage([NSString stringWithFormat:
                @"PredictiveChargingInhibit write failed (kr=0x%x); falling back to IsCharging=NO", kr]);
            CLState.active_method = CL_METHOD_ISCHARGING;
            kr = CLWriteInhibit(CLBatteryServ, CLState.active_method);
        }
        NSString *key = [NSString stringWithFormat:@"inhibit:%d:%d:%x",
                         (int)CLState.active_method, snap.capacity >= CLConfig.limit_percent, kr];
        CLLogStateOnce(key, [NSString stringWithFormat:
            @"Inhibit charging (%s) cap=%d%% limit=%d%% method=%s kr=0x%x amp=%dmA",
            reason, snap.capacity, CLConfig.limit_percent, CLMethodName(CLState.active_method),
            kr, snap.instant_amperage_ma]);
        if (kr == KERN_SUCCESS) {
            CLScheduleVerifyCheck();
        }
    } else if (action == CL_ACTION_ALLOW_CHARGE) {
        kern_return_t kr = CLResetCharging(CLBatteryServ);
        NSString *key = [NSString stringWithFormat:@"allow:%d:%x", CLConfig.enabled ? 1 : 0, kr];
        CLLogStateOnce(key, [NSString stringWithFormat:
            @"Allow charging (%s) cap=%d%% enabled=%d kr=0x%x",
            reason, snap.capacity, CLConfig.enabled ? 1 : 0, kr]);
    } else {
        NSString *key = [NSString stringWithFormat:@"steady:%d:%d:%d:%d",
                         CLConfig.enabled ? 1 : 0, CLState.inhibited ? 1 : 0,
                         snap.adapter_present ? 1 : 0, (int)CLClassifyPowerFlow(&snap)];
        CLLogStateOnce(key, [NSString stringWithFormat:
            @"Steady state (%s) drv=%s cap=%d%% limit=%d%% resume=%d%% flow=%s amp=%dmA method=%s",
            reason, CLMatchedClass, snap.capacity, CLConfig.limit_percent, CLResumePercent(CLConfig),
            CLPowerFlowName(CLClassifyPowerFlow(&snap)), snap.instant_amperage_ma,
            CLMethodName(CLState.active_method)]);
    }

    CLPublishState(&snap);
}

static void CLScheduleVerifyCheck(void) {
    if (CLVerifyPending) return;
    CLVerifyPending = true;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), CLQueue, ^{
        @autoreleasepool {
            CLVerifyPending = false;
            CLBatterySnapshot snap;
            if (!CLReadBatterySnapshot(CLBatteryServ, &snap)) return;
            if (CLHandleVerifyResult(CLConfig, &snap, &CLState)) {
                kern_return_t kr = CLWriteInhibit(CLBatteryServ, CLState.active_method);
                CLLogMessage([NSString stringWithFormat:
                    @"Auto-fallback: PredictiveChargingInhibit left IsCharging=1 -> switched to IsCharging=NO (kr=0x%x)",
                    kr]);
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
    if (CLBatteryServ != IO_OBJECT_NULL) {
        CLResetCharging(CLBatteryServ);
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

        // Clean shutdown signal handlers so charging is always restored on unload/reboot.
        signal(SIGTERM, SIG_IGN);
        signal(SIGINT, SIG_IGN);
        dispatch_source_t sigTerm = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, CLQueue);
        dispatch_source_set_event_handler(sigTerm, ^{ CLShutdownCleanly(SIGTERM); });
        dispatch_resume(sigTerm);
        dispatch_source_t sigInt = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0, CLQueue);
        dispatch_source_set_event_handler(sigInt, ^{ CLShutdownCleanly(SIGINT); });
        dispatch_resume(sigInt);

        CLBatteryServ = CLOpenBatteryService(CLMatchedClass, sizeof(CLMatchedClass), &CLIsSmartBattery);
        CLLogMessage([NSString stringWithFormat:
            @"chargelimitd %s started driver=%s enabled=%d limit=%d%% resume=%d%% method=%s",
            CL_VERSION, CLMatchedClass[0] ? CLMatchedClass : "none",
            CLConfig.enabled ? 1 : 0, CLConfig.limit_percent, CLResumePercent(CLConfig),
            CLMethodName(CLConfig.method)]);

        if (CLBatteryServ != IO_OBJECT_NULL) {
            CLNotifyPort = IONotificationPortCreate(kIOMainPortDefault);
            if (CLNotifyPort) {
                IONotificationPortSetDispatchQueue(CLNotifyPort, CLQueue);
                IOServiceAddInterestNotification(CLNotifyPort, CLBatteryServ, kIOGeneralInterest,
                                                 CLBatteryInterestCallback, NULL, &CLInterestNotif);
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
                if (CLReadBatterySnapshot(CLBatteryServ, &snap)) {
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
                if (CLBatteryServ != IO_OBJECT_NULL) {
                    CLResetCharging(CLBatteryServ);
                }
                CLLogMessage(@"Manual reset requested; default charging restored");
                CLBatterySnapshot snap;
                CLPublishState(CLReadBatterySnapshot(CLBatteryServ, &snap) ? &snap : NULL);
            }
        });

        // Low-frequency 60s safety heartbeat in case powerd resets PredictiveChargingInhibit.
        dispatch_source_t heartbeat = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, CLQueue);
        dispatch_source_set_timer(heartbeat, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC),
                                  60 * NSEC_PER_SEC, 5 * NSEC_PER_SEC);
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
