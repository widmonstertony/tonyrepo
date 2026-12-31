#include "WBDockPolicy.h"
// SpringBoard only. Identify a single Dock app by its source icon.
// Never load drag payloads or accept application-provided bundle identifiers.
static void WBDTrace(NSString *s) {
    static NSString *prev;
    if ([s isEqual:prev]) return;
    prev=[s copy];
    [s writeToFile:@"/tmp/wb_dock_state.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
static id WBDObject(id target,const char *name) {
    return WBSignature(target,sel_registerName(name),"@16@0:8")?WBGetObject(target,name):nil;
}
static NSString *WBDSource(UIView *v) {
    UIView *iconView=v;
    while (iconView && ![iconView isKindOfClass:NSClassFromString(@"SBIconView")]) iconView=iconView.superview;
    if (!iconView.window || iconView.window.screen!=UIScreen.mainScreen) return nil;
    BOOL dock=NO;
    for (UIView *p=iconView;p;p=p.superview)
        if ([NSStringFromClass(p.class) containsString:@"Dock"] ||
            [NSStringFromClass(p.class) containsString:@"Library"] ||
            [NSStringFromClass(p.class) containsString:@"Search"] ||
            [NSStringFromClass(p.class) containsString:@"Spotlight"]) {dock=YES;break;}
    if (!dock) return nil;
    id icon=WBDObject(iconView,"icon");
    id app=WBDObject(icon,"application");
    NSString *bid=WBDObject(app,"bundleIdentifier") ?: WBDObject(icon,"applicationBundleID");
    if (![bid isKindOfClass:NSString.class] || !bid.length || [bid isEqual:@"com.apple.springboard"] ||
        WBFlag(icon,"isFolderIcon",NO) || WBFlag(icon,"isDownloading",NO)) return nil;
    return bid;
}
static BOOL WBDOpen(NSString *bid) {
    id ws=WBGetObject(NSClassFromString(@"LSApplicationWorkspace"),"defaultWorkspace");
    SEL key=sel_registerName("openApplicationWithBundleID:");
    return (WBSignature(ws,key,"B24@0:8@16") || WBSignature(ws,key,"c24@0:8@16")) &&
        ((BOOL(*)(id,SEL,id))objc_msgSend)(ws,key,bid);
}
// Switcher page controllers are short-lived. Remember only weak scene
// handles that were visible on this display, never app contents.
static NSHashTable *WBDScenes;
static void WBDRemember(UIViewController *vc) {
    if (!vc.viewIfLoaded.window || vc.viewIfLoaded.window.screen!=UIScreen.mainScreen) return;
    id h=WBDObject(vc,"sceneHandle");
    if (!h || WBFlag(h,"isHostedSecureApp",NO)) return;
    if (!WBDScenes) WBDScenes=[NSHashTable weakObjectsHashTable];
    [WBDScenes addObject:h];
}
static id WBDMatch(WBSlidePanel *panel,NSString *bid,CGSize *size) {
    id match=nil;
    for (UIViewController *vc in WBControllers.allObjects) {
        id h=WBGetObject(vc,"sceneHandle");
        if (!h || ![WBDObject(WBDObject(h,"application"),"bundleIdentifier") isEqual:bid] ||
            WBFlag(h,"isHostedSecureApp",NO)) continue;
        id scene=WBGetObject(h,"sceneIfExists");
        if (!scene || !WBFlag(scene,"isValid",YES)) continue;
        CGSize s=vc.viewIfLoaded.bounds.size;
        if (s.width<120 || s.height<120 || !isfinite(s.width+s.height)) continue;
        if (WBOnStage(h,panel.stageView)) { *size=s;return h; }
        if (match && !WBSameScene(match,h)) return nil;
        match=h; *size=s;
    }
    if (match) return match;
    for (id candidate in WBDScenes.allObjects) {
        if (![WBDObject(WBDObject(candidate,"application"),"bundleIdentifier") isEqual:bid] ||
            WBFlag(candidate,"isHostedSecureApp",NO)) continue;
        id scene=WBGetObject(candidate,"sceneIfExists");
        if (!scene || !WBFlag(scene,"isValid",YES)) continue;
        if (match && !WBSameScene(match,candidate)) return nil;
        id settings=WBGetObject(scene,"settings");
        if (!WBSignature(settings,@selector(frame),"{CGRect={CGPoint=dd}{CGSize=dd}}16@0:8")) continue;
        CGSize raw=((CGRect(*)(id,SEL))objc_msgSend)(settings,@selector(frame)).size;
        if (!isfinite(raw.width+raw.height) || raw.width<120 || raw.height<120) continue;
        *size=UIInterfaceOrientationIsLandscape(panel.orientation)?CGSizeMake(raw.height,raw.width):raw;
        match=candidate;
    }
    return match;
}
static void WBDReplace(WBSlidePanel *p,NSString *bid,NSString *base,NSUInteger token,NSInteger retry,BOOL launched) {
    if (!p || token!=p.dockTicket || WBSlide!=p || !WBPinAllowed() || !p.window || p.phone || p.adjusting ||
        p.orientation!=p.window.windowScene.interfaceOrientation || !bid.length) return;
    if ([WBGetObject(p.app,"bundleIdentifier") isEqual:bid]) {
        if (p.stowed) [p unhidePanel];
        WBDTrace(@"same app"); return;
    }
    CGSize source=CGSizeZero;
    id h=WBDMatch(p,bid,&source);
    if (!h || WBSwitching() || !WBPresent(p.stageView)) {
        if (retry>=18) {WBDTrace(@"target not available");return;}
        // SpringBoard can return NO even when the asynchronous activation
        // is in progress. Wait for a real scene; do not submit another open.
        if (retry>=2 && !launched && !h && !WBSwitching()) {
            NSString *now=WBDObject(WBActiveApp(),"bundleIdentifier");
            if (now.length && base.length && ![now isEqual:base] && ![now isEqual:bid]) return;
            WBDOpen(bid); launched=YES;
        }
        __weak WBSlidePanel *weak=p;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,150*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            WBDReplace(weak,bid,base,token,retry+1,launched);
        });return;
    }
    id app=WBGetObject(h,"application");
    if (!app || WBFlag(h,"isHostedSecureApp",NO)) return;
    [p endPair];
    CGSize keep=p.stowed?p.clip.bounds.size:CGSizeMake(CGRectGetWidth(p.bounds)-20,CGRectGetHeight(p.bounds)-20);
    id old=p.handle,oldApp=p.app;
    NSString *oldID=WBDObject(oldApp,"bundleIdentifier");
    UIViewController *owner=WBOnStage(h,p.stageView);
    BOOL grouped=owner && WBSlideHasPeer(owner,p.stageView);
    BOOL creating=!old;
    BOOL swapBack=!creating && owner && !grouped && (!base.length || [base isEqual:bid]);
    NSString *back=swapBack?oldID:base;
    if (launched && retry<6) {
        __weak WBSlidePanel *weak=p;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,150*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            WBDReplace(weak,bid,base,token,retry+1,YES);
        });return;
    }
    if (!WBDScenes) WBDScenes=[NSHashTable weakObjectsHashTable];
    if (old) [WBDScenes addObject:old];
    p.floating=NO;
    if (creating) {
        keep=CGSizeMake(round(MIN(510,p.stageSize.width*.37)),round(p.stageSize.height*.68));
        p.originY=round((p.stageSize.height-keep.height)*.5);
    }
    BOOL wasFit=p.fitNarrow;
    p.fitNarrow=NO;
    BOOL wasStowed=p.stowed,wasDock=p.fromDock;
    CGSize prior=p.sourceSize;
    [p releaseContent:p.leaf!=nil || WBOnStage(p.handle,p.stageView)!=nil];[p restoreLeaf];
    p.handle=h;p.app=app;p.stowed=NO;p.fromDock=YES;p.mode=4;
    p.reference=p.sourceSize=source;p.pendingSize=CGSizeZero;p.groupMove=0;
    p.requestedCanvas=CGSizeZero;p.desiredWidth=keep.width;
    if (grouped) {
        UIAction *detach=WBFirstAction(owner,@[@"minimizeAction",@"removeFromSetAction"]);
        if (detach) {
            @try { [detach performWithSender:owner.viewIfLoaded target:nil];p.groupMove=2; }
            @catch (__unused NSException *e) {}
        }
    }
    [p update];
    if (p.preview && WBSlide==p) {
        if (creating) {
            __weak WBSlidePanel *weak=p;
            p.timer=[NSTimer scheduledTimerWithTimeInterval:.35 repeats:YES block:^(NSTimer *t){
                if (!weak) [t invalidate];else [weak update];
            }];
        }
        if (keep.width>=220 && keep.height>=190 && WBState.free_resize_grid) [p requestCanvas:keep];
        if ((swapBack || launched) && !grouped && back.length && ![back isEqual:bid] &&
            p.dockTicket==token && WBPinAllowed() && owner) {
            // The original page is now masked, so WBOnStage cannot find
            // it anymore. Use the ownership check made before the swap.
            WBDOpen(back);
        }
        WBDTrace([NSString stringWithFormat:@"swapped retry=%ld exchange=%d opened=%d",(long)retry,swapBack,launched]);return;
    }
    if (creating) { [p stop];WBDTrace(@"create failed");return; }
    if (WBSlide==p) {
        p.fitNarrow=wasFit;
        [p releaseContent:YES];[p restoreLeaf];
        p.handle=old;p.app=oldApp;p.fromDock=wasDock;p.reference=p.sourceSize=prior;p.stowed=wasStowed;
        p.requestedCanvas=CGSizeZero;[p update];[p arrangeSlide];
    }
    WBDTrace(@"target unavailable");
}
@interface WBDockLanding : UIView <UIDropInteractionDelegate>
@property(nonatomic,weak) WBSlidePanel *panel;
@property(nonatomic,weak) id<UIDragSession> source;
@property(nonatomic,copy) NSString *bid;
@property(nonatomic) BOOL accepted,creating,left;
@property(nonatomic,weak) WBDockLanding *peer;
@property(nonatomic,copy) NSString *base;
@property(nonatomic) NSUInteger token;
@end
static __weak WBDockLanding *WBDCurrent;
static void WBDClear(WBDockLanding *l) {
    if (!l) return;
    WBDockLanding *peer=l.peer;
    WBSlidePanel *p=l.panel;
    [peer removeFromSuperview];[l removeFromSuperview];
    if (l.creating && p!=WBSlide) [p stop];
}
@implementation WBDockLanding
- (BOOL)valid:(id<UIDropSession>)s {
    return WBDockCanCommit(self.source && self.source==s.localDragSession,s.items.count,
        self.panel && (self.creating?!WBSlide:self.panel==WBSlide) && self.panel.dockTicket==self.token && self.window,
        self.accepted,WBPinAllowed());
}
- (BOOL)inside:(id<UIDropSession>)s {
    CGPoint p=[s locationInView:self];
    return WBDockInside((WBBox){0,0,self.bounds.size.width,self.bounds.size.height},p.x,p.y);
}
- (BOOL)dropInteraction:(UIDropInteraction *)i canHandleSession:(id<UIDropSession>)s {
    BOOL ok=[self valid:s];WBDTrace(ok?@"local session":@"ignored");return ok;
}
- (UIDropProposal *)dropInteraction:(UIDropInteraction *)i sessionDidUpdate:(id<UIDropSession>)s {
    BOOL ok=[self valid:s] && [self inside:s];
    self.layer.borderWidth=ok?3:1;
    self.backgroundColor=[UIColor.systemBlueColor colorWithAlphaComponent:ok?.30:.09];
    UIDropProposal *proposal=[[UIDropProposal alloc] initWithDropOperation:ok?UIDropOperationCopy:UIDropOperationCancel];
    proposal.precise=YES;
    return proposal;
}
- (void)dropInteraction:(UIDropInteraction *)i sessionDidExit:(id<UIDropSession>)s {
    self.layer.borderWidth=1;self.backgroundColor=[UIColor.systemBlueColor colorWithAlphaComponent:.09];
}
- (void)dropInteraction:(UIDropInteraction *)i performDrop:(id<UIDropSession>)s {
    if (![self valid:s] || ![self inside:s]) return;
    if (self.creating) {
        if (![self.base length] || [self.base isEqual:self.bid] || !self.panel.window) return;
        self.panel.left=self.left;WBSlide=self.panel;
        __weak WBSlidePanel *pending=self.panel;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC),dispatch_get_main_queue(),^{
            if (pending && !pending.timer) [pending stop];
        });
    }
    self.peer.accepted=YES;
    self.accepted=YES;WBDTrace(@"accepted");
    __weak WBSlidePanel *p=self.panel;
    NSString *bid=self.bid,*base=self.base;NSUInteger token=self.token;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,300*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        WBDReplace(p,bid,base,token,0,NO);
    });
}
@end
// A pending drop owns no scene and is removed on cancellation. Reuse
// the same stage-aligned, touch-through surface for both landing zones.
static WBSlidePanel *WBDPrepare(NSString *base) {
    if (!base.length || WBSwitching()) return nil;
    for (UIViewController *vc in WBControllers.allObjects) {
        id handle=WBGetObject(vc,"sceneHandle");
        if (!handle || WBFlag(handle,"isHostedSecureApp",NO) ||
            ![WBDObject(WBGetObject(handle,"application"),"bundleIdentifier") isEqual:base]) continue;
        UIView *host=WBSlideContainer(vc.viewIfLoaded),*stage=host.superview;
        UIWindow *win=stage.window;
        if (!WBPresent(host) || !win || win.screen!=UIScreen.mainScreen ||
            stage.bounds.size.width<500 || stage.bounds.size.height<440 ||
            !CGRectIntersectsRect(host.frame,stage.bounds) || host.transform.a<.85) continue;
        WBSlidePanel *p=[WBSlidePanel new];
        p.stageView=stage;p.stageSize=stage.bounds.size;p.orientation=win.windowScene.interfaceOrientation;
        p.confirmed=YES;p.alpha=0;p.userInteractionEnabled=NO;
        [p buildChrome];
        if (WBAttachSurface(p,stage,win,NO)) return p;
    }
    return nil;
}
static void WBDStart(UIView *v,id<UIDragSession> s) {
    WBSlidePanel *p=WBSlide;
    if (!WBPinAllowed() || !s || s.items.count!=1 || WBDCurrent.source==s) return;
    NSString *bid=WBDSource(v);
    if (!bid) {WBDTrace(@"not app icon");return;}
    WBDClear(WBDCurrent);
    BOOL creating=!p;
    NSString *base=WBDObject(WBActiveApp(),"bundleIdentifier");
    if (creating && ![base isEqual:bid]) p=WBDPrepare(base);
    if (!p || p.phone || !p.window || p.hidden || !p.confirmed || p.adjusting) {
        WBDTrace(@"no eligible stage");return;
    }
    CGRect f=p.frame;
    WBBox b=WBDockTarget((WBBox){0,0,p.stageSize.width,p.stageSize.height},
        (WBBox){f.origin.x,f.origin.y,f.size.width,f.size.height},p.stowed,p.left);
    if (!creating && !b.w) return;
    NSUInteger ticket=++p.dockTicket;
    for (NSInteger side=0;side<(creating?2:1);side++) {
    CGRect r=creating?CGRectMake(side?p.stageSize.width-74:0,round(p.stageSize.height*.5)-96,74,192)
                     :CGRectMake(b.x,b.y,b.w,b.h);
    WBDockLanding *land=[[WBDockLanding alloc] initWithFrame:r];
    land.panel=p;land.source=s;land.bid=bid;land.token=ticket;land.base=base;
    land.creating=creating;land.left=!side;
    if (side) {land.peer=WBDCurrent;WBDCurrent.peer=land;}
    if (creating) {
        UIImageView *icon=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:side?@"chevron.left.circle.fill":@"chevron.right.circle.fill"]];
        icon.frame=CGRectMake(19,78,36,36);icon.tintColor=UIColor.systemBlueColor;
        [land addSubview:icon];
    }
    land.layer.cornerRadius=p.stowed?20:28;land.layer.borderWidth=1;
    land.layer.borderColor=UIColor.systemBlueColor.CGColor;
    land.backgroundColor=[UIColor.systemBlueColor colorWithAlphaComponent:.09];
    [land addInteraction:[[UIDropInteraction alloc] initWithDelegate:land]];
    [p.superview addSubview:land];WBDCurrent=land;
    }
    WBDTrace(creating?@"edge targets":@"began dock drag");
    __weak WBDockLanding *weak=WBDCurrent;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,18*NSEC_PER_SEC),dispatch_get_main_queue(),^{WBDClear(weak);});
}
static void WBDInstall(void) {
    if (!strncmp(WBModel,"iPhone",6)) return;
    Class c=NSClassFromString(@"SBIconView");
    SEL begin=@selector(dragInteraction:sessionWillBegin:);
    SEL end=@selector(dragInteraction:session:didEndWithOperation:);
    if (!c || !WBClassOwnsSelector(c,begin)) {WBDTrace(@"no begin");return;}
    Method b=class_getInstanceMethod(c,begin),e=class_getInstanceMethod(c,end);
    if (strcmp(method_getTypeEncoding(b),"v32@0:8@16@24") || !WBClassOwnsSelector(c,end) ||
        strcmp(method_getTypeEncoding(e),"v40@0:8@16@24Q32")) {WBDTrace(@"signature");return;}
    void (*before)(id,SEL,id,id)=(void *)method_getImplementation(b);
    void (*after)(id,SEL,id,id,NSUInteger)=(void *)method_getImplementation(e);
    method_setImplementation(b,imp_implementationWithBlock(^(UIView *view,UIDragInteraction *i,id<UIDragSession> s) {
        before(view,begin,i,s);
        WBDStart(view,s);
    }));
    method_setImplementation(e,imp_implementationWithBlock(^(UIView *view,UIDragInteraction *i,id<UIDragSession> s,NSUInteger op) {
        WBDockLanding *l=WBDCurrent;
        if (l && l.source==s) {
            CGPoint pt=[s locationInView:l];
            if (!l.accepted) WBDTrace([NSString stringWithFormat:@"ended op=%lu in=%d count=%lu",(unsigned long)op,CGRectContainsPoint(l.bounds,pt),(unsigned long)s.items.count]);
            WBDClear(l);
        }
        after(view,end,i,s,op);
    }));
    WBDTrace(@"ready");
}
