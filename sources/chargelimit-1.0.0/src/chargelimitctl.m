#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <dispatch/dispatch.h>
#import <notify.h>
#import <sys/sysctl.h>
#import <unistd.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import "ChargeIOKit.h"
#import "ChargePolicy.h"
#import "Release.h"

static uint64_t CLReadDaemonState(void) {
    int token = -1;
    uint64_t val = 0;
    if (notify_register_check(CL_STATE, &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &val);
        notify_cancel(token);
    }
    return val;
}

static BOOL CLPingDaemon(uint64_t *stateOut) {
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    int token = -1;
    if (notify_register_dispatch(CL_PONG, &token,
        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int t) {
            (void)t;
            dispatch_semaphore_signal(sem);
        }) != NOTIFY_STATUS_OK)
        return NO;
    notify_post(CL_PING);
    long res = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    notify_cancel(token);
    uint64_t st = CLReadDaemonState();
    if (stateOut) *stateOut = st;
    return res == 0 && (st & CL_STATE_RUNNING) != 0;
}

static void CLPrintSnapshot(const CLBatterySnapshot *s, const char *drvClass, bool isSmart) {
    if (!s || !s->valid) {
        puts("电池驱动信息：无法读取");
        return;
    }
    printf("电源驱动：%s（%s）\n",
           drvClass[0] ? drvClass : "unknown",
           isSmart ? "AppleSmartBattery / AppleSMC 架构" : "IOPMPowerSource / 旧 PMU 架构");
    printf("当前电量：%d%%  状态：%s  外接电源=%d  可供电=%d  正在充电=%d\n",
           s->capacity, CLPowerFlowName(CLClassifyPowerFlow(s)),
           s->external_connected ? 1 : 0,
           s->external_charge_capable ? 1 : 0,
           s->is_charging ? 1 : 0);
    printf("PredictiveChargingInhibit=%s  实时电流=%d mA  电压=%d mV  温度=%.1f°C  循环=%d  充电器=%dW\n",
           s->has_predictive_key ? (s->predictive_inhibit ? "1" : "0") : "无此键",
           s->instant_amperage_ma, s->voltage_mv, s->temperature_c,
           s->cycle_count, s->adapter_watts);
}

static int CLCommandStatus(void) {
    char model[64] = "unknown", build[32] = "unknown";
    size_t ml = sizeof(model), bl = sizeof(build);
    sysctlbyname("hw.machine", model, &ml, NULL, 0);
    sysctlbyname("kern.osversion", build, &bl, NULL, 0);

    uint64_t dstate = 0;
    BOOL running = CLPingDaemon(&dstate);
    CLChargeConfig cfg = CLReadConfig();
    printf("ChargeLimitControl %s (%s / %s)：守护进程%s\n",
           CL_VERSION, model, build, running ? "运行中" : "未运行");
    printf("配置：开关=%s  停充上限=%d%%  回充阈值=%d%%（差值 %d%%）  模式=%s\n",
           cfg.enabled ? "开" : "关",
           cfg.limit_percent, CLResumePercent(cfg), cfg.hysteresis,
           CLMethodName(cfg.method));
    if (running) {
        CLControlMethod active = (CLControlMethod)((dstate & CL_STATE_METHOD_MASK) >> CL_STATE_METHOD_SHIFT);
        printf("运行态：停充生效=%s  旁路供电=%s  当前使用方式=%s\n",
               (dstate & CL_STATE_INHIBITED) ? "是" : "否",
               (dstate & CL_STATE_BYPASS_OK) ? "是" : "否",
               CLMethodName(active));
    }

    char drv[128] = {0};
    bool smart = false;
    io_service_t serv = CLOpenBatteryService(drv, sizeof(drv), &smart);
    CLBatterySnapshot snap;
    if (serv != IO_OBJECT_NULL) {
        CLReadBatterySnapshot(serv, &snap);
        CLPrintSnapshot(&snap, drv, smart);
        IOObjectRelease(serv);
    } else {
        puts("未找到 AppleSmartBattery 或 IOPMPowerSource 服务。");
    }
    return running ? 0 : 5;
}

static int CLCommandProbe(void) {
    if (geteuid() != 0) {
        fputs("提示：probe 需要写入 IOKit 驱动进行 4 秒安全验证，请用 sudo /var/jb/usr/bin/chargelimitctl probe 运行。\n", stderr);
        return 1;
    }
    char drv[128] = {0};
    bool smart = false;
    io_service_t serv = CLOpenBatteryService(drv, sizeof(drv), &smart);
    if (serv == IO_OBJECT_NULL) {
        fputs("错误：未找到 AppleSmartBattery 或 IOPMPowerSource。\n", stderr);
        return 2;
    }

    CLBatterySnapshot before;
    if (!CLReadBatterySnapshot(serv, &before)) {
        IOObjectRelease(serv);
        fputs("错误：无法读取电池状态。\n", stderr);
        return 2;
    }
    puts("=== [1/3] 探测前基线状态 ===");
    CLPrintSnapshot(&before, drv, smart);
    if (!before.adapter_present) {
        IOObjectRelease(serv);
        puts("当前未插充电线，请插上充电器后再运行 probe 验证硬件停充与旁路供电。");
        return 0;
    }

    puts("\n=== [2/3] 测试方式 1：PredictiveChargingInhibit = YES（等待 4 秒回读） ===");
    kern_return_t kr1 = CLWriteInhibit(serv, CL_METHOD_PREDICTIVE);
    printf("写入返回 kr=0x%x\n", kr1);
    sleep(4);
    CLBatterySnapshot s1;
    CLReadBatterySnapshot(serv, &s1);
    CLPrintSnapshot(&s1, drv, smart);
    bool m1_ok = (kr1 == KERN_SUCCESS && s1.valid && !s1.is_charging);
    printf("方式 1 结论：%s（%s）\n",
           m1_ok ? "生效" : "未生效",
           CLPowerFlowName(CLClassifyPowerFlow(&s1)));

    bool m2_ok = false;
    if (!m1_ok) {
        puts("\n=== [2b/3] 回退测试方式 2：IsCharging = NO（等待 4 秒回读） ===");
        kern_return_t kr2 = CLWriteInhibit(serv, CL_METHOD_ISCHARGING);
        printf("写入返回 kr=0x%x\n", kr2);
        sleep(4);
        CLBatterySnapshot s2;
        CLReadBatterySnapshot(serv, &s2);
        CLPrintSnapshot(&s2, drv, smart);
        m2_ok = (kr2 == KERN_SUCCESS && s2.valid && !s2.is_charging);
        printf("方式 2 结论：%s（%s）\n",
               m2_ok ? "生效" : "未生效",
               CLPowerFlowName(CLClassifyPowerFlow(&s2)));
    }

    puts("\n=== [3/3] 自动恢复默认充电状态 ===");
    kern_return_t krR = CLResetCharging(serv);
    printf("复位返回 kr=0x%x；已通知守护进程按当前配置重新接管。\n", krR);
    IOObjectRelease(serv);
    notify_post(CL_PREFS_CHANGED);

    if (m1_ok) {
        puts("推荐配置：方式 1（PredictiveChargingInhibit）实测有效，保持默认 auto 即可。");
        return 0;
    }
    if (m2_ok) {
        puts("推荐配置：方式 2（IsCharging）实测有效，保持默认 auto 会自动切换至此方式。");
        return 0;
    }
    puts("注意：两种方式在 4 秒窗口内均未观测到 IsCharging 变为 0（若电量已满或刚拔插可能延迟，可确认正在充电中后重试）。");
    return 3;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        const char *cmd = argc > 1 ? argv[1] : "status";
        if (!strcmp(cmd, "status")) return CLCommandStatus();
        if (!strcmp(cmd, "probe")) return CLCommandProbe();
        if (!strcmp(cmd, "on")) {
            CLSaveMobilePref(CFSTR("Enabled"), @YES);
            notify_post(CL_PREFS_CHANGED);
            puts("已开启充电上限控制。");
            return 0;
        }
        if (!strcmp(cmd, "off")) {
            CLSaveMobilePref(CFSTR("Enabled"), @NO);
            notify_post(CL_PREFS_CHANGED);
            notify_post(CL_RESET);
            puts("已关闭充电上限控制并恢复默认充电。");
            return 0;
        }
        if (!strcmp(cmd, "reset")) {
            notify_post(CL_RESET);
            if (geteuid() == 0) {
                io_service_t serv = CLOpenBatteryService(NULL, 0, NULL);
                if (serv != IO_OBJECT_NULL) {
                    CLResetCharging(serv);
                    IOObjectRelease(serv);
                }
            }
            puts("已触发充电状态复位（恢复默认充电）。");
            return 0;
        }
        if (!strcmp(cmd, "set") && argc >= 3) {
            int limit = atoi(argv[2]);
            if (limit < 50 || limit > 95) {
                fputs("停充上限范围应为 50–95。\n", stderr);
                return 64;
            }
            CLSaveMobilePref(CFSTR("LimitPercent"), @(limit));
            if (argc >= 4) {
                int hyst = atoi(argv[3]);
                if (hyst < 2 || hyst > 20) {
                    fputs("回充差值范围应为 2–20。\n", stderr);
                    return 64;
                }
                CLSaveMobilePref(CFSTR("Hysteresis"), @(hyst));
            }
            notify_post(CL_PREFS_CHANGED);
            CLChargeConfig cfg = CLReadConfig();
            printf("已更新配置：停充上限=%d%%，回充阈值=%d%%（差值 %d%%）。\n",
                   cfg.limit_percent, CLResumePercent(cfg), cfg.hysteresis);
            return 0;
        }
        if (!strcmp(cmd, "method") && argc >= 3) {
            int m = -1;
            if (!strcmp(argv[2], "auto")) m = CL_METHOD_AUTO;
            else if (!strcmp(argv[2], "predictive")) m = CL_METHOD_PREDICTIVE;
            else if (!strcmp(argv[2], "ischarging")) m = CL_METHOD_ISCHARGING;
            if (m < 0) {
                fputs("用法：chargelimitctl method auto|predictive|ischarging\n", stderr);
                return 64;
            }
            CLSaveMobilePref(CFSTR("Method"), @(m));
            notify_post(CL_PREFS_CHANGED);
            printf("已切换停充方式：%s\n", CLMethodName((CLControlMethod)m));
            return 0;
        }
        fputs("用法：chargelimitctl status|probe|on|off|set <50-95> [hysteresis]|method <auto|predictive|ischarging>|reset\n", stderr);
        return 64;
    }
}
