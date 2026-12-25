#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#import <notify.h>
#import <stdio.h>
#import <string.h>
#import <sys/sysctl.h>
#import "GameModePolicy.h"
#import "GameModePrefs.h"
#import "Release.h"

static uint64_t GMReadU64(const char *name) {
    int token = -1;
    uint64_t v = 0;
    if (notify_register_check(name, &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &v);
        notify_cancel(token);
    }
    return v;
}

static BOOL GMPingDaemon(uint64_t *stateOut, uint64_t *cntOut, uint64_t *pidOut) {
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    int token = -1;
    if (notify_register_dispatch(GM_PONG, &token,
        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int t) {
            (void)t;
            dispatch_semaphore_signal(sem);
        }) != NOTIFY_STATUS_OK)
        return NO;
    notify_post(GM_PING);
    long res = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 1200 * NSEC_PER_MSEC));
    notify_cancel(token);
    uint64_t st = GMReadU64(GM_STATE);
    if (stateOut) *stateOut = st;
    if (cntOut) *cntOut = GMReadU64(GM_COUNT);
    if (pidOut) *pidOut = GMReadU64(GM_PID);
    return res == 0 && (st & GM_STATE_RUNNING) != 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        const char *cmd = argc > 1 ? argv[1] : "status";
        if (!strcmp(cmd, "auto")) {
            GMSaveMobilePref(CFSTR("Mode"), @(GM_MODE_AUTO));
            notify_post(GM_PREFS_CHANGED);
            puts("游戏模式已设为：自动（检测到白名单游戏前台自动开启）。");
            return 0;
        }
        if (!strcmp(cmd, "on") || !strcmp(cmd, "manual")) {
            GMSaveMobilePref(CFSTR("Mode"), @(GM_MODE_MANUAL));
            notify_post(GM_PREFS_CHANGED);
            puts("游戏模式已设为：手动常开（已降级后台索引/分析进程）。");
            return 0;
        }
        if (!strcmp(cmd, "off")) {
            GMSaveMobilePref(CFSTR("Mode"), @(GM_MODE_OFF));
            notify_post(GM_PREFS_CHANGED);
            puts("游戏模式已关闭并恢复所有后台进程优先级。");
            return 0;
        }
        char model[64] = "unknown", build[32] = "unknown";
        size_t ml = sizeof(model), bl = sizeof(build);
        sysctlbyname("hw.machine", model, &ml, NULL, 0);
        sysctlbyname("kern.osversion", build, &bl, NULL, 0);

        uint64_t st = 0, cnt = 0, pid = 0;
        BOOL running = GMPingDaemon(&st, &cnt, &pid);
        GMConfig cfg = GMReadConfig();
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:@GM_STATUS_PLIST];
        NSString *activeGame = [info[@"ActiveGame"] isKindOfClass:[NSString class]] ? info[@"ActiveGame"] : @"";

        printf("Tony GameMode %s (%s / %s)：守护进程%s",
               GM_VERSION, model, build, running ? "运行中" : "未运行");
        if (running && pid > 0) printf(" (PID %llu)", (unsigned long long)pid);
        putchar('\n');
        printf("模式=%s  当前状态=%s",
               GMModeName(cfg.mode),
               (running && (st & GM_STATE_ENGAGED)) ? "已激活" : "待机");
        if (activeGame.length > 0 && (st & GM_STATE_ENGAGED)) {
            printf("（%s）", activeGame.UTF8String);
        }
        printf("  已限流后台进程=%llu 个  前台加速=%s\n",
               (unsigned long long)cnt,
               (st & GM_STATE_GAME_BOOST) ? "已提升" : "未触发");
        return running ? 0 : 5;
    }
}
