#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <dlfcn.h>
#import <notify.h>
#import <string.h>
#import "Release.h"
#import "TLTelemetry.h"

static int TLTriggerReset(void) {
    BOOL loaded = TLTriggerCapResetCommon();
    if (!loaded) {
        puts("已下发上限重置请求，但核心尚未确认加载（可能需要手动重启用户空间）。");
        return 5;
    }
    puts("已触发加载后上限重置（MaxBrightness / BrightnessWeakCap / DynSliderCap）。");
    return 0;
}

static int TLSetEnabled(BOOL enabled) {
    CFPreferencesSetAppValue(CFSTR("Enabled"),
                             enabled ? kCFBooleanTrue : kCFBooleanFalse,
                             TL_DOMAIN);
    if (!CFPreferencesAppSynchronize(TL_DOMAIN)) return 2;
    notify_post(TL_PREFS);
    if (enabled) {
        notify_post(TL_RESET);
        puts("开关已开启；已通知核心同步配置并重置当前亮度上限。");
    } else {
        puts("开关已关闭；后续温控与 CPMS 事件交还系统处理。");
    }
    return 0;
}

static void TLPrintHooks(uint64_t mask) {
    printf("已激活链路 (0x%llx)：CLTM原生=%s BSI属性=%s DisplayMod=%s CA提交=%s CPMS=%s EDR/SBIM=%s BLControl=%s\n",
           (unsigned long long)mask,
           (mask & TL_HOOK_NATIVE_CLTM)   ? "OK" : "跳过(非20B82)",
           (mask & TL_HOOK_BSI_PROPS)     ? "OK" : "无",
           (mask & TL_HOOK_DISPLAY_MOD)   ? "OK" : "无",
           (mask & TL_HOOK_BRIGHTNESS_CA) ? "OK" : "无",
           (mask & TL_HOOK_CPMS_AGENT)    ? "OK" : "无",
           (mask & TL_HOOK_EDR_SBIM)      ? "OK" : "无",
           (mask & TL_HOOK_BLCONTROL)     ? "OK" : "无");
}

int main(int argc, char **argv) {
    @autoreleasepool {
        const char *mode = argc > 1 ? argv[1] : "status";
        if (!strcmp(mode, "on")) return TLSetEnabled(YES);
        if (!strcmp(mode, "off")) return TLSetEnabled(NO);
        if (!strcmp(mode, "reset") || !strcmp(mode, "repair")) return TLTriggerReset();
        if (!strcmp(mode, "hookcheck") || !strcmp(mode, "ping"))
            return TLPerformHandshake() ? 0 : 5;
        if (strcmp(mode, "status") && strcmp(mode, "check")) {
            fputs("用法：thermallightctl status|check|on|off|reset|hookcheck|ping\n", stderr);
            return 64;
        }

        TLLiveSnapshot snap;
        TLCollectLiveSnapshot(&snap);

        printf("ThermalLightControl %s (%s / %s)：核心%s\n",
               TL_VERSION, snap.model, snap.build, !strncmp(snap.model,"iPhone",6) ? "使用手机温度模式" : (snap.core_loaded ? "已加载" : "未确认加载"));

        if (snap.full_blood_max_nits > 0.0) {
            printf("最高满血亮度：%.1f nit（%s）", snap.full_blood_max_nits, snap.full_blood_source);
            if (snap.core_loaded && snap.core_sdr_max_nits > 0.0f) {
                if (snap.core_hdr_max_nits > snap.core_sdr_max_nits + 1.0f) {
                    printf("  面板SDR=%.1f nit / HDR峰值=%.1f nit",
                           snap.core_sdr_max_nits, snap.core_hdr_max_nits);
                } else {
                    printf("  面板SDR上限=%.1f nit", snap.core_sdr_max_nits);
                }
            }
            printf("  当前实测=%.1f nit\n", snap.current_actual_nits);
        } else {
            printf("最高满血亮度：待核心加载后探测  当前实测=%.1f nit\n", snap.current_actual_nits);
        }

        if (snap.core_loaded) {
            printf("开关=%s 显示=%s 温控=%s 启动重置=%s\n",
                   (snap.state_mask & TL_STATE_ENABLED)  ? "开" : "关",
                   (snap.state_mask & TL_STATE_DISPLAY)  ? "亮屏" : "息屏/未知",
                   (snap.state_mask & TL_STATE_CRITICAL) ? "临界或未知" : "正常/非临界",
                   (snap.state_mask & TL_STATE_RESET_OK) ? "已完成" : "未触发");
            TLPrintHooks(snap.hooks_mask);
            printf("拦截计数：CLTM原生=%llu 软硬属性(MaxBrightness/WeakCap)=%llu DynSlider/Restrictions=%llu CPMS=%llu CA提交=%llu\n",
                   (unsigned long long)snap.count_cltm,
                   (unsigned long long)snap.count_prop,
                   (unsigned long long)snap.count_dynslider,
                   (unsigned long long)snap.count_cpms,
                   (unsigned long long)snap.count_ca);
            if (snap.count_cltm > 0) {
                printf("最近 CLTM 原生入口：%.3f -> %.3f nit\n", snap.cltm_in_nits, snap.cltm_out_nits);
            }
        }

        if (snap.has_cb) {
            printf("DisplayBrightness: Brightness=%.3f Nits=%.1f DynSliderCap=%.1f NitsCap=%.1f NitsPhysical=%.1f NitsSDR=%.1f\n",
                   snap.cb_brightness, snap.cb_nits, snap.cb_dyn_slider_cap,
                   snap.cb_nits_cap, snap.cb_nits_physical, snap.cb_nits_sdr);
        } else {
            puts("DisplayBrightness：无法读取");
        }
        for (int i = 0; i < snap.driver_count; i++) {
            const TLDisplayDriverEntry *e = &snap.drivers[i];
            if (e->has_level) {
                printf("%s (%s) IOMFBBrightnessLevel raw=%lld (%.2f nit)\n",
                       e->class_name, e->label, e->level_raw, e->level_nits);
            }
            if (e->has_bl_cap) {
                printf("%s (%s) BLNitsCap raw=%lld (%.2f nit)\n",
                       e->class_name, e->label, e->bl_cap_raw, e->bl_cap_nits);
            }
        }
        return (snap.core_loaded || (!strncmp(snap.model,"iPhone",6) && snap.full_blood_max_nits>0)) ? 0 : 5;
    }
}
