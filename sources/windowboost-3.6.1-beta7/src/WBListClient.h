#pragma once
#import "WBListFit.h"

// Work only on a fitted panel or a windowed legacy iPad layout. Preserve the page
// metric of horizontal pagers and never resize cells, overlays or web content.
static BOOL WBLVisible(UIView *v) {
    return v && !v.hidden && v.alpha>.05 && v.bounds.size.width>74 && v.bounds.size.height>90 &&
        ![v isKindOfClass:UIControl.class] && ![v isKindOfClass:UIVisualEffectView.class];
}
static BOOL WBLList(UIView *v) {
    return [v isKindOfClass:UITableView.class] || [v isKindOfClass:UICollectionView.class];
}
static UIView *WBLFindList(UIView *v, int depth, int *budget) {
    if (depth>12 || --*budget<0 || !WBLVisible(v)) return nil;
    if (WBLList(v)) return v;
    if ([v isKindOfClass:UIScrollView.class]) return nil;
    for (UIView *child in v.subviews) {
        UIView *list=WBLFindList(child,depth+1,budget);
        if (list) return list;
        if (*budget<0) break;
    }
    return nil;
}
static BOOL WBLFull(UIView *v,CGSize size) {
    CGRect f=v.frame;
    return fabs(f.origin.x)<2 && fabs(f.origin.y)<2 && fabs(f.size.width-size.width)<2 &&
        fabs(f.size.height-size.height)<2;
}
// A full-height rail may be a sibling or live in the background controller.
static void WBLRails(UIView *v,UIView *ignore,CGSize size,CGFloat *left,CGFloat *right,int depth,int *budget) {
    if (v==ignore || depth>8 || --*budget<0 || !WBLVisible(v)) return;
    if (WBLFull(v,size) && ![v isKindOfClass:UIScrollView.class]) {
        for (UIView *child in v.subviews) {
            WBLRails(child,ignore,size,left,right,depth+1,budget);
            if (*budget<0) break;
        }
        return;
    }
    CGRect f=v.frame;
    if (f.size.height<size.height*.60 || f.size.width>size.width*.48 || f.origin.y>110 ||
        !WBLFindList(v,0,budget)) return;
    if (fabs(f.origin.x)<3) *left=MAX(*left,CGRectGetMaxX(f));
    if (fabs(CGRectGetMaxX(f)-size.width)<3) *right=MAX(*right,f.origin.x);
}
// Old fixed pagers can retain the exact viewport of an earlier scene,
// even after their navigation controller has already grown.
static BOOL WBLStalePager(UIView *p,UIView *list) {
    if (list.superview!=p || ![list isKindOfClass:UICollectionView.class] ||
        ![(UICollectionView *)list isPagingEnabled] || !WBLFull(list,p.bounds.size) ||
        !p.translatesAutoresizingMaskIntoConstraints || p.constraints.count ||
        !CGAffineTransformIsIdentity(p.transform)) return NO;
    CGSize size=p.superview.bounds.size;
    CGRect f=p.frame;
    if (fabs(f.origin.x)>1 || fabs(f.origin.y)>1 || fabs(f.size.width-size.width)>1 ||
        fabs(f.size.height-size.height)<3) return NO;
    for (UIView *peer in p.superview.subviews)
        if (peer!=p && WBLVisible(peer)) return NO;
    return YES;
}
@interface WBListSession : NSObject
@property(nonatomic,weak) UIView *column;
@property(nonatomic,weak) UIView *container;
@property(nonatomic,weak) UIView *list;
@property(nonatomic) CGRect original,applied;
@property(nonatomic) CGSize ownerSize;
@property(nonatomic) CGAffineTransform zoom;
@property(nonatomic,strong) NSMapTable<UIView *,NSNumber *> *flex;
@end
@implementation WBListSession
- (void)reset {
    UIView *v=self.column;
    if (v && v.superview==self.container && CGAffineTransformEqualToTransform(v.transform,self.zoom)) {
        CGRect r=self.original;
        if (v.autoresizingMask&UIViewAutoresizingFlexibleHeight)
            r.size.height=WBListRestoreHeight(r.size.height,r.origin.y,self.ownerSize.height,self.container.bounds.size.height);
        if (CGRectEqualToRect(v.frame,self.applied) || !CGAffineTransformIsIdentity(self.zoom)) {
            v.transform=CGAffineTransformIdentity;
            v.frame=r;
            [v setNeedsLayout];[v layoutIfNeeded];
        }
    }
    for (UIView *wrapper in self.flex.keyEnumerator) {
        UIViewAutoresizing old=(UIViewAutoresizing)[[self.flex objectForKey:wrapper] unsignedIntegerValue];
        if (wrapper.autoresizingMask==(old|UIViewAutoresizingFlexibleHeight)) wrapper.autoresizingMask=old;
    }
    self.flex=nil;self.column=nil;self.container=nil;self.list=nil;
}
- (BOOL)tryView:(UIView *)v root:(UIWindow *)win {
    BOOL held=self.column==v;
    if (!WBLVisible(v) || !v.translatesAutoresizingMaskIntoConstraints ||
        (!held && !CGAffineTransformIsIdentity(v.transform)) || v.constraints.count ||
        (v.autoresizingMask&UIViewAutoresizingFlexibleWidth)) return NO;
    BOOL plain=[v isKindOfClass:UITableView.class];
    CGRect f=held?self.original:v.frame;
    CGSize area=win.bounds.size;
    if (f.size.width<280 || f.size.height<190 || f.origin.y>120 || f.origin.x<0 ||
        (!plain && (f.origin.x<80 || !(v.autoresizingMask&UIViewAutoresizingFlexibleHeight)))) return NO;
    int budget=100;
    UIView *list=WBLFindList(v,0,&budget);
    if (!list || list.bounds.size.height<115 || list.bounds.size.width<f.size.width*.85) return NO;
    CGFloat left=0,right=0;
    budget=140;
    WBLRails(v.superview,v,area,&left,&right,0,&budget);
    if (plain && f.origin.x<24 && (left || right || fabs(CGRectGetMaxX(f)-win.screen.bounds.size.width)>2)) return NO;
    if (!plain && !(left>0)) return NO;
    if (held && !WBLFull(self.container,area) && self.container!=win) return NO;
    if ([(UIScrollView *)list isDragging] || [(UIScrollView *)list isDecelerating]) return held;
    WBListTarget target;
    if (!WBListPlan((WBListBox){0,0,area.width,area.height},
          (WBListBox){f.origin.x,f.origin.y,f.size.width,f.size.height},left,right,
          MAX(0,win.safeAreaInsets.bottom),plain,&target)) return NO;
    BOOL stale=!plain && WBLStalePager(list.superview,list);
    if (!held && !stale && target.zoom==1 && fabs(target.w-f.size.width)<3 && fabs(target.h-f.size.height)<3) return NO;
    if (!held && target.zoom==1 && target.h<f.size.height && CGRectGetMaxY(f)<=area.height+1) return NO;
    if (!held) {
        self.original=f;self.ownerSize=area;self.container=v.superview;self.column=v;
        self.flex=[NSMapTable weakToStrongObjectsMapTable];
    }
    CGAffineTransform zoom=CGAffineTransformMakeScale(target.zoom,target.zoom);
    if (held && !stale && self.list==list && CGRectEqualToRect(v.frame,self.applied) &&
        CGAffineTransformEqualToTransform(zoom,v.transform) &&
        fabs(v.bounds.size.height-target.h)<.5 && fabs(v.bounds.size.width-target.w)<.5) return YES;
    if (held && !CGAffineTransformEqualToTransform(v.transform,self.zoom)) return NO;
    self.list=list;
    // A legacy edge-to-edge wrapper with no constraints often keeps the
    // previous fixed height when the navigation stack grows.
    for (UIView *p=list; p && p!=v; p=p.superview) {
        if (p.translatesAutoresizingMaskIntoConstraints && !p.constraints.count &&
            !(p.autoresizingMask&UIViewAutoresizingFlexibleHeight) &&
            WBLFull(p,p.superview.bounds.size) && CGAffineTransformIsIdentity(p.transform)) {
            [self.flex setObject:@(p.autoresizingMask) forKey:p];
            p.autoresizingMask|=UIViewAutoresizingFlexibleHeight;
        }
    }
    self.zoom=zoom;
    v.transform=zoom;
    v.bounds=(CGRect){v.bounds.origin,{target.w,target.h}};
    v.center=CGPointMake(f.origin.x+target.w*target.zoom/2,f.origin.y+target.h*target.zoom/2);
    self.applied=v.frame;
    [v setNeedsLayout];[v layoutIfNeeded];
    if (!plain && WBLStalePager(list.superview,list)) {
        UIView *wrapper=list.superview;
        wrapper.frame=wrapper.superview.bounds;
        [wrapper setNeedsLayout];[wrapper layoutIfNeeded];
    }
    if ([list isKindOfClass:UICollectionView.class])
        [((UICollectionView *)list).collectionViewLayout invalidateLayout];
    [list setNeedsLayout];
    return YES;
}
- (BOOL)scan:(UIView *)parent window:(UIWindow *)win depth:(int)n budget:(int *)budget {
    if (n>10 || --*budget<0 || [parent isKindOfClass:UIScrollView.class]) return NO;
    for (UIView *v in parent.subviews.reverseObjectEnumerator) {
        if (!WBLVisible(v) || !CGAffineTransformIsIdentity(v.transform)) continue;
        if (WBLFull(v,win.bounds.size)) {
            if ([self scan:v window:win depth:n+1 budget:budget]) return YES;
        } else if ([self tryView:v root:win]) return YES;
        if (*budget<0) break;
    }
    return NO;
}
- (void)apply:(UIWindow *)win {
    if (self.column && self.column.window==win && self.container==self.column.superview &&
        [self tryView:self.column root:win]) return;
    [self reset];
    int budget=60;
    [self scan:win window:win depth:0 budget:&budget];
}
@end

static WBListSession *WBCurrentList;
static NSTimer *WBListTimer;
static CGSize WBTargetListSize;
static NSTimeInterval WBListDeadline;
static BOOL WBLNative,WBLKnownPager;
static int WBLPolicyToken=-1;
static CGSize WBLastProbe;
static BOOL WBLLegacyWindow(UIWindow *win) {
    if (!win) return NO;
    CGSize d=win.screen.bounds.size;
    return WBLKnownPager || MAX(d.width,d.height)<=1024;
}
static BOOL WBLLegacySize(UIWindow *win) {
    CGSize display=win.screen.bounds.size, scene=win.bounds.size;
    return WBLLegacyWindow(win) && scene.width>=540 && scene.height>=420 &&
        (WBLKnownPager || fabs(scene.width-display.width)>1 || fabs(scene.height-display.height)>1);
}
static void WBLStop(void) {
    [WBListTimer invalidate];WBListTimer=nil;WBLNative=NO;WBListDeadline=0;
    [WBCurrentList reset];WBCurrentList=nil;
}
static void WBLDeferProbe(void);
static void WBLCheck(void) {
    NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
    if (WBLNative) {
        UIWindow *w=WBActiveWindow();
        if (!WBLLegacyWindow(w)) {WBLStop();return;}
        if (!CGSizeEqualToSize(w.bounds.size,WBLastProbe)) {
            WBLastProbe=w.bounds.size;WBListDeadline=now+2;
        }
        if (!WBLLegacySize(w)) {
            if (WBCurrentList.column) [WBCurrentList reset];
            return;
        }
        // On idle legacy windows check only geometry, not the hierarchy.
        if (now>WBListDeadline && !WBCurrentList.column) return;
    } else if (now>WBListDeadline) { WBLStop();WBLDeferProbe();return; }
    UIWindow *found=nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class] || s.activationState!=UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) {
            if (w.windowLevel!=UIWindowLevelNormal || w.screen!=UIScreen.mainScreen ||
                !WBLVisible(w) || w.rootViewController.presentedViewController) continue;
            if (WBLNative) {
                if (!w.isKeyWindow || !WBLLegacySize(w)) continue;
            } else if (fabs(w.bounds.size.width-WBTargetListSize.width)>1 ||
                       fabs(w.bounds.size.height-WBTargetListSize.height)>1) continue;
            if (found) return;
            found=w;
        }
    }
    if (!found) { if (WBLNative) WBLStop();return; }
    if (!WBCurrentList) WBCurrentList=[WBListSession new];
    [UIView performWithoutAnimation:^{[WBCurrentList apply:found];}];
    if (WBCurrentList.column && WBCurrentList.list!=WBCurrentList.column) WBLKnownPager=YES;
    if (WBLNative && WBCurrentList.column) WBListDeadline=NSProcessInfo.processInfo.systemUptime+2;
}
static void WBLStartTimer(void) {
    if (!WBListTimer) {
        WBListTimer=[NSTimer scheduledTimerWithTimeInterval:.28 repeats:YES block:^(__unused NSTimer *timer){WBLCheck();}];
        WBListTimer.tolerance=.05;
    }
    WBLCheck();
}
static void WBLProbeNative(void) {
    if (WBListTimer || !WBLLegacyWindow(WBActiveWindow())) return;
    uint64_t policy=0;
    if (WBLPolicyToken<0 || notify_get_state(WBLPolicyToken,&policy)!=NOTIFY_STATUS_OK || policy!=1) return;
    WBLNative=YES;
    WBListDeadline=NSProcessInfo.processInfo.systemUptime+2;
    WBLStartTimer();
}
static void WBLDeferProbe(void) {
    for (int delay=300;delay<=1200;delay+=900)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)delay*NSEC_PER_MSEC),dispatch_get_main_queue(),^{WBLProbeNative();});
}
static void WBLObserve(void) {
    NSString *bid=NSBundle.mainBundle.bundleIdentifier;
    if (!bid.length || [bid hasPrefix:@"com.apple."]) return;
    NSString *topic=[@"com.tony.windowboost.content." stringByAppendingString:bid];
    int token;
    notify_register_dispatch(topic.UTF8String,&token,dispatch_get_main_queue(),^(int t){
        uint64_t packed=0;
        if (notify_get_state(t,&packed)!=NOTIFY_STATUS_OK || !packed) { WBLStop();WBLDeferProbe();return; }
        CGSize size=CGSizeMake(packed>>32,(uint32_t)packed);
        if (size.width<600 || size.height<420 || size.width>2400 || size.height>2400) {WBLStop();return;}
        WBTargetListSize=size;
        WBListDeadline=NSProcessInfo.processInfo.systemUptime+5;
        WBLNative=NO;WBLStartTimer();
    });
    for (NSString *name in @[UIWindowDidBecomeKeyNotification,UIApplicationDidBecomeActiveNotification,UISceneDidActivateNotification]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
            usingBlock:^(__unused NSNotification *note){WBLDeferProbe();}];
    }
    if (notify_register_dispatch(WB_LIST_POLICY,&WBLPolicyToken,dispatch_get_main_queue(),^(__unused int t){
        if (WBLNative) WBLStop();
        WBLDeferProbe();
    })!=NOTIFY_STATUS_OK) WBLPolicyToken=-1;
    WBLDeferProbe();
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n){WBLStop();}];
}
