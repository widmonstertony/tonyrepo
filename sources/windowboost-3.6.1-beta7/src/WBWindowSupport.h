static NSString *WBCurrentBundle(id vc) {
    id a=WBGetObject(WBGetObject(vc,"sceneHandle"),"application");
    NSString *name=WBGetObject(a,"bundleIdentifier");
    return [name isKindOfClass:NSString.class]?name:nil;
}
static NSString *WBWindowTitle(id vc) {
    id app=WBGetObject(WBGetObject(vc,"sceneHandle"),"application");
    NSString *name=WBGetObject(app,"displayName");
    return [name isKindOfClass:NSString.class] && name.length?name:WBText(@"应用菜单",@"App 選單",@"App Menu");
}
static void WBOpenCommandBar(id vc,BOOL windows) {
    NSString *bid=WBCurrentBundle(vc);
    if (!bid.length) return;
    NSString *topic=[NSString stringWithFormat:@"com.tony.windowboost.%@.%@",windows?@"windows":@"menu",bid];
    notify_post(topic.UTF8String);
}
static void WBPairAfterMove(UIViewController *vc,UIView *sender,WBPlace side) {
    __weak UIViewController *owner=vc;
    __weak UIView *button=sender;
    __weak id handle=WBGetObject(vc,"sceneHandle");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,650*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if (!handle || !button.window || WBGetObject(owner,"sceneHandle")!=handle ||
            !WBPresent(button.superview) || !WBState.enabled) return;
        // Match only a newly visible window that joins the original stage.
        NSMutableSet *old=[NSMutableSet set];
        for (UIViewController *c in WBControllers.allObjects) {
            UIView *host=WBContainer(c.viewIfLoaded);
            id h=WBGetObject(c,"sceneHandle");
            if (h && WBPresent(host) && host.transform.a>.91) [old addObject:h];
        }
        WBPerform(owner,@[@"addToSetAction"],button);
        __block int remaining=75,stable=0;
        __block __weak id last=nil;
        [NSTimer scheduledTimerWithTimeInterval:.25 repeats:YES block:^(NSTimer *t){
            UIView *base=WBContainer(button);
            if (!WBState.enabled || !--remaining || !handle || !button.window ||
                WBGetObject(owner,"sceneHandle")!=handle || !WBPinAllowed()) { [t invalidate];return; }
            if (WBSwitching() || !WBPresent(base) || base.transform.a<.91) return;
            for (UIViewController *peer in WBControllers.allObjects) {
                id h=WBGetObject(peer,"sceneHandle");
                if (!h || h==handle || [old containsObject:h]) continue;
                UIView *v=objc_getAssociatedObject(peer,kWBPillAssocKey);
                UIView *host=WBContainer(v);
                if (!WBPresent(v.superview) || !host || host.superview!=base.superview ||
                    host.transform.a<.99 || host.transform.a>1.001 || host.layer.animationKeys.count ||
                    !CGRectContainsPoint(host.superview.bounds,host.center)) continue;
                if (host==base && !WBAttributes(WBGetObject(host,"appLayout"),WBGetObject(h,"displayItemRepresentation"))) continue;
                if (last!=h) {last=h;stable=0;}
                if (++stable<3) return;
                [t invalidate];
                UIAction *action=WBSystemAction(peer,@"maximizationAction");
                if (action && WBStartPlacement(peer,v,side==WBLeft?WBRight:WBLeft))
                    [action performWithSender:v target:nil];
                return;
            }
        }];
    });
}
