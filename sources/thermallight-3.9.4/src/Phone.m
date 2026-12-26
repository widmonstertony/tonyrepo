#import <UIKit/UIKit.h>
#import <notify.h>
#import <sys/sysctl.h>
#import "PhonePolicy.h"
#define TP_DOMAIN CFSTR("com.tony.thermalcontrol.phone")
#define TP_CHANGE "com.tony.thermalcontrol.phone/changed"

static bool TPEnabled(void) {
    CFPreferencesAppSynchronize(TP_DOMAIN);
    Boolean valid = false;
    Boolean active=CFPreferencesGetAppBooleanValue(CFSTR("Restore"),TP_DOMAIN,&valid);
    if (valid) return active;
    CFStringRef legacy=CFSTR("com.codex.thermallight");
    CFPreferencesAppSynchronize(legacy);
    active=CFPreferencesGetAppBooleanValue(CFSTR("Enabled"),legacy,&valid);
    return valid && active;
}

#ifdef TP_SETTINGS
#import <objc/message.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <IOKit/IOKitLib.h>
@interface NSObject (TPhonePrefs)
+ (id)groupSpecifierWithName:(NSString *)name;
+ (id)preferenceSpecifierNamed:(NSString *)name target:(id)target set:(SEL)setter get:(SEL)getter detail:(Class)detail cell:(NSInteger)cellType edit:(Class)edit;
- (void)setButtonAction:(SEL)action;
- (void)setProperty:(id)prop forKey:(NSString *)key;
- (void)reloadSpecifiers;
@end

static id TPTemperature(id owner,SEL cmd,id spec) {
    (void)owner;(void)cmd;(void)spec;
    io_service_t battery=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("AppleSmartBattery"));
    if (!battery) return @"无读数";
    id value=CFBridgingRelease(IORegistryEntryCreateCFProperty(battery,CFSTR("Temperature"),kCFAllocatorDefault,0));
    IOObjectRelease(battery);
    if (![value isKindOfClass:NSNumber.class]) return @"无读数";
    double c=[value doubleValue]/100.;
    if (!isfinite(c) || c < -40 || c > 100) return @"无读数";
    return [NSString stringWithFormat:@"%.1f °C",c];
}
static id TPThermal(id owner,SEL cmd,id spec) {
    (void)owner;(void)cmd;(void)spec;
    NSInteger i = NSProcessInfo.processInfo.thermalState;
    return i>=0 && i<=3 ? @[@"正常",@"升温",@"较热",@"临界"][i] : @"未知";
}
static id TPLevel(id owner,SEL cmd,id spec) {
    (void)owner;(void)cmd;(void)spec;
    return [NSString stringWithFormat:@"%.0f%%",UIScreen.mainScreen.brightness*100];
}
static id TPRead(id owner,SEL cmd,id spec) {
    (void)owner;(void)cmd;(void)spec;
    return @(TPEnabled());
}
static void TPWrite(id owner,SEL cmd,id val,id spec) {
    (void)owner;(void)cmd;(void)spec;
    CFPreferencesSetAppValue(CFSTR("Restore"),[val boolValue]?kCFBooleanTrue:kCFBooleanFalse,TP_DOMAIN);
    CFPreferencesAppSynchronize(TP_DOMAIN);
    notify_post(TP_CHANGE);
}
#else
static TPState cycle;
static int screenToken = -1;
static void TPCoolingChanged(void) {
    NSProcessInfo *proc=NSProcessInfo.processInfo;
    uint64_t display=0;
    bool on=screenToken>=0 && notify_get_state(screenToken,&display)==NOTIFY_STATUS_OK && display==1;
    double value=TPTransition(&cycle,TPEnabled(),on,proc.lowPowerModeEnabled,
                              (int)proc.thermalState,UIScreen.mainScreen.brightness);
    if (value>=0) UIScreen.mainScreen.brightness=value;
}
__attribute__((constructor)) static void TPInit(void) {
    dispatch_async(dispatch_get_main_queue(),^{
        char model[64]={0};size_t n=sizeof(model);
        if (sysctlbyname("hw.machine",model,&n,NULL,0) || strncmp(model,"iPhone",6)) return;
        NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
        [nc addObserverForName:NSProcessInfoThermalStateDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){TPCoolingChanged();}];
        [nc addObserverForName:NSProcessInfoPowerStateDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){cycle=(TPState){0};}];
        int token=-1;
        notify_register_dispatch(TP_CHANGE,&token,dispatch_get_main_queue(),^(__unused int t){cycle=(TPState){0};});
        notify_register_dispatch("com.apple.iokit.hid.displayStatus",&screenToken,dispatch_get_main_queue(),^(__unused int t){cycle=(TPState){0};});
    });
}
#endif
