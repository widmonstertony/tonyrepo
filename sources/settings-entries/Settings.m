// Two independent PreferenceBundles. Keep the SpringBoard preference domains and defaults intact.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <notify.h>

@interface NSObject (TonySettings)
+ (id)groupSpecifierWithName:(NSString *)name;
+ (id)preferenceSpecifierNamed:(NSString *)name target:(id)target set:(SEL)set
                          get:(SEL)get detail:(Class)detail cell:(NSInteger)type edit:(Class)edit;
- (void)setValues:(NSArray *)values titles:(NSArray *)titles;
- (void)setProperty:(id)value forKey:(NSString *)key;
@end

#if VOLUME
#define TONY_DOMAIN "com.tony.reversevolume"
#define CONTROLLER "TonyVolumeSettingsController"
#else
#define TONY_DOMAIN "com.tony.netstatus"
#define CONTROLLER "TonySpeedSettingsController"
#endif

static BOOL flag(CFStringRef key) {
    CFPropertyListRef value = CFPreferencesCopyAppValue(key, CFSTR(TONY_DOMAIN));
    if (!value) return YES;
    BOOL on = CFEqual(value, kCFBooleanTrue);
    CFRelease(value);
    return on;
}
static id readChoice(id self, SEL cmd, id specifier) {
    CFPreferencesAppSynchronize(CFSTR(TONY_DOMAIN));
    BOOL enabled = flag(CFSTR("Enabled"));
#if VOLUME
    return @(!enabled ? 0 : flag(CFSTR("LandscapeOnly")) ? 1 : 2);
#else
    return @(enabled);
#endif
}
static void saveChoice(id self, SEL cmd, NSNumber *choice, id specifier) {
    if (![choice isKindOfClass:NSNumber.class]) return;
    NSInteger mode = choice.integerValue;
    if (mode < 0 || mode > (VOLUME ? 2 : 1)) return;
    CFPreferencesSetAppValue(CFSTR("Enabled"), mode ? kCFBooleanTrue : kCFBooleanFalse, CFSTR(TONY_DOMAIN));
#if VOLUME
    // Retain the last orientation when disabled. Publish both flags in one notification.
    if (mode) CFPreferencesSetAppValue(CFSTR("LandscapeOnly"), mode == 1 ? kCFBooleanTrue : kCFBooleanFalse, CFSTR(TONY_DOMAIN));
#endif
    if (CFPreferencesAppSynchronize(CFSTR(TONY_DOMAIN))) notify_post(TONY_DOMAIN "/changed");
}
static NSArray *specifiers(id self, SEL cmd) {
    static char token;
    NSArray *existing = objc_getAssociatedObject(self, &token);
    if (existing) return existing;
    NSString *language = NSLocale.preferredLanguages.firstObject.lowercaseString;
    BOOL chinese = [language hasPrefix:@"zh"];
    BOOL traditional = [language containsString:@"hant"] || [language hasPrefix:@"zh-tw"] ||
                       [language hasPrefix:@"zh-hk"] || [language hasPrefix:@"zh-mo"];
    Class ps = NSClassFromString(@"PSSpecifier");
    if (!ps) return @[];
#if VOLUME
    NSString *title = !chinese ? @"Reverse volume keys" : traditional ? @"反轉實體音量鍵" : @"反转实体音量键";
    NSString *note = !chinese ? @"Landscape swaps the buttons only when the iPad is horizontal. All swaps them in both orientations. Off restores the system behavior."
        : traditional ? @"「僅橫向」會在 iPad 橫放時對調音量鍵，直放時維持原方向。選擇「所有方向」會一直對調，關閉則恢復系統行為。"
        : @"「仅横屏」在 iPad 横放时对调音量键，竖放时保持原方向。选「所有方向」会一直对调，关闭则恢复系统行为。";
#else
    NSString *title = !chinese ? @"Show network speed" : traditional ? @"顯示即時網速" : @"显示实时网速";
    NSString *note = !chinese ? @"Speed appears in the status bar. After installing new runtime code, save your work and restart SpringBoard once. Switching this setting takes effect immediately."
        : traditional ? @"網速顯示在狀態列。首次安裝或更新執行程式後，請先儲存工作，再重新啟動一次 SpringBoard。切換此開關立即生效。"
        : @"网速显示在状态栏。首次安装或更新运行代码后，请先保存工作，再重启一次 SpringBoard。切换此开关立即生效。";
#endif
    NSObject *group = [ps groupSpecifierWithName:VOLUME ? title : nil];
    [group setProperty:note forKey:@"footerText"];
    id control = [ps preferenceSpecifierNamed:title target:self
        set:sel_registerName("tonySaveChoice:specifier:") get:sel_registerName("tonyReadChoice:")
        detail:Nil cell:VOLUME ? 9 : 6 edit:Nil];
#if VOLUME
    NSArray *labels = !chinese ? @[@"Off", @"Landscape", @"All"]
        : traditional ? @[@"關閉", @"僅橫向", @"所有方向"] : @[@"关闭", @"仅横屏", @"所有方向"];
    [control setValues:@[@0, @1, @2] titles:labels];
#endif
    NSArray *list = @[group, control];
    objc_setAssociatedObject(self, &token, list, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    Ivar ivar = class_getInstanceVariable(NSClassFromString(@"PSListController"), "_specifiers");
    if (ivar) object_setIvar(self, ivar, list);
    return list;
}

__attribute__((constructor)) static void registerPreferences(void) {
    Class base = objc_getClass("PSListController");
    if (!base || objc_getClass(CONTROLLER)) return;
    Class controller = objc_allocateClassPair(base, CONTROLLER, 0);
    if (!controller) return;
    class_addMethod(controller, sel_registerName("specifiers"), (IMP)specifiers, "@@:");
    class_addMethod(controller, sel_registerName("tonyReadChoice:"), (IMP)readChoice, "@@:@");
    class_addMethod(controller, sel_registerName("tonySaveChoice:specifier:"), (IMP)saveChoice, "v@:@@");
    objc_registerClassPair(controller);
}
