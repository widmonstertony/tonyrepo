// Restrict pins to visible, overlapping scenes of the same app layout.
// Never elevate an entire SpringBoard window or change application focus.
static __weak UIViewController *WBPinned;
static __weak id WBPinHandle;
static __weak UIView *WBPinParent,*WBPinChild,*WBPinNeighbor;
static NSTimer *WBPinTimer;
static CGFloat WBPreviousZ,WBOverrideZ;
static BOOL WBOverride;
static void WBResetOrder(void) {
    if (WBOverride && WBPinChild && WBPinChild.layer.zPosition==WBOverrideZ)
        WBPinChild.layer.zPosition=WBPreviousZ;
    WBOverride=NO;
    if (WBPinParent && WBPinChild && WBPinNeighbor && WBPinChild.superview==WBPinParent &&
        WBPinNeighbor.superview==WBPinParent && WBPinChild!=WBPinNeighbor)
        [WBPinParent insertSubview:WBPinChild belowSubview:WBPinNeighbor];
    WBPinChild=nil; WBPinParent=nil; WBPinNeighbor=nil;
}
static void WBClearPin(void) {
    [WBPinTimer invalidate]; WBPinTimer=nil;
    WBResetOrder();
    WBPinned=nil; WBPinHandle=nil;
}
static BOOL WBPresent(UIView *v) {
    if (!v.window || CGRectIsEmpty(v.bounds)) return NO;
    for (UIView *u=v;u;u=u.superview)
        if (u.hidden || u.alpha<.5) return NO;
    return YES;
}
static void WBMaintainPin(void) {
    UIViewController *vc=WBPinned;
    UIView *view=vc.viewIfLoaded;
    if (!WBState.enabled || !WBLiquidGlassControlsEnabled || !WBPinHandle ||
        !view.window || WBGetObject(vc,"sceneHandle")!=WBPinHandle) { WBClearPin(); return; }
    if (!WBPresent(view)) { WBResetOrder();return; }
    UIView *host=WBContainer(view);
    id layout=WBGetObject(host,"appLayout");
    id activeItem=WBGetObject(WBPinHandle,"displayItemRepresentation");
    if (!layout || !activeItem) { WBResetOrder();return; }
    BOOL overlap=NO;
    for (UIViewController *other in WBControllers.allObjects) {
        UIView *peer=other.viewIfLoaded;
        if (other==vc || peer.window!=view.window || !WBPresent(peer)) continue;
        UIView *peerHost=WBContainer(peer);
        if (!peerHost) continue;
        if (!CGRectIntersectsRect(view.bounds,[peer convertRect:peer.bounds toView:view])) continue;
        id item=WBGetObject(WBGetObject(other,"sceneHandle"),"displayItemRepresentation");
        if (!item || [item isEqual:activeItem]) continue;
        if (host!=peerHost) {
            // 16.1 hosts each leaf of a group in a separate container.
            if (host.superview!=peerHost.superview || ![host.superview isKindOfClass:NSClassFromString(@"SBFluidSwitcherContentView")]) continue;
            UIResponder *r=host;
            while (r && ![r isKindOfClass:NSClassFromString(@"SBFluidSwitcherViewController")]) r=r.nextResponder;
            id stage=WBGetObject(r,"appLayoutOnStage");
            BOOL same=WBAttributes(stage,activeItem) && WBAttributes(stage,item);
            if (!same) {
                id visible=WBGetObject(r,"foregroundAppLayouts");
                BOOL first=NO,second=NO;
                if ([visible conformsToProtocol:@protocol(NSFastEnumeration)]) {
                    for (id leaf in visible) {
                        id items=WBGetObject(leaf,"allItems");
                        if (![items respondsToSelector:@selector(containsObject:)]) continue;
                        first|=[items containsObject:activeItem];second|=[items containsObject:item];
                    }
                }
                same=first && second;
            }
            // Inactive windows in an active stage are scaled down slightly.
            // Do not touch strips, the app switcher, or ongoing transitions.
            CGFloat l=host.transform.a,h=peerHost.transform.a;
            if (l<.93 || h<.93 || l>1.001 || h>1.001 || MAX(l,h)<.999 ||
                fabs(host.transform.b)>.001 || fabs(peerHost.transform.b)>.001) {continue;}
            if (!same) {
                SEL live=sel_registerName("isChamoisWindowingUIEnabled");
                if (!WBSignature(r,live,"B16@0:8") || !((BOOL(*)(id,SEL))objc_msgSend)(r,live)) continue;
                if (host.layer.animationKeys.count || peerHost.layer.animationKeys.count ||
                    !CGRectContainsRect(CGRectInset(host.superview.bounds,-1,-1),host.frame) ||
                    !CGRectContainsRect(CGRectInset(host.superview.bounds,-1,-1),peerHost.frame)) continue;
            }
        } else if (!WBAttributes(layout,item) || !WBAttributes(layout,activeItem)) continue;
        UIView *a=view,*b=peer;
        UIView *limit=host==peerHost?host:host.superview;
        while (a && a!=limit && ![b isDescendantOfView:a.superview]) a=a.superview;
        if (!a || a==limit || !a.superview) continue;
        while (b && b.superview!=a.superview) b=b.superview;
        UIView *parent=a.superview;
        if (!b || b==a || a.class!=b.class) {continue;}
        NSArray *order=parent.subviews;
        NSUInteger from=[order indexOfObjectIdenticalTo:a],to=[order indexOfObjectIdenticalTo:b];
        if (from==NSNotFound || to==NSNotFound) continue;
        overlap=YES;
        if (WBPinChild!=a || WBPinParent!=parent) {
            WBResetOrder();
            WBPinChild=a; WBPinParent=parent;
            if (from+1<order.count) WBPinNeighbor=order[from+1];
        }
        if (from<to) [parent insertSubview:a aboveSubview:b];
        if (a.layer.zPosition<b.layer.zPosition) {
            if (!WBOverride || a.layer.zPosition!=WBOverrideZ) WBPreviousZ=a.layer.zPosition;
            WBOverrideZ=b.layer.zPosition+.01;
            WBOverride=YES;
            a.layer.zPosition=WBOverrideZ;
        }
    }
    if (!overlap) WBResetOrder();
}
static void WBTogglePin(UIViewController *vc) {
    BOOL on=vc && vc!=WBPinned;
    WBClearPin();
    if (!on || !vc.viewIfLoaded.window) return;
    WBPinHandle=WBGetObject(vc,"sceneHandle");
    if (!WBPinHandle) return;
    WBPinned=vc;
    WBPinTimer=[NSTimer scheduledTimerWithTimeInterval:.2 repeats:YES block:^(__unused NSTimer *t){
        WBMaintainPin();
    }];
    WBMaintainPin();
}
