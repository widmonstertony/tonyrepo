// WindowBoost.dylib 1.2.0: Surgical, 100% native-look iPadOS Stage Manager Unlocker.
// Fixes:
// - ZERO extra UIWindow creation inside SpringBoard (prevents touch/z-order interference).
// - ZERO mutation of SBSwitcherChamoisSettings (maxAppsOnStage/rejectDrops/allowTrueMaximize)
//   or SBSwitcherChamoisLayoutAttributes (setGridWidths/setGridHeights), preserving 100% native
//   Apple Stage Manager window stacking, z-order raising, and focus switching!
// - Safe A10X/non-M Stage Manager & External Display unlock via pure ObjC SBPlatformController
//   hooks + ARM64 prologue-verified MGGetBoolAnswer (never hooks MGCopyAnswer stub).
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import "Release.h"
#import "WindowBoostPolicy.h"

typedef void (*WBHookFn)(void *symbol, void *replace, void **result);
typedef Boolean (*WBMGGetBoolFn)(CFStringRef key);

static WBConfig WBState;
static char WBModel[64] = "unknown";
static WBMGGetBoolFn orig_MGGetBoolAnswer = NULL;
static BOOL (*orig_isChamoisSupported)(id, SEL) = NULL;
static BOOL (*orig_isChamoisExtSupported)(id, SEL) = NULL;

static NSDictionary *WBLoadDiskPrefs(void) {
    struct stat stStd, stJb;
    BOOL hasStd = (stat(WB_PREFS_PATH, &stStd) == 0);
    BOOL hasJb  = (stat(WB_PREFS_JB_PATH, &stJb) == 0);
    const char *p = NULL;
    if (hasStd && hasJb) p = (stJb.st_mtime > stStd.st_mtime) ? WB_PREFS_JB_PATH : WB_PREFS_PATH;
    else if (hasStd) p = WB_PREFS_PATH;
    else if (hasJb) p = WB_PREFS_JB_PATH;
    if (!p) return nil;
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:@(p)];
    return [d isKindOfClass:[NSDictionary class]] ? d : nil;
}

static void WBReloadConfig(void) {
    WBConfig cfg = WBDefaultConfig(WBModel);
    CFPreferencesAppSynchronize(WB_DOMAIN);
    NSDictionary *disk = WBLoadDiskPrefs();
    id (^getVal)(NSString *) = ^id(NSString *k) {
        if (disk && disk[k]) return disk[k];
        CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)k, WB_DOMAIN);
        return v ? (__bridge_transfer id)v : nil;
    };
    id v = nil;
    if ((v = getVal(@"Enabled")) && [v respondsToSelector:@selector(boolValue)]) cfg.enabled = [v boolValue];
    if ((v = getVal(@"UnlockStageManager")) && [v respondsToSelector:@selector(boolValue)]) cfg.unlock_stage_manager = [v boolValue];
    if ((v = getVal(@"UnlockExternalDisplay")) && [v respondsToSelector:@selector(boolValue)]) cfg.unlock_external_display = [v boolValue];
    WBState = WBNormalizeConfig(cfg);
}

static Boolean hook_MGGetBoolAnswer(CFStringRef key) {
    if (WBState.enabled && WBState.unlock_stage_manager && key) {
        char buf[128];
        if (CFStringGetCString(key, buf, sizeof(buf), kCFStringEncodingUTF8)) {
            if (WBIsChamoisCapabilityKey(buf, WBState.unlock_external_display)) {
                return true;
            }
        }
    }
    return orig_MGGetBoolAnswer ? orig_MGGetBoolAnswer(key) : false;
}

static BOOL hook_isChamoisSupported(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBState.unlock_stage_manager) return YES;
    return orig_isChamoisSupported ? orig_isChamoisSupported(selfObj, _cmd) : NO;
}

static BOOL hook_isChamoisExtSupported(id selfObj, SEL _cmd) {
    if (WBState.enabled && WBState.unlock_stage_manager && WBState.unlock_external_display) return YES;
    return orig_isChamoisExtSupported ? orig_isChamoisExtSupported(selfObj, _cmd) : NO;
}

static void WBInstallSafeMobileGestaltHook(void) {
    if (!WBState.unlock_stage_manager) return;
    WBHookFn hookFn = (WBHookFn)dlsym(RTLD_DEFAULT, "MSHookFunction");
    if (!hookFn) {
        void *ek = dlopen("/var/jb/usr/lib/libellekit.dylib", RTLD_LAZY | RTLD_GLOBAL);
        if (ek) hookFn = (WBHookFn)dlsym(ek, "MSHookFunction");
    }
    if (!hookFn) return;
    void *mg = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY | RTLD_LOCAL);
    if (!mg) return;
    void *symBool = dlsym(mg, "MGGetBoolAnswer");
    if (symBool) {
        const uint32_t *insns = (const uint32_t *)symBool;
        if (WBIsSafeHookPrologue(insns[0], insns[1])) {
            hookFn(symBool, (void *)hook_MGGetBoolAnswer, (void **)&orig_MGGetBoolAnswer);
        }
    }
}

static void WBInstallSpringBoardHooks(void) {
    if (!WBState.unlock_stage_manager) return;
    Class plat = objc_getClass("SBPlatformController");
    if (plat) {
        Method m1 = class_getInstanceMethod(plat, sel_registerName("isChamoisSupported"));
        if (m1) orig_isChamoisSupported = (BOOL (*)(id, SEL))method_setImplementation(m1, (IMP)hook_isChamoisSupported);
        Method m2 = class_getInstanceMethod(plat, sel_registerName("isChamoisExternalDisplaySupported"));
        if (m2) orig_isChamoisExtSupported = (BOOL (*)(id, SEL))method_setImplementation(m2, (IMP)hook_isChamoisExtSupported);
    }
}

__attribute__((constructor)) static void WBInit(void) {
    @autoreleasepool {
        size_t len = sizeof(WBModel);
        sysctlbyname("hw.machine", WBModel, &len, NULL, 0);
        WBReloadConfig();
        WBInstallSafeMobileGestaltHook();

        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        if ([bid isEqualToString:@"com.apple.springboard"]) {
            WBInstallSpringBoardHooks();
        }
        int token = -1;
        notify_register_dispatch(WB_PREFS_CHANGED, &token, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            WBReloadConfig();
        });
    }
}
