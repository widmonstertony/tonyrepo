// Included in WallpaperMachine.m. Everything here runs on SpringBoard's
// main queue. Never change Auto-Lock preferences or wake a sleeping display.
static WMSaverMode wmMode;
static __weak WMLiveSurfaceView *wmOwner;
static UIView *wmShade;
static NSTimeInterval wmStart, wmLastInput, wmLastTap;
static CGPoint wmTapPoint;
static BOOL wmEnded, wmTrial;
static double wmArmed, wmConsumed, wmLitSince;
static int wmLastBlock;
static BOOL wmArtInFront;
static uint32_t wmArtRemote;
static BOOL wmOwnsFallback;
static int wmLastBudget;
static int wmLimit, wmClockSeconds, wmArtSeconds;
static NSString *wmMethod;
static BOOL wmLastLocked;
static int wmScreenToken=-1;
static NSUInteger wmTaps, wmShifts;
static UIColor *wmOldBackground;
static CGFloat wmOldZ;
static int wmLastShift=-1;
static CGAffineTransform wmBaseTransform;

static id WMSingleton(NSString *name) {
    Class c=NSClassFromString(name);
    SEL sel=NSSelectorFromString(@"sharedInstance");
    if (![c respondsToSelector:sel]) return nil;
    return ((id(*)(id,SEL))objc_msgSend)(c,sel);
}
static BOOL WMFlag(id o,NSString *name) {
    SEL sel=NSSelectorFromString(name);
    if (![o respondsToSelector:sel]) return NO;
    NSMethodSignature *sig=[o methodSignatureForSelector:sel];
    return sig.numberOfArguments==2 && sig.methodReturnLength==1 &&
        ((BOOL(*)(id,SEL))objc_msgSend)(o,sel);
}
// The global coordinator is no longer a singleton on some iPadOS releases.
static id WMObjectProperty(id item,NSString *key) {
    SEL sel=NSSelectorFromString(key);
    if (![item respondsToSelector:sel]) return nil;
    NSMethodSignature *sig=[item methodSignatureForSelector:sel];
    if (sig.numberOfArguments!=2 || sig.methodReturnType[0]!='@') return nil;
    return ((id(*)(id,SEL))objc_msgSend)(item,sel);
}
static void WMKeepLit(void) {
    @try {
        id coordinator=WMSingleton(@"SBIdleTimerGlobalCoordinator");
        id backlight=WMSingleton(@"SBBacklightController");
        id app=UIApplication.sharedApplication;
        if (!coordinator) coordinator=WMObjectProperty(app,@"idleTimerGlobalCoordinator") ?:
            WMObjectProperty(app,@"_idleTimerGlobalCoordinator") ?:
            WMObjectProperty(backlight,@"idleTimerGlobalCoordinator") ?:
            WMObjectProperty(NSClassFromString(@"SBIdleTimerGlobalCoordinator"),@"sharedInstanceIfExists");
        id timer=WMObjectProperty(app,@"idleTimerController") ?: WMObjectProperty(app,@"_idleTimerController");
        // iPadOS 16 exposes resetIdleTimer, 17 requires a reason.
        // Never request an undim or wake, even on a manual power press.
        SEL reset=NSSelectorFromString(@"resetIdleTimerForReason:");
        if ([coordinator respondsToSelector:reset]) {
            NSMethodSignature *sig=[coordinator methodSignatureForSelector:reset];
            if (sig.numberOfArguments==3 && sig.methodReturnType[0]=='v' &&
                [sig getArgumentTypeAtIndex:2][0]=='@') {
                ((void(*)(id,SEL,id))objc_msgSend)(coordinator,reset,@"WallpaperMachine active lock screen");
                wmMethod=@"SBIdleTimerGlobalCoordinator.resetIdleTimerForReason:";
                return;
            }
        }
        // Earlier versions expose a parameterless reset.
        // Only call a no-argument void method while the lock display is lit.
        for (id item in @[backlight ?: NSNull.null,coordinator ?: NSNull.null,timer ?: NSNull.null,app]) {
            for (NSString *key in @[@"resetLockScreenIdleTimer",@"resetIdleTimer",@"_resetIdleTimer"]) {
                SEL sel=NSSelectorFromString(key);
                if (![item respondsToSelector:sel]) continue;
                NSMethodSignature *sig=[item methodSignatureForSelector:sel];
                if (sig.numberOfArguments!=2 || sig.methodReturnType[0]!='v') continue;
                ((void(*)(id,SEL))objc_msgSend)(item,sel);
                wmMethod=[NSString stringWithFormat:@"%@.%@",NSStringFromClass([item class]),key];
                return;
            }
        }
        if (!UIApplication.sharedApplication.idleTimerDisabled) {
            UIApplication.sharedApplication.idleTimerDisabled=YES;
            wmOwnsFallback=YES;
        }
        wmMethod=@"UIApplication";
    } @catch (NSException *e) { (void)e; wmMethod=@"unavailable"; }
}
static void WMReleaseLit(void) {
    @try {
        if (wmOwnsFallback) UIApplication.sharedApplication.idleTimerDisabled=NO;
    } @catch (NSException *e) { (void)e; }
    wmOwnsFallback=NO;
}

// Cover Sheet and the status bar can be hosted by different windows.
// Use our own removable opacity animation. Never overwrite UIKit's alpha.
static NSHashTable<CALayer *> *wmStatusLayers;
static NSUInteger wmStatusCount;
static NSString *const wmOpacityKey=@"com.tony.wallpapermachine.saver.hide";
static NSHashTable<UIView *> *wmKnownBars;
static NSArray<NSString *> *WMBarTypes(void) {
    static NSArray *names;
    if (!names) names=@[@"_UIStatusBar",@"UIStatusBar_Modern",@"UIStatusBar",@"_UIStatusBarForegroundView",
             @"UIStatusBarForegroundView",@"SBStatusBarView",@"_UIStatusBarBatteryView",
             @"_UIStatusBarWifiSignalView",@"_UIStatusBarStringView",@"_UIStatusBarCellularSignalView"];
    return names;
}
// SpringBoard creates private status bar windows outside the app's scenes.
// Track only status bar UIKit objects, without modifying shared UIView methods.
static void WMObserveBars(void) {
    wmKnownBars=[NSHashTable weakObjectsHashTable];
    for (NSString *name in WMBarTypes()) {
        Class cls=NSClassFromString(name);
        if (!cls || ![cls isSubclassOfClass:UIView.class]) continue;
        SEL sel=@selector(didMoveToWindow);
        Method m=class_getInstanceMethod(cls,sel);
        if (!m) continue;
        IMP prev=method_getImplementation(m);
        IMP replacement=imp_implementationWithBlock(^(UIView *bar){
            ((void(*)(id,SEL))prev)(bar,sel);
            if (bar.window) [wmKnownBars addObject:bar];
            else [wmKnownBars removeObject:bar];
        });
        if (!class_addMethod(cls,sel,replacement,method_getTypeEncoding(m))) {
            if (WMClassOwnsSelector(cls,sel)) method_setImplementation(m,replacement);
            else imp_removeBlock(replacement);
        }
    }
}
static void WMMaskBar(UIView *v,int depth,int *remaining) {
    if (!v || depth>16 || --*remaining<0 || v.hidden || v.alpha<0.01 || v==wmOwner || v==wmShade) return;
    NSString *name=NSStringFromClass(v.class);
    // iPadOS 17 hosts the status bar in a separate STUI hierarchy above
    // Cover Sheet. Mask the foreground only, leaving window geometry alone.
    BOOL standalone=[NSStringFromClass(v.window.class) isEqualToString:@"SBStatusBarWindow"] &&
        [name isEqualToString:@"STUIStatusBarForegroundView"];
    if (standalone || [WMBarTypes() containsObject:name] || [wmKnownBars containsObject:v]) {
        if (![v.layer animationForKey:wmOpacityKey]) {
            CABasicAnimation *a=[CABasicAnimation animationWithKeyPath:@"opacity"];
            a.fromValue=@0; a.toValue=@0; a.duration=3600; a.repeatCount=HUGE_VALF;
            [v.layer addAnimation:a forKey:wmOpacityKey];
        }
        [wmStatusLayers addObject:v.layer];
        return;
    }
    for (UIView *child in v.subviews) WMMaskBar(child,depth+1,remaining);
}
static void WMSetImmersiveBar(BOOL art) {
    if (!art) {
        for (CALayer *layer in wmStatusLayers.allObjects) [layer removeAnimationForKey:wmOpacityKey];
        wmStatusLayers=nil;
        return;
    }
    if (!wmStatusLayers) wmStatusLayers=[NSHashTable weakObjectsHashTable];
    NSMutableSet *windows=[NSMutableSet set];
    if (wmOwner.window) [windows addObject:wmOwner.window];
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class]) [windows addObjectsFromArray:((UIWindowScene *)sc).windows];
    for (UIView *bar in wmKnownBars.allObjects) {
        if (!bar.window || bar.window.hidden || bar.window.screen!=UIScreen.mainScreen) continue;
        int one=1;
        WMMaskBar(bar,0,&one);
    }
    if (@available(iOS 17.0,*)) {
        for (NSString *allName in @[@"allWindowsIncludingInternalWindows:onlyVisibleWindows:",
                                    @"_allWindowsIncludingInternalWindows:onlyVisibleWindows:"]) {
            SEL all=NSSelectorFromString(allName);
            if (![UIWindow respondsToSelector:all]) continue;
            NSMethodSignature *sig=[UIWindow methodSignatureForSelector:all];
            if (sig.numberOfArguments!=4 || sig.methodReturnType[0]!='@') continue;
            id list=((id(*)(id,SEL,BOOL,BOOL))objc_msgSend)(UIWindow.class,all,YES,YES);
            if ([list isKindOfClass:NSArray.class]) [windows addObjectsFromArray:list];
        }
    }
    for (UIWindow *w in windows) {
        if (![w isKindOfClass:UIWindow.class] || w.hidden || w.screen!=UIScreen.mainScreen) continue;
        if (w!=wmOwner.window && ![NSStringFromClass(w.class) containsString:@"StatusBar"] && w.windowLevel<UIWindowLevelStatusBar-1) continue;
        int budget=900;
        WMMaskBar(w,0,&budget);
    }
    wmStatusCount=MAX(wmStatusCount,wmStatusLayers.count);
}
static void WMSaverRecord(NSString *reason) {
    NSDictionary *d=@{@"mode":@(wmMode),@"clockSeconds":@(wmClockSeconds),@"artSeconds":@(wmArtSeconds),
        @"trial":@(wmTrial),@"budget":@(wmLastBudget),@"thermal":@(NSProcessInfo.processInfo.thermalState),@"consumed":@(wmConsumed),@"event":reason,
        @"strategy":wmMethod ?: @"none",@"fpsLimit":@(wmLimit),@"taps":@(wmTaps),@"shifts":@(wmShifts),
        @"front":@(wmOwner && wmOwner.layer.zPosition>0 && wmShade.superview==wmOwner.canvas),
        @"bars":@(wmStatusCount),@"artInFront":@(wmArtInFront),@"artRemote":@(wmArtRemote),@"remote":@(wmOwner.remoteHostLayer.contextId),@"pid":@(getpid()),@"at":@(NSDate.date.timeIntervalSince1970)};
    [d writeToFile:@"/tmp/wm_saver.plist" atomically:YES];
}
static void WMSaverCap(int limit) {
    if (limit==wmLimit) return;
    wmLimit=limit;
    int token=-1;
    if (notify_register_check("com.tony.wallpapermachine/saver.fps",&token)==NOTIFY_STATUS_OK) {
        notify_set_state(token,limit);
        notify_post("com.tony.wallpapermachine/saver.fps");
        notify_cancel(token);
    }
}

static void WMFinishSaver(NSString *reason,BOOL dismissed) {
    if (dismissed) wmEnded=YES;
    if (!wmMode) return;
    WMLiveSurfaceView *s=wmOwner;
    wmMode=WMSaverOff;
    WMReleaseLit();
    WMSaverCap(0);
    WMSetImmersiveBar(NO);
    wmLifted=nil; wmShield=nil;
    [wmShade removeFromSuperview]; wmShade=nil;
    [UIView performWithoutAnimation:^{
        s.layer.sublayerTransform=CATransform3DIdentity;
        s.layer.zPosition=wmOldZ;
        s.backgroundColor=wmOldBackground;
        s.transform=wmBaseTransform;
        WMPlaceLockSurface(s);
    }];
    wmOldBackground=nil;
    WMSaverRecord(reason);
    wmOwner=nil;
    wmTrial=NO;
    wmLastTap=0;
    wmLastShift=-1;
}

// Never cover the passcode screen or an emergency UI. A double tap or a
// swipe drops only our presentation. Authentication stays with SpringBoard.
static BOOL WMHasSecureUI(UIView *root,int depth,int *remaining) {
    if (!root || root.hidden || root.alpha<0.01 || root==gLockSurface || root==wmShade) return NO;
    if (depth>14 || --*remaining<0) return NO;
    NSString *name=NSStringFromClass(root.class);
    if ([name containsString:@"PasscodeLockView"] || [name containsString:@"PasscodeEntry"] ||
        [name containsString:@"EmergencyDialer"] || [name containsString:@"PasscodeKeyboard"]) {
        UIWindow *w=root.window;
        return w && CGRectIntersectsRect([root convertRect:root.bounds toView:w],w.bounds);
    }
    for (UIView *v in root.subviews) if (WMHasSecureUI(v,depth+1,remaining)) return YES;
    return NO;
}
static BOOL WMSaverSecureUI(void) {
    id mgr=WMSingleton(@"SBLockScreenManager");
    if (WMFlag(mgr,@"isPasscodeVisible") || WMFlag(mgr,@"isPasscodeLockVisible")) return YES;
    int budget=220;
    return WMHasSecureUI(gLockSurface.canvas,0,&budget);
}
static BOOL WMExitOnSecondTap(CGPoint pt) {
    if (!wmMode) return NO;
    double now=CACurrentMediaTime();
    if (wmLastTap>0 && now-wmLastTap<0.38 && hypot(pt.x-wmTapPoint.x,pt.y-wmTapPoint.y)<52) {
        WMFinishSaver(@"doubleTap",YES);
        return YES;
    }
    wmLastTap=now; wmTapPoint=pt; wmTaps++;
    if (wmMode==WMSaverClock) wmLastInput=now;
    return NO;
}
@interface WMArtShield : UIView
@property(nonatomic) CGPoint start;
@property(nonatomic) NSTimeInterval began;
@end
@implementation WMArtShield
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (wmMode!=WMSaverArt || !WMIsDeviceLocked() || WMSaverSecureUI()) return NO;
    return [super pointInside:point withEvent:event];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (event.allTouches.count!=1) { WMFinishSaver(@"multi",YES); return; }
    self.began=touches.anyObject.timestamp;
    self.start=[touches.anyObject locationInView:self];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    CGPoint p=[touches.anyObject locationInView:self];
    if (hypot(p.x-self.start.x,p.y-self.start.y)>22) WMFinishSaver(@"swipe",YES);
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    UITouch *t=touches.anyObject;
    if (self!=wmShade || !WMIsDeviceLocked() || !WMShortTap(self.start,[t locationInView:self],t.timestamp-self.began)) return;
    WMLiveSurfaceView *s=wmOwner;
    CGPoint p=[t locationInView:s],norm;
    if (WMExitOnSecondTap(p)) return;
    CALayer *layer=s.remoteHostLayer ?: s.webView.layer ?: s.layer;
    if (!layer.superlayer || !WMNormalizedPoint([layer convertPoint:p fromLayer:s.layer],layer.bounds,&norm)) return;
    if (s.remoteHostLayer) WMSendCursorToDaemon(norm.x,norm.y,3);
    else { [s handleInteractivePoint:norm action:1]; [s handleInteractivePoint:norm action:2]; }
}
@end
static void WMSaverPresent(WMSaverMode mode, BOOL night, int seconds, int budget) {
    WMLiveSurfaceView *s=wmOwner;
    UIView *canvas=s.canvas;
    BOOL changed = wmMode!=mode || wmShade.superview!=canvas;
    wmMode=mode;
    BOOL art=mode==WMSaverArt;
    if (changed) {
        [wmShade removeFromSuperview];
        wmShade=art ? [WMArtShield new] : [UIView new];
        wmShade.userInteractionEnabled=art;
        wmShade.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        wmShade.layer.zPosition=1001;
        wmShade.accessibilityElementsHidden=YES;
        [canvas addSubview:wmShade];
        wmLifted=art ? s : nil;
        wmShield=art ? wmShade : nil;
        WMPlaceLockSurface(s);
        wmLastShift=-1;
    }
    [UIView performWithoutAnimation:^{
        wmShade.frame=canvas.bounds;
        wmShade.backgroundColor=[UIColor colorWithWhite:0 alpha:night ? 0.55 : (budget==6 ? 0.32 : (art ? 0.03 : 0.10))];
        s.layer.zPosition=art ? 1000 : wmOldZ;
        s.backgroundColor=art ? UIColor.blackColor : wmOldBackground;
    }];
    int shift=seconds/30;
    if (shift!=wmLastShift) {
        if (wmLastShift>=0) wmShifts++;
        wmLastShift=shift;
        // Move only the picture. Keep controls and their touch geometry intact.
        CGFloat x[]={-2,2,2,-2},y[]={-2,-2,2,2};
        CATransform3D move=CATransform3DMakeTranslation(x[shift%4],y[shift%4],0);
        [CATransaction begin];
        [CATransaction setAnimationDuration:changed ? 0 : 1.5];
        s.layer.sublayerTransform=CATransform3DScale(move,1.014,1.014,1);
        [CATransaction commit];
    }
    if (art) {
        NSArray *order=canvas.subviews;
        wmArtInFront = order.count>=2 && order.lastObject==wmShade && order[order.count-2]==s &&
            s.layer.zPosition>=1000 && !s.hidden && s.alpha>0.99;
        if (s.remoteHostLayer.superlayer) wmArtRemote=s.remoteHostLayer.contextId;
    }
    WMSetImmersiveBar(art);
    wmLastBudget=budget;
    WMSaverCap(budget);
    if (changed) WMSaverRecord(art ? @"art" : @"clock");
}

static void WMUpdateSaver(BOOL locked,BOOL paused) {
    BOOL lit=gScreenOn && !wmBlank;
    if (!locked || !lit) {
        WMFinishSaver(!locked ? @"unlocked" : @"screenOff",NO);
        wmLastLocked=NO;
        wmEnded=NO;
        return;
    }
    if (!wmLastLocked) {
        wmLastLocked=YES; wmLitSince=CACurrentMediaTime(); wmLastBlock=-1;
        wmEnded=NO;
        NSDictionary *d=[NSDictionary dictionaryWithContentsOfFile:kWMPrefsPath];
        wmArmed=[d[@"saverPreviewUntil"] doubleValue];
        wmConsumed=[[[NSDictionary dictionaryWithContentsOfFile:@"/tmp/wm_saver.plist"] objectForKey:@"consumed"] doubleValue];
    }
    double now=CACurrentMediaTime();
    BOOL trial=wmMode ? wmTrial : (wmArmed>NSDate.date.timeIntervalSince1970 && wmArmed>wmConsumed);
    WMSaverOptions p=gPrefs.saver;
    if (!wmMode && ((!trial && !p.mode) || wmEnded)) return;
    // A lock event often precedes the screen-off event by a fraction of a
    // second. Consume a one-shot preview only after the display has settled.
    if (!wmMode && now-wmLitSince<0.65) return;
    WMLiveSurfaceView *s=gLockSurface;
    UIView *canvas=s.canvas;
    UIWindow *w=canvas.window;
    UIDevice *dev=UIDevice.currentDevice;
    if (!dev.batteryMonitoringEnabled) dev.batteryMonitoringEnabled=YES;
    BOOL external=dev.batteryState==UIDeviceBatteryStateCharging || dev.batteryState==UIDeviceBatteryStateFull;
    BOOL low=NSProcessInfo.processInfo.lowPowerModeEnabled || (!external && dev.batteryLevel>=0 && dev.batteryLevel<=0.15);
    NSInteger thermal=NSProcessInfo.processInfo.thermalState;
    BOOL hot=!WMSaverBudget((int)thermal,NO);
    BOOL visible=w && !w.hidden && w.alpha>0.95 && !canvas.hidden && canvas.alpha>0.95 &&
        s.window==w && !s.hidden && [s superview]==canvas && !CGRectIsEmpty(w.bounds);
    BOOL secure=NO, centered=NO;
    if (visible) {
        CGRect r=[canvas convertRect:canvas.bounds toView:w];
        centered=CGRectContainsPoint(r,CGPointMake(CGRectGetMidX(w.bounds),CGRectGetMidY(w.bounds)));
        secure=WMSaverSecureUI();
        visible=centered && !secure;
    }
    if (wmMode && s!=wmOwner) { WMFinishSaver(@"changed",NO); return; }
    BOOL active=!paused && gPrefs.enabled && gPrefs.showLock && s.loadedKey.length && !UIAccessibilityIsVoiceOverRunning();
    if (!wmMode && !trial && p.chargingOnly && dev.batteryState==UIDeviceBatteryStateUnknown) return;
    WMSaverInputs inputs={locked,lit,visible,active,external,low,hot,wmEnded,trial,
        wmMode ? now-wmStart : 0,wmMode ? now-wmLastInput : 0};
    WMSaverMode mode=WMDecideSaver(p,inputs);
    if (!mode) {
        int block=(!visible) | ((!active)<<1) | (low<<2) | (hot<<3) | (secure<<4) | ((!centered)<<5);
        if (!wmMode && block!=wmLastBlock) {
            wmLastBlock=block;
            [@{@"at":@(NSDate.date.timeIntervalSince1970),@"secure":@(secure),@"centered":@(centered),
                @"visible":@(visible),@"active":@(active),@"window":@(!!w),@"external":@(external),
                @"thermal":@(NSProcessInfo.processInfo.thermalState),@"low":@(low),@"paused":@(paused),
                @"locked":@(locked),@"voiceOver":@(UIAccessibilityIsVoiceOverRunning()),@"trial":@(trial)}
                writeToFile:@"/tmp/wm_saver_status.plist" atomically:YES];
        }
        if (wmMode) WMFinishSaver(hot ? @"thermal" : low ? @"battery" : !visible ? @"systemUI" :
            (!external && p.chargingOnly && !trial) ? @"unplugged" : @"finished",YES);
        return;
    }
    if (!wmMode) {
        wmStart=wmLastInput=now;
        wmClockSeconds=wmArtSeconds=0;
        wmTaps=wmShifts=wmStatusCount=0; wmArtInFront=NO; wmArtRemote=0;
        wmOwner=s; wmTrial=trial;
        if (trial) wmConsumed=wmArmed;
        wmOldZ=s.layer.zPosition;
        wmOldBackground=s.backgroundColor;
        wmBaseTransform=s.transform;
    }
    WMKeepLit();
    NSInteger h=[NSCalendar.currentCalendar component:NSCalendarUnitHour fromDate:NSDate.date];
    int seconds=(int)(now-wmStart);
    if (wmMode==WMSaverClock) wmClockSeconds=seconds;
    if (wmMode==WMSaverArt) wmArtSeconds=seconds-wmClockSeconds;
    BOOL night=p.night && (h>=22 || h<7);
    WMSaverPresent(mode,night,seconds,WMSaverBudget((int)thermal,night));
    static int lastSample=-1;
    if (seconds!=lastSample && (seconds%10)<2 && seconds<=65) {
        lastSample=seconds;
        WMSaverRecord(@"running");
    }
}
