// SpringBoard owns the pin. It follows one visible window across groups.
// Only present a scene while unlocked and visible. System scene routing owns input.
static BOOL WBFlag(id obj,const char *key,BOOL fallback) {
    SEL sel=sel_registerName(key);
    return WBSignature(obj,sel,"B16@0:8") ? ((BOOL(*)(id,SEL))objc_msgSend)(obj,sel) : fallback;
}
static BOOL WBPinAllowed(void) {
    id lock=WBGetObject(NSClassFromString(@"SBLockScreenManager"),"sharedInstance");
    return WBState.enabled && WBLiquidGlassControlsEnabled &&
        !WBFlag(lock,"isUILocked",YES) && !WBFlag(lock,"isLockScreenVisible",NO) &&
        !UIScreen.mainScreen.isCaptured;
}
static BOOL WBSwitching(void) {
    id sw=WBGetObject(NSClassFromString(@"SBMainSwitcherControllerCoordinator"),"sharedInstance")
        ?: WBGetObject(NSClassFromString(@"SBMainSwitcherViewController"),"sharedInstance");
    return WBFlag(sw,"isAnySwitcherVisible",NO);
}
static id WBActiveApp(void) {
    return WBGetObject(UIApplication.sharedApplication,"_accessibilityFrontMostApplication");
}
// Only inspect presentation classes and geometry, never application content.
static void WBStatus(NSString *line) {
    static NSString *last;
    if ([last isEqual:line]) return;
    last=[line copy];
    [line writeToFile:@"/tmp/wb_float_state.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
static void WBSlideError(NSString *step,NSException *e) {
    NSString *reason=e.reason ?: @"";
    NSRange r=[reason rangeOfString:@"[-+]\\[[A-Za-z_0-9]+ [a-zA-Z_0-9:]+\\]" options:NSRegularExpressionSearch];
    NSString *selector=r.location==NSNotFound?@"":[reason substringWithRange:r];
    WBStatus([NSString stringWithFormat:@"%@ %@ %@",step,e.name,selector]);
}
static id WBVisibleHandle(UIView *v) {
    SEL key=sel_registerName("sceneHandle");
    id h=WBSignature(v,key,"@16@0:8")?WBGetObject(v,"sceneHandle"):nil;
    return [h isKindOfClass:NSClassFromString(@"SBApplicationSceneHandle")]?h:nil;
}
static UIView *WBFindHost(UIView *v,id app,id expected,int depth) {
    if (depth>40 || !v || v.hidden || v.alpha<.1) return nil;
    if ([v isKindOfClass:NSClassFromString(@"SBSceneView")]) {
        id h=WBVisibleHandle(v);
        if (h && (expected?h==expected:WBGetObject(h,"application")==app) &&
            CGRectIntersectsRect(v.window.bounds,[v convertRect:v.bounds toView:v.window])) return v;
    }
    for (UIView *c in v.subviews.reverseObjectEnumerator) {
        UIView *found=WBFindHost(c,app,expected,depth+1);
        if (found) return found;
    }
    return nil;
}
static NSInteger WBMode(id v,const char *key) {
    SEL sel=sel_registerName(key);
    if (WBSignature(v,sel,"q16@0:8") || WBSignature(v,sel,"Q16@0:8"))
        return ((NSInteger(*)(id,SEL))objc_msgSend)(v,sel);
    return -1;
}
static BOOL WBSetMode(UIView *v,NSInteger mode) {
    if (mode<0) return NO;
    SEL sel=sel_registerName("setDisplayMode:");
    if (WBSignature(v,sel,"v24@0:8q16") || WBSignature(v,sel,"v24@0:8Q16")) {
        ((void(*)(id,SEL,NSInteger))objc_msgSend)(v,sel,mode);return YES;
    }
    sel=sel_registerName("setDisplayMode:animationFactory:completion:");
    if (!WBSignature(v,sel,"v40@0:8q16@24@?32")) return NO;
    ((void(*)(id,SEL,NSInteger,id,id))objc_msgSend)(v,sel,mode,nil,nil);
    return YES;
}
// A stage can replace its controller while retaining the scene. Bind by
// scene identity, never by process or bundle (one app can have two windows).
static BOOL WBSameScene(id one,id two) {
    if (!one || !two) return NO;
    if (one==two) return YES;
    NSString *identifier=WBGetObject(one,"sceneIdentifier");
    return identifier.length && [identifier isEqual:WBGetObject(two,"sceneIdentifier")];
}
// In full-screen mode 17.x can host the foreground page outside
// SBFluidSwitcherItemContainer. Find a full-size ancestor in the same
// coordinate space. Only the matching scene view is ever borrowed.
static UIView *WBSlideContainer(UIView *v) {
    UIView *c=WBContainer(v);
    if (c || !v.window || v.window.screen!=UIScreen.mainScreen) return c;
    CGSize display=v.window.screen.bounds.size;
    for (UIView *u=v;u && u!=v.window;u=u.superview) {
        CGSize s=u.bounds.size;
        if (fabs(MAX(s.width,s.height)-MAX(display.width,display.height))>1 ||
            fabs(MIN(s.width,s.height)-MIN(display.width,display.height))>1 ||
            !CGSizeEqualToSize(s,u.superview.bounds.size)) continue;
        c=u;
        if (u.superview==v.window || !CGAffineTransformIsIdentity(u.superview.transform)) break;
    }
    return c;
}
static UIViewController *WBOnStage(id handle,UIView *stage) {
    for (UIViewController *vc in WBControllers.allObjects) {
        UIView *v=vc.viewIfLoaded;
        if (!v || v.window!=stage.window || !WBSameScene(handle,WBGetObject(vc,"sceneHandle"))) continue;
        UIView *host=WBSlideContainer(v);
        if (!host || host.hidden || host.alpha<.35 || ![host isDescendantOfView:stage]) continue;
        CGRect rect=[v convertRect:v.bounds toView:stage];
        if (rect.size.width<v.bounds.size.width*.82 || rect.size.height<v.bounds.size.height*.82) continue;
        CGRect area=CGRectIntersection(rect,stage.bounds);
        if (CGRectIsEmpty(area) || area.size.width*area.size.height<rect.size.width*rect.size.height*.35) continue;
        UIView *original=WBFindHost(host,nil,WBGetObject(vc,"sceneHandle"),0);
        if (original && WBMode(original,"displayMode")==4 && WBPresent(host)) return vc;
        if (WBPresent(v) && WBPresent(host) && host.transform.a>.90) return vc;
    }
    return nil;
}
// Mirror the stage coordinate space without inheriting its recognizers.
// The root window may still have portrait bounds on a landscape display.
@interface WBSlideSurface : UIView
@end
@implementation WBSlideSurface
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event {
    UIView *hit=[super hitTest:p withEvent:event];
    return hit==self?nil:hit;
}
@end
@interface WBSlidePanel : UIView
@property(nonatomic,strong) id handle;
@property(nonatomic,weak) id app;
@property(nonatomic) NSInteger mode;
@property(nonatomic) BOOL borrowed,changedMode;
@property(nonatomic,weak) id presentedScene;
@property(nonatomic) NSUInteger ticks,repairs,stable;
- (void)releaseContent:(BOOL)originalVisible;
@property(nonatomic,weak) UIViewController *originalVC;
@property(nonatomic,weak) UIView *nativeView,*leaf;
@property(nonatomic) CGFloat leafAlpha;
@property(nonatomic) BOOL leafInteraction;
@property(nonatomic,strong) CALayer *leafMask,*savedMask;
@property(nonatomic) NSInteger nativeMode;
@property(nonatomic) CGSize stageSize;
@property(nonatomic,weak) UIView *stageView;
@property(nonatomic,strong) UIView *preview;
@property(nonatomic,strong) UIVisualEffectView *rim,*controls,*tab;
@property(nonatomic,strong) UIView *clip,*grip,*prompt;
@property(nonatomic,strong) UIButton *launcher;
@property(nonatomic,strong) CAShapeLayer *arc;
@property(nonatomic) CGFloat desiredWidth,originY;
@property(nonatomic) BOOL left,expanded,stowed;
@property(nonatomic) NSUInteger generation,drags,resizes,refits;
@property(nonatomic,strong) UIButton *exitButton;
@property(nonatomic) BOOL adjusting;
@property(nonatomic) NSUInteger groupMove,dockTicket;
@property(nonatomic) BOOL fromDock;
@property(nonatomic) CGSize pendingSize,sourceSize,requestedCanvas,previousFrame,lastFrame;
@property(nonatomic) CGRect dragBox;
@property(nonatomic,strong) UIButton *fitButton;
@property(nonatomic) BOOL fitNarrow;
@property(nonatomic,copy) NSString *layoutTopic;
@property(nonatomic) int layoutToken;
@property(nonatomic) uint64_t layoutValue;
@property(nonatomic) NSTimeInterval layoutSent;
- (void)signalLayout:(CGSize)size;
@property(nonatomic) NSTimeInterval lastResize;
@property(nonatomic) NSUInteger liveFrames;
@property(nonatomic) CGSize beforeDrag;
@property(nonatomic,strong) WBSlidePanel *partner;
@property(nonatomic,strong) UIView *divider;
@property(nonatomic,strong) UIButton *pairButton;
@property(nonatomic) BOOL secondary,floating;
@property(nonatomic) CGFloat originX;
@property(nonatomic) CGRect savedDisplay,splitRect;
@property(nonatomic) CGFloat seamStart;
- (void)endPair;
- (void)togglePair;
- (void)previewIfAvailable;
- (BOOL)resizeDisplay:(CGSize)size;
- (BOOL)requestCanvas:(CGSize)size;
- (void)update;
- (void)stash;
- (void)unhidePanel;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic) CGSize reference;
@property(nonatomic) CGPoint start;
@property(nonatomic) BOOL confirmed,attempted,phone;
@property(nonatomic) UIInterfaceOrientation orientation;
@end
static __weak WBSlidePanel *WBSlide;
@implementation WBSlidePanel
// Never attach two visible presenters to the same scene. While the
// original group is active, surrender only the selected leaf's renderer.
// Do not hide the shared stage, and restore the leaf on switch or close.
- (void)restoreLeaf {
    UIView *v=self.nativeView,*leaf=self.leaf;
    if (leaf) {
        if (leaf.layer.mask==self.leafMask) leaf.layer.mask=self.savedMask;
        if (leaf.alpha==0) leaf.alpha=self.leafAlpha;
        if (!leaf.userInteractionEnabled) leaf.userInteractionEnabled=self.leafInteraction;
    }
    self.leafMask=nil;self.savedMask=nil;
    if (v && WBMode(v,"displayMode")==0 && self.nativeMode>0 &&
        WBSameScene(self.handle,WBVisibleHandle(v))) WBSetMode(v,self.nativeMode);
    self.nativeView=nil;self.originalVC=nil;self.leaf=nil;
}
- (BOOL)moveLeaf:(UIViewController *)owner {
    UIView *base=owner.viewIfLoaded;
    UIView *host=WBSlideContainer(base);
    if (!host || host.hidden || !host.window) return NO;
    UIView *native=WBFindHost(host,self.app,WBGetObject(owner,"sceneHandle"),0);
    if (!native) return NO;
    // On iPadOS 17 a group has a shared item container. Each window
    // has its own page, including shadows, its grabber and snapshot.
    // Choose the highest private branch below the first sibling window.
    UIView *leaf=native;
    Class pageClass=NSClassFromString(@"SBAppSwitcherPageView");
    for (UIView *candidate=native.superview;candidate && candidate!=host;candidate=candidate.superview) {
        BOOL shared=NO;
        for (UIViewController *other in WBControllers.allObjects) {
            if (other!=owner && [other.viewIfLoaded isDescendantOfView:candidate] &&
                !WBSameScene(self.handle,WBGetObject(other,"sceneHandle"))) { shared=YES;break; }
        }
        if (shared) break;
        if ([candidate isKindOfClass:pageClass] || [base isDescendantOfView:candidate]) leaf=candidate;
        if ([candidate isKindOfClass:pageClass]) break;
    }
    NSInteger before=WBMode(native,"displayMode");
    if (before<0 || !WBSetMode(native,0)) return NO;
    self.nativeMode=before;self.nativeView=native;self.originalVC=owner;
    if (!WBContainer(base)) leaf=native;
    self.leafAlpha=leaf.alpha;self.leaf=leaf;
    self.leafInteraction=leaf.userInteractionEnabled;
    self.savedMask=leaf.layer.mask;
    self.leafMask=[CALayer layer];
    leaf.layer.mask=self.leafMask;
    leaf.userInteractionEnabled=NO;leaf.alpha=0;
    return YES;
}
- (BOOL)holdingOriginal {
    if (!self.originalVC || !self.leaf || !self.nativeView ||
        !WBSameScene(self.handle,WBVisibleHandle(self.nativeView))) return NO;
    UIView *host=WBSlideContainer(self.originalVC.viewIfLoaded);
    if (!host || ![host isDescendantOfView:self.stageView] || !WBPresent(host) ||
        ![self.nativeView isDescendantOfView:host]) return NO;
    CGRect rect=[self.leaf convertRect:self.leaf.bounds toView:self.superview];
    if (rect.size.width<self.leaf.bounds.size.width*.82 || !CGRectIntersectsRect(self.superview.bounds,rect)) return NO;
    if (self.leaf.layer.mask!=self.leafMask) {
        self.savedMask=self.leaf.layer.mask;
        self.leaf.layer.mask=self.leafMask;
    }
    self.leaf.userInteractionEnabled=NO;
    self.leaf.alpha=0;
    if (WBMode(self.nativeView,"displayMode")>0) WBSetMode(self.nativeView,0);
    return YES;
}
- (void)stop {
    [self endPair];
    [self.timer invalidate];self.timer=nil;
    BOOL restore=self.leaf || (!self.phone && self.superview && WBOnStage(self.handle,self.stageView)!=nil);
    [self releaseContent:restore];
    [self restoreLeaf];
    UIView *surface=self.superview;
    [self removeFromSuperview];
    if (!self.secondary && [surface isKindOfClass:WBSlideSurface.class]) [surface removeFromSuperview];
    if (WBSlide==self) WBSlide=nil;
}
#include "WBSplit.h"
#include "WBSlideUI.h"
- (BOOL)showScene:(id)scene visible:(BOOL)on {
    SEL update=sel_registerName("updateSettingsWithBlock:");
    if (!WBSignature(scene,update,"v24@0:8@?16") || !WBFlag(scene,"isValid",YES)) return NO;
    if (WBFlag(WBGetObject(scene,"settings"),"isForeground",on)==on) return NO;
    void (^change)(id)=^(id settings) {
        SEL fg=sel_registerName("setForeground:");
        if (WBSignature(settings,fg,"v20@0:8B16"))
            ((void(*)(id,SEL,BOOL))objc_msgSend)(settings,fg,on);
    };
    ((void(*)(id,SEL,id))objc_msgSend)(scene,update,change);
    return YES;
}
#include "WBSlideCanvas.h"
- (void)releaseContent:(BOOL)originalVisible {
    self.adjusting=NO;
    [self signalLayout:CGSizeZero];
    [self restoreCanvas];
    [self.preview removeFromSuperview];self.preview=nil;
    if (self.borrowed && !originalVisible && self.presentedScene && (!self.phone || WBActiveApp()!=self.app)) {
        @try { [self showScene:self.presentedScene visible:NO]; } @catch (__unused NSException *e) {}
    }
    self.presentedScene=nil;self.borrowed=NO;self.attempted=NO;self.repairs=0;self.stable=0;
    if (!self.stowed) {self.alpha=0;self.userInteractionEnabled=NO;}
}
- (void)previewIfAvailable {
    id h=self.handle;
    SEL make=sel_registerName("newSceneViewWithReferenceSize:contentOrientation:containerOrientation:hostRequester:");
    if (self.attempted || !h || WBFlag(h,"isHostedSecureApp",NO)) return;
    self.attempted=YES;
    WBStatus(@"creating");
    CGSize s=self.reference;
    if (s.width<120 || s.height<120) return;
    UIInterfaceOrientation o=self.orientation ?: (s.width>s.height?UIInterfaceOrientationLandscapeLeft:UIInterfaceOrientationPortrait);
    if (!self.phone && self.stageSize.width>self.stageSize.height && !UIInterfaceOrientationIsLandscape(o)) o=UIInterfaceOrientationLandscapeLeft;
    NSString *step=@"create";
    @try {
        UIView *v=nil;
        // A vanilla scene view takes the same handle as the native stage.
        // The application-specific factory may require its own owner object.
        Class cls=NSClassFromString(@"SBSceneView");
        SEL init=sel_registerName("initWithSceneHandle:referenceSize:orientation:");
        @try {
            id raw=[cls alloc];
            if (WBSignature(raw,init,"@48@0:8@16{CGSize=dd}24q40")) {
                typedef UIView *(*WBInitScene)(id __attribute__((ns_consumed)),SEL,id,CGSize,NSInteger) __attribute__((ns_returns_retained));
                v=((WBInitScene)objc_msgSend)(raw,init,h,s,o);
            }
        } @catch(NSException *e){WBSlideError(@"init",e);}
        if (!v && WBSignature(h,make,"@56@0:8{CGSize=dd}16q32q40@48")) {
            typedef UIView *(*WBNewScene)(id,SEL,CGSize,NSInteger,NSInteger,id) __attribute__((ns_returns_retained));
            v=((WBNewScene)objc_msgSend)(h,make,s,o,o,nil);
        }
        if (![v isKindOfClass:UIView.class] || v.superview) { WBStatus(@"invalid host");[self stop];return; }
        step=@"layout";
        v.userInteractionEnabled=YES;
        v.bounds=(CGRect){CGPointZero,s};
        step=@"attach";
        [self.clip addSubview:v];self.preview=v;
        self.userInteractionEnabled=YES;
        [self arrangeSlide];
        self.alpha=1;
        step=@"foreground";
        self.presentedScene=WBGetObject(h,"sceneIfExists");
        self.borrowed=[self showScene:self.presentedScene visible:YES];
        step=@"mode";
        self.changedMode=WBSetMode(v,self.mode);
        if (self.requestedCanvas.width>0 && ![self applyCanvas:self.requestedCanvas]) {
            self.requestedCanvas=CGSizeZero;
            self.reference=self.sourceSize;
            self.preview.bounds=(CGRect){CGPointZero,self.reference};[self arrangeSlide];
        }
        [v setNeedsLayout];[v layoutIfNeeded];
    } @catch (NSException *e) { WBSlideError(step,e);[self stop]; }
}
// Stage Manager can resize the source window on a later transaction.
// Its view bounds are already in app coordinates. Never scale a new canvas
// as though it still occupied the reference size captured on entry.
- (void)syncCanvas {
    if (self.phone || self.adjusting || self.stowed) return;
    if (self.requestedCanvas.width>0) {
        CGSize live=[self canvasFrame];
        if (CGSizeEqualToSize(self.lastFrame,live)) return;
        if (self.preview && [self applyCanvas:self.requestedCanvas]) return;
        self.requestedCanvas=CGSizeZero;
    }
    if (!self.nativeView) return;
    CGSize next=self.nativeView.bounds.size;
    if (!isfinite(next.width+next.height) || next.width<120 || next.height<120 ||
        next.width>4096 || next.height>4096 || CGSizeEqualToSize(next,self.reference)) {
        self.pendingSize=CGSizeZero;return;
    }
    if (!CGSizeEqualToSize(self.pendingSize,next)) { self.pendingSize=next;return; }
    self.pendingSize=CGSizeZero;
    self.sourceSize=next;self.reference=next;
    ++self.refits;
    if (self.preview) {
        // A new reference size must be supplied at presenter construction.
        BOOL borrowed=self.borrowed;
        [self releaseContent:YES];
        [self previewIfAvailable];
        if (borrowed && self.preview) self.borrowed=YES;
    }
}
- (void)update {
    if (!self.window || (!self.phone && (self.stageView.window!=self.window || !CGSizeEqualToSize(self.stageSize,self.stageView.bounds.size))) || !CGSizeEqualToSize(self.stageSize,self.superview.bounds.size) || !WBPinAllowed() || !self.app ||
        self.orientation!=self.window.windowScene.interfaceOrientation) { [self stop];return; }
    id front=WBActiveApp();
    if (!self.confirmed && front!=self.app) { [self stop];return; }
    self.hidden=WBSwitching() || (self.phone ? !front : !WBPresent(self.stageView));
    if (self.partner) {
        WBSlidePanel *peer=self.partner;
        if (self.hidden || ![peer holdingOriginal] || !peer.preview.window ||
            peer.presentedScene!=WBGetObject(peer.handle,"sceneIfExists") ||
            !WBFlag(peer.presentedScene,"isValid",YES)) [self endPair];
        else [peer syncCanvas];
    }
    if (self.hidden || !self.confirmed) {
        if (self.preview) [self releaseContent:self.leaf!=nil || (!self.phone && WBOnStage(self.handle,self.stageView)!=nil)];
        [self restoreLeaf];
        return;
    }
    BOOL visible=self.phone && front==self.app;
    if (!self.phone && ![self holdingOriginal]) {
        [self restoreLeaf];
        UIViewController *origin=WBOnStage(self.handle,self.stageView);
        if (origin) {
            if (![self moveLeaf:origin]) { [self stop];return; }
            if (self.preview) [self releaseContent:YES];
        }
    }
    [self syncCanvas];
    if (self.fitNarrow && !self.adjusting && !self.hidden && !self.stowed && self.preview)
        [self signalLayout:self.requestedCanvas];
    if (visible) {
        if (self.preview) [self releaseContent:YES];
        self.ticks=0;
        self.alpha=0;self.userInteractionEnabled=NO;
    } else if (self.stowed) {
        self.alpha=1;self.userInteractionEnabled=YES;
    } else if (!self.phone || ++self.ticks>=2) {
        if (!self.preview) [self previewIfAvailable];
        // A later Stage Manager transaction can retire the original scene
        // after the panel is attached. Reconcile only a visible panel and
        // stop on repeated refusal. Never run a scene behind a closed panel.
        else if (self.preview.window && self.presentedScene && WBPresent(self) &&
                 WBGetObject(self.handle,"sceneIfExists")==self.presentedScene) {
            if (!WBFlag(WBGetObject(self.presentedScene,"settings"),"isForeground",YES)) {
                self.stable=0;
                if (++self.repairs>4) {WBStatus(@"inactive");[self stop];return;}
                @try {
                    if ([self showScene:self.presentedScene visible:YES]) self.borrowed=YES;
                } @catch(NSException *e) { WBSlideError(@"resume",e);[self stop];return; }
            } else if (++self.stable>=6) self.repairs=0;
        }
    }
    if (!self.superview) return;
    id scene=WBGetObject(self.handle,"sceneIfExists");
    WBStatus([NSString stringWithFormat:@"orig=%d handle=%@ ref=%.0fx%.0f active=%d fg=%d own=%d mode=%ld applied=%d now=%ld effective=%ld view=%@ sub=%lu presenter=%@ leaf=%@ native=%.0fx%.0f box=%.0f,%.0f,%.0fx%.0f moves=%lu sizes=%lu refits=%lu scene=%.0fx%.0f outside=%d groupMove=%lu live=%lu fit=%d free=%d",visible,NSStringFromClass([self.handle class]),self.reference.width,self.reference.height,WBFlag(scene,"isActive",NO),WBFlag(WBGetObject(scene,"settings"),"isForeground",NO),self.borrowed,(long)self.mode,self.changedMode,(long)WBMode(self.preview,"displayMode"),(long)WBMode(self.preview,"effectiveDisplayMode"),NSStringFromClass(self.preview.class),(unsigned long)self.preview.subviews.count,NSStringFromClass([WBGetObject(self.preview,"presenter") class]),NSStringFromClass(self.leaf.class),
        self.nativeView.bounds.size.width,self.nativeView.bounds.size.height,
        self.frame.origin.x,self.frame.origin.y,self.frame.size.width,self.frame.size.height,
        (unsigned long)self.drags,(unsigned long)self.resizes,(unsigned long)self.refits,[self canvasFrame].width,[self canvasFrame].height,self.superview!=self.stageView,(unsigned long)self.groupMove,(unsigned long)self.liveFrames,self.fitNarrow,self.floating]);
    if (self.stageView==self.superview && self.superview.subviews.lastObject!=self) [self.superview bringSubviewToFront:self];
}
@end
// Stage Manager can keep several sibling item containers on stage. Do
// not count strip thumbnails or assume two pages share one container.
static BOOL WBSlideHasPeer(UIViewController *owner,UIView *stage) {
    UIView *host=WBContainer(owner.viewIfLoaded);
    id handle=WBGetObject(owner,"sceneHandle");
    id items=WBGetObject(WBGetObject(host,"appLayout"),"allItems");
    if ([items respondsToSelector:@selector(count)] && [items count]>1) return YES;
    for (UIViewController *peer in WBControllers.allObjects) {
        if (peer==owner) continue;
        id h=WBGetObject(peer,"sceneHandle");
        if (!h || WBSameScene(handle,h)) continue;
        UIView *v=peer.viewIfLoaded,*other=WBSlideContainer(v);
        if (!other || other.superview!=stage || !WBPresent(other)) continue;
        CGRect r=[v convertRect:v.bounds toView:stage];
        if (v.bounds.size.width<160 || v.bounds.size.height<140 ||
            r.size.width<v.bounds.size.width*.89 || r.size.height<v.bounds.size.height*.89 ||
            CGRectGetMidX(r)<0 || CGRectGetMidX(r)>stage.bounds.size.width) continue;
        if (WBFindHost(other,nil,h,0)) return YES;
    }
    return NO;
}
static BOOL WBAttachSurface(WBSlidePanel *p,UIView *stage,UIWindow *win,BOOL phone) {
    if (!phone && stage!=win) {
        UIView *branch=stage;
        while (branch.superview && branch.superview!=win) branch=branch.superview;
        if (branch.superview!=win) return NO;
        CGPoint center=CGPointMake(CGRectGetMidX(stage.bounds),CGRectGetMidY(stage.bounds));
        CGPoint c=[stage convertPoint:center toView:win];
        CGPoint x=[stage convertPoint:CGPointMake(center.x+100,center.y) toView:win];
        CGPoint y=[stage convertPoint:CGPointMake(center.x,center.y+100) toView:win];
        CGAffineTransform t=CGAffineTransformMake((x.x-c.x)/100,(x.y-c.y)/100,(y.x-c.x)/100,(y.y-c.y)/100,0,0);
        CGFloat determinant=t.a*t.d-t.c*t.b;
        if (!isfinite(determinant+c.x+c.y) || fabs(determinant-1)>.06) return NO;
        WBSlideSurface *surface=[WBSlideSurface new];
        surface.backgroundColor=UIColor.clearColor;
        surface.bounds=stage.bounds;surface.center=c;surface.transform=t;
        [win insertSubview:surface aboveSubview:branch];
        [surface addSubview:p];
    } else [stage addSubview:p];
    return YES;
}
static void WBShowSlide(UIView *source,id handle,id app,CGSize size,BOOL phone) {
    UIWindow *win=phone?(UIWindow *)source:source.window;
    UIView *stage=phone?win:WBSlideContainer(source).superview;
    if (!stage || stage.bounds.size.width<310 || stage.bounds.size.height<250) return;
    if (!win || !app || !WBPinAllowed() || WBSwitching() || win.screen!=UIScreen.mainScreen) return;
    UIView *original=WBFindHost(phone?win:WBSlideContainer(source),app,handle,0);
    if (!handle) handle=WBVisibleHandle(original);
    if (!handle || WBFlag(handle,"isHostedSecureApp",NO)) {WBStatus(@"no eligible handle");return;}
    [WBSlide stop];
    WBSlidePanel *p=[WBSlidePanel new];
    p.mode=WBMode(original,"displayMode");
    if (p.mode<0) p.mode=WBMode(original,"effectiveDisplayMode");
    if (original.bounds.size.width>120 && original.bounds.size.height>120) size=original.bounds.size;
    p.handle=handle;p.app=app;p.reference=size;p.sourceSize=size;p.stageSize=stage.bounds.size;
    p.orientation=win.windowScene.interfaceOrientation;p.confirmed=!phone;p.phone=phone;
    p.originY=-1;
    [p buildChrome];
    for (UIView *sub in p.subviews) sub.hidden=YES;
    if (phone) {
        // The app can request a pin, but only this visible local tap accepts it.
        p.frame=CGRectMake(stage.bounds.size.width-190,MAX(65,stage.safeAreaInsets.top+8),178,44);
        UIVisualEffectView *prompt=[[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
        prompt.frame=p.bounds;prompt.layer.cornerRadius=22;prompt.clipsToBounds=YES;
        p.prompt=prompt;[p addSubview:prompt];
        UIButton *confirm=[UIButton buttonWithType:UIButtonTypeSystem];
        confirm.frame=CGRectMake(6,0,128,44);confirm.titleLabel.font=[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        confirm.titleLabel.lineBreakMode=NSLineBreakByTruncatingTail;
        [confirm setTitle:[NSString stringWithFormat:@"%@ %@",WBText(@"侧拉",@"側拉",@"Slide Over"),WBGetObject(app,"displayName") ?: @"App"] forState:UIControlStateNormal];
        [confirm addTarget:p action:@selector(activate) forControlEvents:UIControlEventTouchUpInside];[prompt.contentView addSubview:confirm];
        UIButton *close=[UIButton buttonWithType:UIButtonTypeClose];close.frame=CGRectMake(132,0,44,44);
        [close addTarget:p action:@selector(stop) forControlEvents:UIControlEventTouchUpInside];[prompt.contentView addSubview:close];
    } else {
        p.alpha=0;p.userInteractionEnabled=NO;
    }
    // Keep the panel outside the switcher's gesture subtree. Otherwise
    // its window drag recognizer can resize an app behind the grip and
    // its focus recognizer can consume a tap meant for the hosted scene.
    // Don't create a key window or elevate over any other system windows.
    p.stageView=stage;
    if (!WBAttachSurface(p,stage,win,phone)) return;
    WBSlide=p;
    if (!phone) {
        UIViewController *origin=WBOnStage(handle,stage);
        if (!origin) { [p stop];return; }
        if (@available(iOS 16.0,*)) {
            if (WBContainer(source) && WBSlideHasPeer(origin,stage)) {
                // Ask the focused window itself, before hiding its view.
                // A grouped background scene otherwise loses the first
                // touch on every activation of the other group member.
                UIAction *action=WBFirstAction(origin,@[@"minimizeAction",@"removeFromSetAction"]);
                p.groupMove=action?2:1;
                if (action) {
                    @try { [action performWithSender:source target:nil]; }
                    @catch (NSException *e) {WBSlideError(@"leaveGroup",e);[p stop];return;}
                }
            }
        }
        if (p.groupMove!=2 && ![p moveLeaf:origin]) { [p stop];return; }
        [p update];
        if (!p.superview) return;

    }
    __weak WBSlidePanel *weak=p;
    p.timer=[NSTimer scheduledTimerWithTimeInterval:.35 repeats:YES block:^(NSTimer *t){
        if (!weak) [t invalidate];else [weak update];
    }];
    if (phone) dispatch_after(dispatch_time(DISPATCH_TIME_NOW,10*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if (!weak.confirmed) [weak stop];
    });
}
static void WBOpenFreeWindow(UIView *source,id vc) {
    if (!WBPinAllowed() || WBSwitching() || !source.window || !WBState.free_resize_grid) return;
    id handle=WBGetObject(vc,"sceneHandle");
    id app=WBGetObject(handle,"application");
    if (!app || !handle || WBFlag(handle,"isHostedSecureApp",NO)) return;
    UIView *stage=WBSlideContainer(source).superview;
    if (!stage || !WBOnStage(handle,stage) || !WBFindHost(WBSlideContainer(source),app,handle,0)) {
        // iPadOS 17 can put the fullscreen affordance in another window.
        // Ask the foreground app to reflow its own root on explicit selection.
        NSString *bundle=WBGetObject(app,"bundleIdentifier");
        if (!WBContainer(source) && bundle.length && [bundle isEqual:WBGetObject(WBActiveApp(),"bundleIdentifier")]) {
            NSString *topic=[@"com.tony.windowboost.free." stringByAppendingString:bundle];
            notify_post(topic.UTF8String);
            WBStatus(@"fullscreen local layout requested");
        }
        return;
    }
    WBShowSlide(source,handle,app,source.superview.bounds.size,NO);
    WBSlidePanel *p=WBSlide;
    if (!p.preview || !WBSameScene(handle,p.handle)) return;
    p.floating=YES;p.left=YES;
    CGSize size=CGSizeMake(round(p.stageSize.width*.62),round(p.stageSize.height*.65));
    p.originX=round((p.stageSize.width-size.width)*.5);
    p.originY=round((p.stageSize.height-size.height)*.5);
    if (![p requestCanvas:size]) { [p stop];return; }
    [p update];
}
static void WBRequestSlide(void) {
    WBStatus(@"request");
    if (!WBPinAllowed() || WBSwitching() || strncmp(WBModel,"iPhone",6)) return;
    id app=WBActiveApp();
    if (!app || ![app isKindOfClass:NSClassFromString(@"SBApplication")]) return;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w.hidden || ![w isKindOfClass:NSClassFromString(@"SBMainSwitcherWindow")]) continue;
            WBStatus(@"switcher");
            WBShowSlide(w,nil,app,w.bounds.size,YES);
            return;
        }
    }
}
