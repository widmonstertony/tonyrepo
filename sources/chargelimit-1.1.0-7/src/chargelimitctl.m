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

static uint64_t CLReadTokenState(const char *name) {
    int token = -1;
    uint64_t val = 0;
    if (notify_register_check(name, &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &val);
        notify_cancel(token);
    }
    return val;
}

static BOOL CLPingDaemon(uint64_t *stateOut, uint64_t *krOut, uint64_t *pidOut) {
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
    uint64_t st = CLReadTokenState(CL_STATE);
    if (stateOut) *stateOut = st;
    if (krOut) *krOut = CLReadTokenState(CL_LAST_KR);
    if (pidOut) *pidOut = CLReadTokenState(CL_DAEMON_PID);
    return res == 0 && (st & CL_STATE_RUNNING) != 0;
}

static void CLPrintSnapshot(const CLBatterySnapshot *s, const CLBatteryServiceList *list) {
    if (!s || !s->valid) {
        puts("电池驱动信息：无法读取");
        return;
    }
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (int i = 0; i < list->count; i++) {
        [names addObject:@(list->classes[i])];
    }
    CLPowerFlowKind flow = CLClassifyPowerFlow(s);
    printf("电源驱动：%s（共 %d 个电池服务）\n",
           [[names componentsJoinedByString:@" + "] UTF8String], list->count);
    printf("当前电量：%d%%  状态：%s  外接电源=%d  可供电=%d  正在充电=%d\n",
           s->capacity, CLPowerFlowName(flow),
           s->external_connected ? 1 : 0,
           s->external_charge_capable ? 1 : 0,
           s->is_charging ? 1 : 0);
    printf("停充判定参考：%.2f%%  原始=%d mAh  原始满充=%d mAh  标称满充=%d mAh\n",
           CLGuardLevel(s) / 100.0, s->raw_current_capacity_mah, s->raw_max_capacity_mah, s->nominal_capacity_mah);
    double watts = ((double)s->voltage_mv * (double)s->instant_amperage_ma) / 1000000.0;
    if (s->health_percent > 0.0) {
        printf("电池健康：%.1f%%（当前满电 %d mAh / 设计 %d mAh）  循环=%d 次  温度=%.1f°C\n",
               s->health_percent, s->nominal_capacity_mah, s->design_capacity_mah,
               s->cycle_count, s->temperature_c);
    } else {
        printf("电池健康：循环=%d 次  温度=%.1f°C\n", s->cycle_count, s->temperature_c);
    }
    if (!s->has_amperage) { puts("电流读数暂不可用"); return; }
    printf("实时电流=%d mA（%.2f W）  电压=%d mV  充电器=%dW(%s)  PredictiveChargingInhibit=%s\n",
           s->instant_amperage_ma, watts, s->voltage_mv,
           s->adapter_watts, s->adapter_desc[0] ? s->adapter_desc : "-",
           s->has_predictive_key ? (s->predictive_inhibit ? "1" : "0") : "无/只写");
    if (flow == CL_FLOW_BYPASS) {
        puts("说明：已处于旁路直供电（电池不再充入电流）；此时系统右上角仍会显示闪电图标属正常现象，自动模式会保留外接供电。");
    }
}

static void CLPrintRecentLogs(int maxLines) {
    NSString *text = [NSString stringWithContentsOfFile:@CL_LOG_PATH
                                               encoding:NSUTF8StringEncoding
                                                  error:nil];
    if (!text || text.length == 0) {
        puts("最近日志：无（/var/mobile/Library/Logs/chargelimitd.log 尚不存在或为空）");
        return;
    }
    NSArray<NSString *> *lines = [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSMutableArray<NSString *> *nonEmpty = [NSMutableArray array];
    for (NSString *l in lines) {
        if (l.length > 0) [nonEmpty addObject:l];
    }
    NSUInteger start = nonEmpty.count > (NSUInteger)maxLines ? nonEmpty.count - (NSUInteger)maxLines : 0;
    printf("最近日志（%s，最新 %lu 行）：\n", CL_LOG_PATH, (unsigned long)(nonEmpty.count - start));
    for (NSUInteger i = start; i < nonEmpty.count; i++) {
        printf("  %s\n", nonEmpty[i].UTF8String);
    }
}

static int CLCommandStatus(void) {
    char model[64] = "unknown", build[32] = "unknown";
    size_t ml = sizeof(model), bl = sizeof(build);
    sysctlbyname("hw.machine", model, &ml, NULL, 0);
    sysctlbyname("kern.osversion", build, &bl, NULL, 0);

    uint64_t dstate = 0, lastKR = 0, pid = 0;
    BOOL running = CLPingDaemon(&dstate, &lastKR, &pid);
    if (!running) running = CLPingDaemon(&dstate, &lastKR, &pid);
    CLChargeConfig cfg = CLReadConfig();
    printf("ChargeLimitControl %s (%s / %s)：守护进程%s",
           CL_VERSION, model, build, running ? "运行中" : "未收到响应");
    if (running && pid > 0) printf(" (PID %llu)", (unsigned long long)pid);
    putchar('\n');
    printf("配置：开关=%s  停充上限=%d%%  回充阈值=%d%%（差值 %d%%）  模式=%s\n",
           cfg.enabled ? "开" : "关",
           cfg.limit_percent, CLResumePercent(cfg), cfg.hysteresis,
           CLMethodName(cfg.method));
    if (running) {
        int taperResume = (int)((dstate >> CL_STATE_TAPER_SHIFT) & 0xff);
        if (taperResume) printf("检测到持续高电压小电流，本次提前停充，回充线 %d%%。\n", taperResume);
        CLControlMethod active = (CLControlMethod)((dstate & CL_STATE_METHOD_MASK) >> CL_STATE_METHOD_SHIFT);
        printf("运行态：停充生效=%s  旁路供电=%s  临时充满=%s  当前层级=%s  最近写入kr=0x%llx  IOKit写入符号=%s%s\n",
               (dstate & CL_STATE_INHIBITED) ? "是" : "否",
               (dstate & CL_STATE_BYPASS_OK) ? "是" : "否",
               (dstate & CL_STATE_FULL_ONCE) ? "进行中(充至100%)" : "否",
               CLMethodName(active),
               (unsigned long long)lastKR,
               (dstate & CL_STATE_DLSYM_OK) ? "正常" : "缺失",
               (dstate & CL_STATE_SINGLE_KEY) ? "(单键回退)" : "");
    }

    CLBatteryServiceList list;
    CLOpenBatteryServices(&list);
    CLBatterySnapshot snap = {0};
    if (list.count > 0) {
        CLReadBatterySnapshot(&list, &snap);
        CLPrintSnapshot(&snap, &list);
        CLReleaseBatteryServices(&list);
    } else {
        puts("未找到 IOPMPowerSource 或 AppleSmartBattery 服务。");
    }
    CLPrintRecentLogs(8);
    return running ? 0 : 5;
}

static bool CLRunTierProbe(CLBatteryServiceList *list, const char *title, CLControlMethod method) {
    printf("\n=== 测试 %s ===\n", title);
    kern_return_t kr = CLWriteInhibit(list, method);
    printf("写入返回 kr=0x%x（", kr);
    for (int i = 0; i < list->count; i++) {
        printf("%s%s=0x%x", i > 0 ? ", " : "", list->classes[i], (unsigned)list->last_kr[i]);
    }
    printf("），轮询最多 12 秒验证...\n");

    CLBatterySnapshot s;
    memset(&s, 0, sizeof(s));
    bool stopped = false;
    for (int sec = 1; sec <= 12; sec++) {
        sleep(1);
        if (CLReadBatterySnapshot(list, &s) && s.valid && s.has_amperage && !CLChargeStillFlowing(&s)) {
            printf("第 %d 秒检测到停充生效！\n", sec);
            stopped = true;
            break;
        }
    }
    CLPrintSnapshot(&s, list);
    bool ok = (kr == KERN_SUCCESS && s.valid && stopped);
    printf("结论：%s（%s）\n", ok ? "生效" : "未生效", CLPowerFlowName(CLClassifyPowerFlow(&s)));
    return ok;
}

static int CLCommandProbe(void) {
    if (geteuid() != 0) {
        fputs("提示：probe 需要 root 权限写入 IOKit，请执行：sudo /var/jb/usr/bin/chargelimitctl probe\n", stderr);
        return 1;
    }
    CLBatteryServiceList list;
    if (CLOpenBatteryServices(&list) == 0) {
        fputs("错误：未找到 IOPMPowerSource 或 AppleSmartBattery。\n", stderr);
        return 2;
    }

    CLBatterySnapshot before;
    if (!CLReadBatterySnapshot(&list, &before)) {
        CLReleaseBatteryServices(&list);
        fputs("错误：无法读取电池状态。\n", stderr);
        return 2;
    }
    puts("=== [基线] 探测前状态 ===");
    CLPrintSnapshot(&before, &list);
    if (!before.adapter_present) {
        CLReleaseBatteryServices(&list);
        puts("当前未插充电线，请插上充电器后再运行 probe。");
        return 0;
    }

    bool m1 = CLRunTierProbe(&list, "Tier 1: PredictiveChargingInhibit（旁路优先）", CL_METHOD_PREDICTIVE);
    bool m2 = false;
    if (!m1) {
        m2 = CLRunTierProbe(&list, "Tier 2: IsCharging = NO（旧 PMU 回退）", CL_METHOD_ISCHARGING);
    }

    puts("\n=== 自动恢复默认充电状态 ===");
    kern_return_t krR = CLResetCharging(&list);
    printf("复位返回 kr=0x%x；已通知守护进程按当前配置接管。\n", krR);
    CLReleaseBatteryServices(&list);
    notify_post(CL_PREFS_CHANGED);

    if (m1) { puts("结论：Tier 1（原生旁路）有效。"); return 0; }
    if (m2) { puts("结论：Tier 2（IsCharging）有效，auto 会自动切换。"); return 0; }
    puts("旁路和停充均未通过验证。为保持配件连接，不自动测试禁流。");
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
        if (!strcmp(cmd, "full-once")) {
            notify_post(CL_FULL_ONCE);
            puts("已切换「本次临时充到 100%」状态（充满或拔线后自动恢复上限）。");
            return 0;
        }
        if (!strcmp(cmd, "reset")) {
            notify_post(CL_RESET);
            if (geteuid() == 0) {
                CLBatteryServiceList list;
                if (CLOpenBatteryServices(&list) > 0) {
                    CLResetCharging(&list);
                    CLReleaseBatteryServices(&list);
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
            else if (!strcmp(argv[2], "inflow")) m = CL_METHOD_INFLOW;
            if (m < 0) {
                fputs("用法：chargelimitctl method auto|predictive|ischarging|inflow\n", stderr);
                return 64;
            }
            CLSaveMobilePref(CFSTR("Method"), @(m));
            notify_post(CL_PREFS_CHANGED);
            printf("已切换停充方式：%s\n", CLMethodName((CLControlMethod)m));
            return 0;
        }
        fputs("用法：chargelimitctl status|probe|on|off|set <50-95> [hysteresis]|method <auto|predictive|ischarging|inflow>|reset\n", stderr);
        return 64;
    }
}
