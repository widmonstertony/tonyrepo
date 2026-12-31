// UIKit lays out the active app. SpringBoard owns the optional return panel.
#import <UIKit/UIKit.h>
#import <notify.h>
#import <sys/sysctl.h>
#import "WBPreferenceRead.h"
#import "WBTiles.h"
#import <mach-o/dyld.h>

@interface WBPhoneBar : UIView <UIGestureRecognizerDelegate>
@property(nonatomic,weak) UIView *content;
@property(nonatomic,strong) UIButton *button;
@property(nonatomic,strong) UIButton *grip;
@property(nonatomic,strong) UIStackView *panel;
@property(nonatomic,copy) NSArray<UIAction *> *commands;
@property(nonatomic,strong) UITapGestureRecognizer *edge;
@property(nonatomic) CGRect initial,placed,drag;
@property(nonatomic) CGSize screen;
@property(nonatomic) CGFloat radius;
@property(nonatomic) BOOL clipped,fixed,hide,resizing,fit,tabletLocal;
@property(nonatomic) NSUInteger sequence;
- (void)placeWindow:(WBPlace)place;
- (void)updateContent;
@end

static WBPhoneBar *bar;
static BOOL WBPhonePref(NSString *key) {
    id v=WBPrefValue(WBPrefsSnapshot(),key);
    return ![v respondsToSelector:@selector(boolValue)] || [v boolValue];
}
#import "WBAppMenu.h"
@implementation WBPhoneBar
- (instancetype)init {
    if (!(self=[super initWithFrame:CGRectZero])) return nil;
    self.layer.cornerRadius=15;
    self.backgroundColor=[UIColor.secondarySystemBackgroundColor colorWithAlphaComponent:.96];
    self.layer.shadowOpacity=.19;self.layer.shadowRadius=6;self.layer.shadowOffset=CGSizeMake(0,2);
    _button=[UIButton buttonWithType:UIButtonTypeSystem];
    _button.accessibilityLabel=@"窗口排列";
    [_button addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_button];
    [self addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)]];
    UITapGestureRecognizer *twice=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(restore)];
    twice.numberOfTapsRequired=2;
    [self addGestureRecognizer:twice];
    _fit=![NSBundle.mainBundle.bundleIdentifier hasPrefix:@"com.apple."] ||
        [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.calculator"];
    _grip=[UIButton buttonWithType:UIButtonTypeCustom];
    _grip.accessibilityLabel=WBL(@"拖动调整大小",@"拖移調整大小",@"Drag to resize");
    _grip.hidden=YES;
    _grip.backgroundColor=[UIColor.labelColor colorWithAlphaComponent:.80];
    _grip.tintColor=UIColor.systemBackgroundColor;
    _grip.layer.cornerRadius=14;
    [_grip setImage:[UIImage systemImageNamed:@"arrow.up.left.and.arrow.down.right"] forState:UIControlStateNormal];
    [_grip addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(resize:)]];
    _edge=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapEdge:)];
    _edge.delegate=self;_edge.cancelsTouchesInView=NO;_edge.delaysTouchesEnded=NO;
    return self;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    (void)other; return g==self.edge;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t {
    if (g!=self.edge) return YES;
    CGPoint p=[t locationInView:self.window];
    CGFloat top=self.window.safeAreaInsets.top;
    return self.alpha<.05 && p.y>=top && p.y<=top+26 && fabs(p.x-CGRectGetMidX(self.window.bounds))<75;
}
- (void)tapEdge:(UITapGestureRecognizer *)g {
    (void)g; [self show]; [self togglePanel];
}
- (CGRect)usable {
    CGRect b=UIEdgeInsetsInsetRect(self.window.bounds,self.window.safeAreaInsets);
    return CGRectInset(b,6,4);
}
- (CGRect)frameFor:(WBPlace)p {
    CGRect area=[self usable];
    area.origin.y+=36;area.size.height-=36;
    WBBox box;
    if (!WBTile((WBBox){area.origin.x,area.origin.y,floor(area.size.width),floor(area.size.height)},
            area.size.width*(self.tabletLocal?.63:.90),area.size.height*.72,p,220,190,&box)) return CGRectZero;
    return CGRectMake(round(box.x),round(box.y),round(box.w),round(box.h));
}
- (void)show {
    NSUInteger seq=++self.sequence;
    CGRect b=CGRectIsEmpty(self.placed)?[self usable]:self.placed;
    BOOL small=!CGRectIsEmpty(self.placed);
    CGFloat w=small?106:66;
    self.frame=CGRectMake(round(CGRectGetMidX(b)-w/2),small?b.origin.y-34:b.origin.y,w,30);
    self.button.frame=self.bounds;
    self.grip.hidden=!small || self.fixed;
    if (small) {
        CGRect anchor=self.resizing?self.drag:b;
        BOOL left=CGRectGetMidX(anchor)>CGRectGetMidX(self.window.bounds);
        BOOL upper=CGRectGetMidY(anchor)>CGRectGetMidY(self.window.bounds);
        self.grip.frame=CGRectMake(left?CGRectGetMinX(b)+2:CGRectGetMaxX(b)-32,
                                  upper?CGRectGetMinY(b)+2:CGRectGetMaxY(b)-32,30,30);
    }
    [self.button setImage:[UIImage systemImageNamed:self.fixed?@"lock.fill":@"ellipsis"] forState:UIControlStateNormal];
    self.alpha=1;
    if (small || !self.hide || UIAccessibilityIsVoiceOverRunning()) return;
    __weak typeof(self) weak=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2500*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if (seq==weak.sequence && !weak.button.tracking) [UIView animateWithDuration:.18 animations:^{weak.alpha=0;}];
    });
}
- (void)menu {
    NSMutableArray *items=[NSMutableArray array];
    NSArray *names=@[@"还原全屏",@"左半屏",@"右半屏",@"上半屏",@"下半屏",@"居中小窗"];
    NSArray *icons=@[@"arrow.up.left.and.arrow.down.right",@"rectangle.lefthalf.inset.filled",
        @"rectangle.righthalf.inset.filled",@"rectangle.tophalf.inset.filled",@"rectangle.bottomhalf.inset.filled",@"rectangle.center.inset.filled"];
    __weak typeof(self) weak=self;
    for (int p=0;p<=WBCenter;p++) {
        if (p==0 ? CGRectIsEmpty(self.placed) : CGRectIsEmpty([self frameFor:p])) continue;
        [items addObject:[UIAction actionWithTitle:names[p] image:[UIImage systemImageNamed:icons[p]]
            identifier:nil handler:^(__unused UIAction *a){[weak placeWindow:p];}]];
    }
    if (!CGRectIsEmpty(self.placed)) {
        [items addObject:[UIAction actionWithTitle:self.fit?WBL(@"随窗口重排",@"隨視窗重排",@"Reflow Content"):
            WBL(@"等比显示完整画面",@"等比顯示完整畫面",@"Fit Full Content")
            image:[UIImage systemImageNamed:@"aspectratio"] identifier:nil handler:^(__unused UIAction *a){
                weak.fit=!weak.fit;[weak updateContent];[weak show];[weak menu];
            }]];
        [items addObject:[UIAction actionWithTitle:self.fixed?@"允许移动":@"固定位置"
            image:[UIImage systemImageNamed:self.fixed?@"lock.open":@"lock"] identifier:nil
            handler:^(__unused UIAction *a){weak.fixed=!weak.fixed;[weak show];[weak menu];}]];
    }
    if (!self.tabletLocal) [items addObject:[UIAction actionWithTitle:WBL(@"进入侧拉",@"進入側拉",@"Enter Slide Over")
        image:[UIImage systemImageNamed:@"rectangle.righthalf.inset.filled"] identifier:nil handler:^(__unused UIAction *a){
            if (weak.window.isKeyWindow) notify_post("com.tony.windowboost.showPinPrompt");
        }]];
    [items addObject:[UIAction actionWithTitle:WBL(@"应用菜单栏",@"App 選單列",@"App Menu")
        image:[UIImage systemImageNamed:@"menubar.rectangle"] identifier:nil handler:^(__unused UIAction *a){
            UIWindow *win=weak.window;
            if(win)[[WBAppBar barWithMaterial] show:win windows:NO];
        }]];
    self.commands=items;
}
- (void)closePanel {
    if ([self.panel.superview isKindOfClass:UIScrollView.class]) [self.panel.superview removeFromSuperview];
    [self.panel removeFromSuperview];self.panel=nil;
}
- (void)togglePanel {
    if (self.panel) { [self closePanel];[self show];return; }
    [self menu];
    if (!self.commands.count || !self.window) return;
    NSUInteger seq=++self.sequence;
    self.alpha=1;
    UIStackView *panel=[UIStackView new];
    panel.axis=UILayoutConstraintAxisVertical;
    panel.distribution=UIStackViewDistributionFillEqually;
    panel.backgroundColor=UIColor.secondarySystemBackgroundColor;
    panel.layer.cornerRadius=16;
    panel.layer.shadowRadius=12;
    panel.layer.shadowOffset=CGSizeMake(0,4);
    panel.layer.shadowOpacity=.18;
    __weak typeof(self) weak=self;
    for (UIAction *command in self.commands) {
        UIButtonConfiguration *cfg=[UIButtonConfiguration plainButtonConfiguration];
        cfg.image=command.image;
        cfg.imagePadding=12;
        cfg.baseForegroundColor=UIColor.labelColor;
        cfg.title=command.title;
        UIButton *b=[UIButton buttonWithConfiguration:cfg primaryAction:nil];
        b.accessibilityLabel=command.title;
        b.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeading;
        [b addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
            typeof(self) strong=weak;
            if (!strong.panel || !strong.window) return;
            [strong closePanel];[command performWithSender:strong target:nil];
        }] forControlEvents:UIControlEventTouchUpInside];
        [panel addArrangedSubview:b];
    }
    CGRect area=[self usable];
    CGFloat height=MIN(44*self.commands.count,area.size.height),w=MIN(208,area.size.width);
    CGFloat y=CGRectGetMaxY(self.frame)+6;
    if (y+height>CGRectGetMaxY(area)) y=MAX(CGRectGetMinY(area),CGRectGetMinY(self.frame)-height-6);
    panel.frame=CGRectMake(round(MAX(area.origin.x,MIN(CGRectGetMaxX(area)-w,CGRectGetMidX(self.frame)-w/2))),y,w,height);
    self.panel=panel;
    [self.window addSubview:panel];
    if (height<40*self.commands.count) {
        UIScrollView *scroller=[[UIScrollView alloc] initWithFrame:panel.frame];
        scroller.layer.cornerRadius=16;
        scroller.backgroundColor=panel.backgroundColor;
        [self.window addSubview:scroller];
        panel.frame=CGRectMake(0,0,w,44*self.commands.count);
        [scroller addSubview:panel];scroller.contentSize=panel.frame.size;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,12*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if (weak.sequence==seq && weak.panel && !UIAccessibilityIsVoiceOverRunning()) {
            [weak closePanel];[weak show];
        }
    });
}
- (void)restore {
    [self closePanel];self.resizing=NO;
    if (!CGRectIsEmpty(self.placed)) {
        self.placed=CGRectZero; self.fixed=NO;
        self.content.transform=CGAffineTransformIdentity;
        self.content.layer.cornerRadius=self.radius;
        self.content.clipsToBounds=self.clipped;
        if (CGSizeEqualToSize(self.window.bounds.size,self.screen)) self.content.frame=self.initial;
        else self.content.frame=self.window.bounds;
    }
    if (self.tabletLocal) {
        [self.grip removeFromSuperview];[self removeFromSuperview];
        if (bar==self) bar=nil;
        return;
    }
    [self show]; [self menu];
}
- (void)updateContent {
    UIView *v=self.content;
    if (!v || CGRectIsEmpty(self.placed) || CGRectIsEmpty(self.initial)) return;
    CGRect r=self.placed;
    CGSize s=self.initial.size;
    CGFloat k=self.fit?MIN(r.size.width/s.width,r.size.height/s.height):1;
    // A fixed-layout client keeps its own coordinate system, including hit
    // testing. A resizable client gets the new bounds without nonuniform scale.
    v.transform=CGAffineTransformMakeScale(k,k);
    v.bounds=(CGRect){v.bounds.origin,self.fit?s:r.size};
    v.center=CGPointMake(CGRectGetMidX(r),CGRectGetMidY(r));
    v.layer.cornerRadius=16/k;
    [v layoutIfNeeded];
}
- (void)placeWindow:(WBPlace)p {
    UIView *v=self.content;
    if (!v || !self.window || v.superview!=self.window || (CGRectIsEmpty(self.placed) && !CGAffineTransformIsIdentity(v.transform))) return;
    CGRect r=[self frameFor:p];
    if (!p || CGRectIsEmpty(r)) { [self restore]; return; }
    if (CGRectIsEmpty(self.placed)) {
        self.initial=v.frame;self.radius=v.layer.cornerRadius;self.clipped=v.clipsToBounds;
        self.screen=self.window.bounds.size;
    }
    if (CGRectIsEmpty(self.initial)) return;
    self.placed=r;
    v.clipsToBounds=YES;v.layer.cornerRadius=16;
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled()?0:.23 animations:^{
        [self updateContent];[self show];
    }];
    [self menu];
}
- (void)pan:(UIPanGestureRecognizer *)g {
    if (self.fixed || CGRectIsEmpty(self.placed)) return;
    if (g.state==UIGestureRecognizerStateBegan) { [self closePanel]; self.drag=self.placed; }
    CGRect r=self.drag,b=[self usable];
    CGPoint d=[g translationInView:self.window];
    r.origin.x=round(MAX(b.origin.x,MIN(CGRectGetMaxX(b)-r.size.width,r.origin.x+d.x)));
    r.origin.y=round(MAX(b.origin.y+36,MIN(CGRectGetMaxY(b)-r.size.height,r.origin.y+d.y)));
    if (g.state==UIGestureRecognizerStateCancelled) r=self.drag;
    self.placed=r;[self updateContent];[self show];
}
- (void)resize:(UIPanGestureRecognizer *)g {
    if (self.fixed || CGRectIsEmpty(self.placed) || !self.content) return;
    if (g.state==UIGestureRecognizerStateBegan) { [self closePanel];self.drag=self.placed; }
    self.resizing=g.state==UIGestureRecognizerStateBegan || g.state==UIGestureRecognizerStateChanged;
    CGRect b=[self usable],r=self.drag;
    CGPoint d=[g translationInView:self.window];
    b.origin.y+=36;b.size.height-=36;
    WBBox next=WBResizeBox((WBBox){b.origin.x,b.origin.y,b.size.width,b.size.height},
        (WBBox){r.origin.x,r.origin.y,r.size.width,r.size.height},d.x,d.y,
        CGRectGetMidX(r)>CGRectGetMidX(self.window.bounds),CGRectGetMidY(r)>CGRectGetMidY(self.window.bounds));
    if (g.state!=UIGestureRecognizerStateCancelled) r=CGRectMake(next.x,next.y,next.w,next.h);
    self.placed=r;
    [self updateContent];
    [self show];
}
- (void)detach {
    [self.grip removeFromSuperview];
    [self restore];
    [self.window removeGestureRecognizer:self.edge];[self removeFromSuperview];
}
@end

static void WBPhoneAttach(void) {
    CFPreferencesAppSynchronize(WB_DOMAIN);
    if (!WBPhonePref(@"Enabled") || !WBPhonePref(@"LiquidGlassControls")) {
        [bar detach];bar=nil;return;
    }
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState!=UISceneActivationStateForegroundActive) continue;
        UIWindow *win=((UIWindowScene *)scene).keyWindow;
        if (!win || win.windowLevel!=UIWindowLevelNormal || win.hidden) continue;
        UIView *v=win.rootViewController.viewIfLoaded;
        if (!v || v.window!=win) continue;
        while (v && v.superview!=win) v=v.superview;
        if (!v || !CGAffineTransformIsIdentity(v.transform)) continue;
        if (bar.content!=v || bar.window!=win) {
            [bar detach];bar=[WBPhoneBar new];
            bar.content=v;
            [win addSubview:bar];[win addSubview:bar.grip];[win addGestureRecognizer:bar.edge];
        }
        [bar closePanel];
        bar.hide=WBPhonePref(@"AutoHideControls");
        [bar show];[bar menu];return;
    }
}
// UIKit may be waiting for dyld initializers. In particular querying
// userInterfaceIdiom here deadlocks both Clock and Settings on iOS 16.
static void WBPhoneObserve(void) {
    NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
    for (NSString *name in @[UIApplicationDidBecomeActiveNotification,UISceneDidActivateNotification,
                             UIDeviceOrientationDidChangeNotification,UIApplicationWillResignActiveNotification,
                             UIKeyboardWillShowNotification]) {
        [nc addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *event) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([event.name isEqualToString:UIApplicationDidBecomeActiveNotification] ||
                    [event.name isEqualToString:UISceneDidActivateNotification]) WBPhoneAttach();
                else if ([event.name isEqualToString:UIApplicationWillResignActiveNotification]) { [bar detach];bar=nil; }
                else if (bar && ([event.name isEqualToString:UIKeyboardWillShowNotification] ||
                    (!CGRectIsEmpty(bar.placed) && !CGSizeEqualToSize(bar.screen,bar.window.bounds.size)))) [bar restore];
            });
        }];
    }
    int token;
    notify_register_dispatch(WB_PREFS_CHANGED,&token,dispatch_get_main_queue(),^(__unused int t){WBPhoneAttach();});
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,750*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if (!bar && UIApplication.sharedApplication.applicationState==UIApplicationStateActive) WBPhoneAttach();
    });
}
#import "WBListClient.h"
static void WBTabletObserve(void) {
    WBLObserve();
    NSString *topic=[@"com.tony.windowboost.free." stringByAppendingString:NSBundle.mainBundle.bundleIdentifier];
    int token;
    notify_register_dispatch(topic.UTF8String,&token,dispatch_get_main_queue(),^(__unused int t){
        if (bar) { [bar restore];return; }
        UIWindow *win=WBActiveWindow();
        if (!win || win.screen!=UIScreen.mainScreen || win.screen.isCaptured ||
            !WBPhonePref(@"Enabled") || !WBPhonePref(@"LiquidGlassControls") || !WBPhonePref(@"FreeResizeGrid")) return;
        CGSize s=win.bounds.size,display=win.screen.bounds.size;
        if (fabs(s.width-display.width)>1 || fabs(s.height-display.height)>1) return;
        UIView *v=win.rootViewController.viewIfLoaded;
        while (v && v.superview!=win) v=v.superview;
        if (!v || !CGAffineTransformIsIdentity(v.transform) || CGRectIsEmpty(v.frame)) return;
        bar=[WBPhoneBar new];bar.tabletLocal=YES;bar.content=v;
        [win addSubview:bar];[win addSubview:bar.grip];
        [bar placeWindow:WBCenter];
        if (CGRectIsEmpty(bar.placed)) [bar restore];
    });
    for (NSString *name in @[UIApplicationWillResignActiveNotification,UIKeyboardWillShowNotification,
             UIDeviceOrientationDidChangeNotification,UIWindowDidResignKeyNotification]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){
            if (!bar) return;
            if ([n.name isEqual:UIWindowDidResignKeyNotification] && n.object!=bar.window) return;
            if ([n.name isEqual:UIDeviceOrientationDidChangeNotification] && CGSizeEqualToSize(bar.window.bounds.size,bar.screen)) return;
            [bar restore];
        }];
    }
}
__attribute__((constructor)) static void WBPhoneInit(void) {
    // Filter out extensions, daemons and system UI before touching UIKit.
    char path[4096]={0};
    uint32_t length=sizeof(path);
    if (_NSGetExecutablePath(path,&length)) return;
    const char *app=strstr(path,".app/");
    if (!app || strchr(app+5,'/')) return;
    BOOL installed=strstr(path,"/Containers/Bundle/Application/") || strstr(path,"/containers/Bundle/Application/");
    if (!installed && !strstr(path,"/Applications/")) return;
    if (!strcmp(app+5,"SpringBoard")) return;
    char model[64]={0};
    size_t len=sizeof(model);
    if (sysctlbyname("hw.machine",model,&len,NULL,0)) return;
    BOOL phone=!strncmp(model,"iPhone",6);
    if (!phone && strncmp(model,"iPad",4)) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *bid=NSBundle.mainBundle.bundleIdentifier;
        if (!bid.length || ![NSBundle.mainBundle.infoDictionary[@"CFBundlePackageType"] isEqual:@"APPL"]) return;
        if ([bid hasPrefix:@"com.apple."] && ![@[@"com.apple.mobiletimer",@"com.apple.Preferences",
          @"com.apple.calculator",@"com.apple.weather",@"com.apple.Maps",@"com.apple.DocumentsApp",
          @"com.apple.mobilesafari",@"com.apple.mobilecal",@"com.apple.mobilenotes",@"com.apple.Translate",
          @"com.apple.reminders",@"com.apple.compass",@"com.apple.Music",@"com.apple.mobilemail",
          @"com.apple.mobileslideshow",@"com.apple.AppStore",@"com.apple.iBooks",@"com.apple.shortcuts",
          @"com.apple.VoiceMemos",@"com.apple.stocks",@"com.apple.podcasts",@"com.apple.tv",
          @"com.apple.MobileAddressBook",@"com.apple.MobileSMS",@"com.apple.freeform"] containsObject:bid]) return;
        WBRegisterAppMenu();
        if (phone) WBPhoneObserve(); else WBTabletObserve();
    });
}
