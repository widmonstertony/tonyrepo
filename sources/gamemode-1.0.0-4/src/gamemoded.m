// gamemoded: Rootless iPadOS 18/26 Game Mode backport daemon for iPadOS 16-17.
// Monitors foreground games via BKSApplicationStateMonitor (zero SpringBoard injection)
// and safely deprioritizes noisy background indexing/analytics daemons while gaming,
// restoring exact original priorities on exit or disable.
#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <errno.h>
#import <notify.h>
#import <objc/runtime.h>
#import <signal.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import <sys/resource.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <time.h>
#import <unistd.h>
#import "GameModePolicy.h"
#import "GameModePrefs.h"
#import "GMInstalledGames.h"
#import "Release.h"

// BKSApplicationState constants from AssertionServices / BackBoardServices
enum {
    BKSAppStateForegroundRunning = 8,
};

@interface NSObject (GMBKSRuntime)
- (unsigned int)applicationStateForApplication:(NSString *)bundleID;
- (NSDictionary *)applicationInfoForApplication:(NSString *)bundleID;
@end

static dispatch_queue_t GMQueue = NULL;
static GMConfig GMCurrentConfig;
static id GMStateMonitor = nil;
static bool GMEngaged = false;
static pid_t GMBoostedGamePID = 0;
static NSString *GMActiveGameName = nil;
static NSMutableDictionary<NSNumber *, NSNumber *> *GMThrottledOrigPrios = nil;

static int GMStateToken = -1;
static int GMCountToken = -1;
static int GMPidToken = -1;
static NSString *GMLastLogKey = nil;

static void GMLogMessage(NSString *msg) {
    mkdir(GM_LOG_DIR, 0755);
    struct stat st;
    if (stat(GM_LOG_PATH, &st) == 0 && st.st_size >= GM_MAX_LOG_BYTES) {
        rename(GM_LOG_PATH, GM_LOG_OLD_PATH);
    }
    FILE *fp = fopen(GM_LOG_PATH, "a");
    if (!fp) return;
    time_t now = time(NULL);
    struct tm tmNow;
    localtime_r(&now, &tmNow);
    char ts[32];
    strftime(ts, sizeof(ts), "%Y-%m-%d %H:%M:%S", &tmNow);
    fprintf(fp, "[%s] %s\n", ts, msg.UTF8String);
    fclose(fp);
    chmod(GM_LOG_PATH, 0644);
}

static void GMLogOnce(NSString *key, NSString *msg) {
    if (GMLastLogKey && [GMLastLogKey isEqualToString:key]) return;
    GMLastLogKey = [key copy];
    GMLogMessage(msg);
}

static void GMInitStateMonitor(void) {
    dlopen("/System/Library/PrivateFrameworks/AssertionServices.framework/AssertionServices", RTLD_LAZY | RTLD_LOCAL);
    dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_LAZY | RTLD_LOCAL);
    Class cls = objc_getClass("BKSApplicationStateMonitor");
    if (cls) {
        GMStateMonitor = [[cls alloc] init];
    }
}

// Cache identifiers only on launch, inventory changes and preference changes.
static NSArray<NSDictionary *> *GMExtraGames;
static NSUInteger GMCandidateCount;
static void GMReloadGames(void) {
    NSArray *rows=GMInstalledGames();
    GMCandidateCount=rows.count;
    NSMutableArray *active=[NSMutableArray array];
    for (NSDictionary *row in rows) if ([row[@"on"] boolValue]) [active addObject:row];
    GMExtraGames=[active copy];
}

static void GMWriteStatusPlist(void) {
    NSDictionary *status = @{
        @"Version": @GM_VERSION,
        @"Mode": @((int)GMCurrentConfig.mode),
        @"Engaged": @(GMEngaged),
        @"ActiveGame": GMActiveGameName ?: @"",
        @"BoostedPID": @((int)GMBoostedGamePID),
        @"ThrottledCount": @(GMThrottledOrigPrios.count),
        @"DaemonPID": @((int)getpid()),
        @"MonitorReady": @(GMStateMonitor != nil),
        @"OtherAppCount": @(GMCandidateCount),
        @"ExtraGameCount": @(GMExtraGames.count),
    };
    if ([status writeToFile:@GM_STATUS_PLIST atomically:YES]) {
        chmod(GM_STATUS_PLIST, 0644);
    }
}

static void GMPublishState(void) {
    if (GMStateToken >= 0) {
        uint64_t s = GM_STATE_RUNNING;
        if (GMEngaged) s |= GM_STATE_ENGAGED;
        if (GMBoostedGamePID > 0) s |= GM_STATE_GAME_BOOST;
        s |= (((uint64_t)((int)GMCurrentConfig.mode & 0x7)) << GM_STATE_MODE_SHIFT);
        // notify_set_state alone does not wake the wallpaper listener.
        // Publish after the write, once per transition, not on every poll.
        static uint64_t lastPosted = 0;
        if (notify_set_state(GMStateToken, s) == NOTIFY_STATUS_OK && s != lastPosted &&
            notify_post(GM_STATE) == NOTIFY_STATUS_OK) lastPosted = s;
    }
    if (GMCountToken >= 0) {
        notify_set_state(GMCountToken, (uint64_t)GMThrottledOrigPrios.count);
    }
    if (GMPidToken >= 0) {
        notify_set_state(GMPidToken, (uint64_t)getpid());
    }
    GMWriteStatusPlist();
}

static bool GMForegroundMatch(NSString *bid, NSString *title, NSString **outName, pid_t *outPID) {
    if ([GMStateMonitor applicationStateForApplication:bid] != BKSAppStateForegroundRunning) return false;
    if (outName) *outName=title;
    if (outPID && [GMStateMonitor respondsToSelector:@selector(applicationInfoForApplication:)]) {
        NSDictionary *info=[GMStateMonitor applicationInfoForApplication:bid];
        id pid=info[@"SBApplicationStateProcessIDKey"];
        if ([pid respondsToSelector:@selector(intValue)]) *outPID=[pid intValue];
    }
    return true;
}

static bool GMFindForegroundGame(NSString **outName, pid_t *outPID) {
    if (outName) *outName=nil;
    if (outPID) *outPID=0;
    if (![GMStateMonitor respondsToSelector:@selector(applicationStateForApplication:)]) return false;
    for (int i=0; i<GM_KNOWN_GAME_COUNT; i++) {
        if (!GMCurrentConfig.game_enabled[i]) continue;
        const GMGameEntry *game=&kGMKnownGames[i];
        NSString *title=@(game->display_name);
        if (GMForegroundMatch(@(game->bundle_id),title,outName,outPID)) return true;
        const char *alt=GMAlternateBundleID(game);
        if (alt && GMForegroundMatch(@(alt),title,outName,outPID)) return true;
    }
    for (NSDictionary *row in GMExtraGames)
        if (GMForegroundMatch(row[@"id"],row[@"name"],outName,outPID)) return true;
    return false;
}

static void GMRestoreAllPriorities(void) {
    if (GMBoostedGamePID > 0) {
        setpriority(PRIO_PROCESS, (id_t)GMBoostedGamePID, 0);
        GMBoostedGamePID = 0;
    }
    NSArray<NSNumber *> *pids = [GMThrottledOrigPrios allKeys];
    for (NSNumber *pidNum in pids) {
        int orig = [GMThrottledOrigPrios[pidNum] intValue];
        setpriority(PRIO_PROCESS, (id_t)[pidNum intValue], orig);
    }
    [GMThrottledOrigPrios removeAllObjects];
}

static void GMThrottleNoisyDaemons(void) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0 || size == 0) return;
    size += size / 8;
    struct kinfo_proc *procs = (struct kinfo_proc *)malloc(size);
    if (!procs) return;
    if (sysctl(mib, 4, procs, &size, NULL, 0) != 0) {
        free(procs);
        return;
    }
    size_t count = size / sizeof(struct kinfo_proc);
    NSMutableSet<NSNumber *> *alive = [NSMutableSet set];
    for (size_t i = 0; i < count; i++) {
        pid_t pid = procs[i].kp_proc.p_pid;
        const char *comm = procs[i].kp_proc.p_comm;
        if (pid <= 1) continue;
        NSNumber *pidKey = @(pid);
        [alive addObject:pidKey];
        if (!GMIsThrottleableHog(comm)) continue;
        if (!GMThrottledOrigPrios[pidKey]) {
            errno = 0;
            int orig = getpriority(PRIO_PROCESS, (id_t)pid);
            if (errno != 0) orig = 0;
            if (setpriority(PRIO_PROCESS, (id_t)pid, 20) == 0) {
                GMThrottledOrigPrios[pidKey] = @(orig);
            }
        }
    }
    free(procs);
    // Prune exited PIDs from map
    for (NSNumber *pidKey in [GMThrottledOrigPrios allKeys]) {
        if (![alive containsObject:pidKey]) {
            [GMThrottledOrigPrios removeObjectForKey:pidKey];
        }
    }
}

static void GMTick(const char *reason) {
    NSString *fgGame = nil;
    pid_t fgPID = 0;
    bool hasGame = (GMCurrentConfig.mode == GM_MODE_AUTO) && GMFindForegroundGame(&fgGame, &fgPID);
    bool wantEngage = GMShouldEngage(GMCurrentConfig.mode, hasGame);

    if (wantEngage) {
        GMThrottleNoisyDaemons();
        if (GMCurrentConfig.boost_game_cpu && fgPID > 1 && fgPID != GMBoostedGamePID) {
            if (GMBoostedGamePID > 0) {
                setpriority(PRIO_PROCESS, (id_t)GMBoostedGamePID, 0);
            }
            if (setpriority(PRIO_PROCESS, (id_t)fgPID, -5) == 0) {
                GMBoostedGamePID = fgPID;
            }
        }
        GMActiveGameName = fgGame ?: (GMCurrentConfig.mode == GM_MODE_MANUAL ? @"手动常开" : @"游戏模式");
        if (!GMEngaged) {
            GMEngaged = true;
            GMLogMessage([NSString stringWithFormat:
                @"Game Mode ENGAGED (%s): target=%@ gamePID=%d throttled=%lu",
                reason, GMActiveGameName, (int)GMBoostedGamePID,
                (unsigned long)GMThrottledOrigPrios.count]);
        }
    } else {
        if (GMEngaged || GMThrottledOrigPrios.count > 0 || GMBoostedGamePID > 0) {
            unsigned long prev = (unsigned long)GMThrottledOrigPrios.count;
            GMRestoreAllPriorities();
            GMEngaged = false;
            GMActiveGameName = nil;
            GMLogMessage([NSString stringWithFormat:
                @"Game Mode STANDBY (%s): restored %lu background processes",
                reason, prev]);
        } else {
            GMLogOnce([NSString stringWithFormat:@"idle:%d", (int)GMCurrentConfig.mode],
                      [NSString stringWithFormat:@"Standby (%s) mode=%@ monitor=%d",
                       reason, @(GMModeName(GMCurrentConfig.mode)), GMStateMonitor ? 1 : 0]);
        }
    }
    GMPublishState();
}

static void GMShutdownCleanly(int sig) {
    GMRestoreAllPriorities();
    GMEngaged = false;
    GMActiveGameName = nil;
    GMLogMessage([NSString stringWithFormat:@"gamemoded exiting on signal %d; priorities restored", sig]);
    if (GMStateToken >= 0 && notify_set_state(GMStateToken, 0) == NOTIFY_STATUS_OK)
        notify_post(GM_STATE);
    if (GMCountToken >= 0) notify_set_state(GMCountToken, 0);
    if (GMPidToken >= 0) notify_set_state(GMPidToken, 0);
    exit(0);
}

int main(int argc, char **argv) {
    (void)argc; (void)argv;
    @autoreleasepool {
        GMQueue = dispatch_queue_create("com.tony.gamemode.daemon", DISPATCH_QUEUE_SERIAL);
        GMThrottledOrigPrios = [NSMutableDictionary dictionary];
        GMCurrentConfig = GMReadConfig();
        GMInitStateMonitor();

        notify_register_check(GM_STATE, &GMStateToken);
        notify_register_check(GM_COUNT, &GMCountToken);
        notify_register_check(GM_PID, &GMPidToken);

        signal(SIGTERM, SIG_IGN);
        signal(SIGINT, SIG_IGN);
        dispatch_source_t sigTerm = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, GMQueue);
        dispatch_source_set_event_handler(sigTerm, ^{ GMShutdownCleanly(SIGTERM); });
        dispatch_resume(sigTerm);
        dispatch_source_t sigInt = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0, GMQueue);
        dispatch_source_set_event_handler(sigInt, ^{ GMShutdownCleanly(SIGINT); });
        dispatch_resume(sigInt);

        GMLogMessage([NSString stringWithFormat:
            @"gamemoded %s started pid=%d mode=%@ monitor=%d",
            GM_VERSION, (int)getpid(), @(GMModeName(GMCurrentConfig.mode)), GMStateMonitor ? 1 : 0]);

        int prefsToken = -1;
        notify_register_dispatch(GM_PREFS_CHANGED, &prefsToken, GMQueue, ^(int token) {
            (void)token;
            @autoreleasepool {
                GMCurrentConfig = GMReadConfig();
                GMLogMessage([NSString stringWithFormat:
                    @"Prefs updated: mode=%@ boost=%d",
                    @(GMModeName(GMCurrentConfig.mode)), GMCurrentConfig.boost_game_cpu ? 1 : 0]);
                GMReloadGames();
                GMTick("prefs");
            }
        });

        int installToken=-1, removeToken=-1;
        __block uint64_t inventoryGeneration=0;
        void (^changed)(int)=^(int token) {
            (void)token;
            uint64_t revision=++inventoryGeneration;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), GMQueue, ^{
                if (revision != inventoryGeneration) return;
                @autoreleasepool { GMReloadGames(); GMTick("apps"); }
            });
        };
        notify_register_dispatch("com.apple.mobile.application_installed",&installToken,GMQueue,changed);
        notify_register_dispatch("com.apple.mobile.application_uninstalled",&removeToken,GMQueue,changed);

        int pingToken = -1;
        notify_register_dispatch(GM_PING, &pingToken, GMQueue, ^(int token) {
            (void)token;
            @autoreleasepool {
                GMPublishState();
                notify_post(GM_PONG);
            }
        });

        // Stage Manager can publish a transition before the foreground
        // bit settles. Coalesce bursts and keep the poll for missed events.
        int frontToken = -1;
        __block uint64_t frontGeneration = 0;
        notify_register_dispatch("com.apple.springboard.frontmostapplicationchanged", &frontToken,
                                 GMQueue, ^(int token) {
            (void)token;
            if (GMCurrentConfig.mode != GM_MODE_AUTO) return;
            const uint64_t generation = ++frontGeneration;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), GMQueue, ^{
                if (generation != frontGeneration || GMCurrentConfig.mode != GM_MODE_AUTO) return;
                @autoreleasepool { GMTick("foreground"); }
            });
        });

        // 3-second lightweight foreground poll (zero SpringBoard injection)
        dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, GMQueue);
        dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC),
                                  3 * NSEC_PER_SEC, 1 * NSEC_PER_SEC);
        dispatch_source_set_event_handler(timer, ^{
            @autoreleasepool { GMTick("poll"); }
        });
        dispatch_resume(timer);

        dispatch_async(GMQueue, ^{
            @autoreleasepool { GMReloadGames(); GMTick("startup"); }
            // LaunchServices may still be starting on a userspace reboot.
            if (!GMCandidateCount) dispatch_after(dispatch_time(DISPATCH_TIME_NOW,15*NSEC_PER_SEC), GMQueue, ^{
                @autoreleasepool { GMReloadGames(); GMTick("retry"); }
            });
        });
        dispatch_main();
    }
    return 0;
}
