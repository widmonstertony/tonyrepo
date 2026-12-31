#import "WBZoom.h"
// Query the current window each time: Stage Manager can change its actions
// after a split, a screen transition, or when an external display disconnects.
static NSString *WBText(NSString *cn, NSString *tw, NSString *en) {
    NSString *language = NSLocale.preferredLanguages.firstObject.lowercaseString;
    if (![language hasPrefix:@"zh"]) return en;
    return ([language containsString:@"hant"] || [language hasPrefix:@"zh-tw"] ||
            [language hasPrefix:@"zh-hk"] || [language hasPrefix:@"zh-mo"]) ? tw : cn;
}
static UIAction *WBSystemAction(id vc, NSString *key) {
    if (!vc || !WBState.enabled || !WBLiquidGlassControlsEnabled) return nil;
    @try {
        SEL sel = NSSelectorFromString(key);
        Method method = class_getInstanceMethod(object_getClass(vc),sel);
        if (!method || method_getNumberOfArguments(method)!=2 ||
            method_getTypeEncoding(method)[0]!='@') return nil;
        UIAction *action = ((id (*)(id, SEL))objc_msgSend)(vc, sel);
        if (![action isKindOfClass:UIAction.class] ||
            (action.attributes & (UIMenuElementAttributesHidden|UIMenuElementAttributesDisabled))) return nil;
        return action;
    } @catch (__unused NSException *error) { return nil; }
}
static UIAction *WBFirstAction(id vc, NSArray<NSString *> *keys) {
    for (NSString *key in keys) {
        UIAction *result=WBSystemAction(vc,key);
        if (result) return result;
    }
    return nil;
}
static void WBPerform(id vc, NSArray<NSString *> *keys, UIView *sender) {
    @try {
        UIAction *action = WBFirstAction(vc,keys);
        if (action && sender.window) {
            if ([keys.firstObject isEqualToString:@"maximizationAction"]) WBStartPlacement(vc,sender,WBNormal);
            [action performWithSender:sender target:nil];
        }
    } @catch (__unused NSException *error) { }
}
static BOOL WBMultipleDisplays(id vc) {
    SEL sel=sel_registerName("_multipleSwitcherControllersAvailable");
    Method m=vc?class_getInstanceMethod(object_getClass(vc),sel):NULL;
    return m && !strcmp(method_getTypeEncoding(m),"B16@0:8") && ((BOOL(*)(id,SEL))objc_msgSend)(vc,sel);
}
