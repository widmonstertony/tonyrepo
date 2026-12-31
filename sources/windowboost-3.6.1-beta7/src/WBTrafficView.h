// Keep controls in the decorated scene's coordinate space. The outer
// SpringBoard window can still be portrait when the stage is landscape.
@interface WBLiquidTrafficPillView : UIView <UIGestureRecognizerDelegate>
@property (nonatomic,weak) UIViewController *affordanceVC;
@property (nonatomic,strong) UIVisualEffectView *glass;
@property (nonatomic,strong) UIButton *launcher,*appName;
@property (nonatomic) NSUInteger hoverTicket;
@property (nonatomic,strong) NSArray<UIButton *> *buttons;
@property (nonatomic,strong) UIStackView *panel;
@property (nonatomic,strong) UIScrollView *menuScroll;
@property (nonatomic) BOOL expanded, pointing, tracking;
@property (nonatomic) NSUInteger generation;
@property (nonatomic) CGFloat anchor;
@property (nonatomic) NSUInteger visibility;
@property (nonatomic,strong) UITapGestureRecognizer *reveal;
@property (nonatomic,strong) UIHoverGestureRecognizer *edgeHover;
- (void)refreshVisibility;
- (UIMenu *)windowMenu;
- (void)arrange;
@end

// Follow host geometry without changing the system controller's layout.
@interface WBSceneSizeObserver : UIView
@property (nonatomic,weak) WBLiquidTrafficPillView *pill;
@end
@implementation WBSceneSizeObserver
- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.pill.superview==self.superview) {
        [self.pill arrange];
        if (originalPageCorners) {
            UIView *page=self.superview;
            while (page && ![page isKindOfClass:NSClassFromString(@"SBAppSwitcherPageView")]) page=page.superview;
            if (page) WBScheduleMarks(page);
        }
    }
}
@end

static __weak WBLiquidTrafficPillView *WBExpanded;
static UIResponder *WBAncestor(UIResponder *from, NSString *name) {
    Class cls=NSClassFromString(name);
    if (cls) for (UIResponder *r=from;r;r=r.nextResponder)
        if ([r isKindOfClass:cls]) return r;
    return nil;
}
static SEL WBNextSelector(id target) {
    SEL legacy=sel_registerName("_navigateFromFocusedAppWindowSceneToNextScene:matchFocusedApp:");
    if ([target respondsToSelector:legacy]) return legacy;
    return sel_registerName("_navigateFromFocusedAppWindowSceneToNextSceneInForwardDirection:matchFocusedApp:");
}
static id WBNavigator(UIView *window) {
    id target=WBAncestor(window,@"SBFluidSwitcherViewController");
    Method m=target?class_getInstanceMethod(object_getClass(target),WBNextSelector(target)):NULL;
    return m && !strcmp(method_getTypeEncoding(m),"v24@0:8B16B20") ? target:nil;
}
static void WBStep(UIView *window,BOOL forward,BOOL same) {
    id target=WBNavigator(window);
    if (target && window.window && WBState.enabled)
        ((void(*)(id,SEL,BOOL,BOOL))objc_msgSend)(target,WBNextSelector(target),forward,same);
}

@implementation WBLiquidTrafficPillView
- (instancetype)initWithAffordanceVC:(UIViewController *)vc {
    if (!(self=[super initWithFrame:CGRectMake(14,8,64,26)])) return nil;
    _affordanceVC=vc;
    _anchor=8;
    self.layer.shadowColor=UIColor.blackColor.CGColor;
    self.layer.shadowOpacity=.17;
    self.layer.shadowRadius=6;
    self.layer.shadowOffset=CGSizeMake(0,2);
    _glass=[[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    _glass.layer.cornerCurve=kCACornerCurveContinuous;
    _glass.layer.masksToBounds=YES;
    _glass.layer.borderWidth=.6;
    _glass.layer.borderColor=[UIColor colorWithWhite:1 alpha:.38].CGColor;
    [self addSubview:_glass];
    NSArray *colors=@[UIColor.systemRedColor,UIColor.systemYellowColor,UIColor.systemGreenColor];
    NSArray *symbols=@[@"xmark",@"minus",@"arrow.up.left.and.arrow.down.right",@"chevron.down"];
    NSArray *names=@[WBText(@"关闭窗口",@"關閉視窗",@"Close Window"),
        WBText(@"最小化",@"最小化",@"Minimize"),WBText(@"最大化或还原",@"最大化或還原",@"Zoom or Restore"),
        WBText(@"窗口菜单",@"視窗選單",@"Window Menu")];
    NSMutableArray *buttons=[NSMutableArray array];
    for (int i=0;i<4;i++) {
        UIButton *b=[UIButton buttonWithType:UIButtonTypeCustom];
        b.accessibilityLabel=names[i];
        b.accessibilityIdentifier=@[@"wb.close",@"wb.minimize",@"wb.zoom",@"wb.menu"][i];
        b.tag=i;
        b.exclusiveTouch=YES;
        UIView *dot=[UIView new];
        dot.backgroundColor=i==3?UIColor.tertiarySystemFillColor:colors[i];
        dot.userInteractionEnabled=NO;
        dot.tag=99;
        [b addSubview:dot];
        UIImageView *glyph=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbols[i]
            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightBold]]];
        glyph.tag=98;
        glyph.tintColor=i==3?UIColor.labelColor:[UIColor colorWithWhite:0 alpha:.72];
        glyph.contentMode=UIViewContentModeCenter;
        [dot addSubview:glyph];
        [b addTarget:self action:@selector(press:) forControlEvents:UIControlEventTouchDown|UIControlEventTouchDragEnter];
        [b addTarget:self action:@selector(releasePress:) forControlEvents:UIControlEventTouchDragExit|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
        [b addTarget:self action:@selector(choose:) forControlEvents:UIControlEventTouchUpInside];
        [_glass.contentView addSubview:b];
        [buttons addObject:b];
    }
    _buttons=[buttons copy];
    _launcher=[UIButton buttonWithType:UIButtonTypeCustom];
    _launcher.accessibilityIdentifier=@"wb.expand";
    _launcher.accessibilityLabel=WBText(@"展开窗口控制",@"展開視窗控制",@"Expand Window Controls");
    [_launcher addTarget:self action:@selector(press:) forControlEvents:UIControlEventTouchDown|UIControlEventTouchDragEnter];
    [_launcher addTarget:self action:@selector(releasePress:) forControlEvents:UIControlEventTouchDragExit|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
    [_launcher addTarget:self action:@selector(expand:) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_launcher];
    UILongPressGestureRecognizer *hold=[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(hold:)];
    hold.minimumPressDuration=.4;
    [self addGestureRecognizer:hold];
    self.appName=[UIButton buttonWithType:UIButtonTypeSystem];
    self.appName.titleLabel.lineBreakMode=NSLineBreakByTruncatingTail;
    self.appName.titleLabel.font=[UIFont boldSystemFontOfSize:15];
    self.appName.tintColor=UIColor.labelColor;
    [self.appName addTarget:self action:@selector(openNamedMenu) forControlEvents:UIControlEventTouchUpInside];
    [self.appName addGestureRecognizer:[[UIHoverGestureRecognizer alloc] initWithTarget:self action:@selector(overName:)]];
    [self.glass.contentView addSubview:self.appName];
    [self addGestureRecognizer:[[UIHoverGestureRecognizer alloc] initWithTarget:self action:@selector(hover:)]];
    [self arrange];
    return self;
}
- (void)openNamedMenu {
    if (!self.window || !WBPinAllowed() || !self.expanded || WBSwitching()) return;
    [self collapse]; WBOpenCommandBar(self.affordanceVC,NO);
}
- (void)overName:(UIHoverGestureRecognizer *)g {
    if (g.state==UIGestureRecognizerStateChanged) return;
    NSUInteger ticket=++self.hoverTicket;
    if (g.state!=UIGestureRecognizerStateBegan) return;
    __weak typeof(self) weak=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,320*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if (weak.hoverTicket==ticket && !weak.appName.hidden) [weak openNamedMenu];
    });
}
- (BOOL)isZoomed {
    CGSize stage=self.window.bounds.size, scene=self.superview.bounds.size;
    return scene.width>0 && fabs(MAX(stage.width,stage.height)-MAX(scene.width,scene.height))<2 &&
           fabs(MIN(stage.width,stage.height)-MIN(scene.width,scene.height))<2;
}
- (void)arrange {
    CGFloat width=self.panel?MIN(266,self.superview.bounds.size.width-24):(self.expanded?180:64);
    CGFloat extra=self.expanded && !self.panel && WBCurrentBundle(self.affordanceVC)?
        MIN(130,MAX(0,self.superview.bounds.size.width-212)):0;
    if (extra<55) extra=0;
    width=MAX(width,self.expanded?176:64)+extra;
    self.appName.hidden=!extra;
    if (extra) {
        [self.appName setTitle:WBWindowTitle(self.affordanceVC) forState:UIControlStateNormal];
        self.appName.frame=CGRectMake(width-extra-4,2,extra-6,44);
    }
    CGFloat h=self.expanded?48:26;
    BOOL full=[self isZoomed];
    CGFloat origin=full?2:MAX(2,self.anchor+(26-h)*.5);
    CGFloat left=full?round((self.superview.bounds.size.width-width)*.5):14;
    CGFloat rows=self.panel.arrangedSubviews.count*44;
    CGFloat total=h+(self.panel?MIN(rows+8,MAX(0,self.superview.bounds.size.height-origin-h-8)):0);
    self.frame=CGRectMake(left,origin,width,total);
    self.glass.bounds=self.bounds;
    self.glass.center=CGPointMake(self.bounds.size.width/2,self.bounds.size.height/2);
    self.glass.layer.cornerRadius=self.expanded?22:13;
    self.menuScroll.frame=CGRectMake(6,h,width-12,MAX(0,total-h-8));
    self.menuScroll.contentSize=CGSizeMake(width-12,rows);
    self.panel.frame=CGRectMake(0,0,width-12,rows);
    self.launcher.frame=self.bounds;
    self.launcher.hidden=self.expanded;
    CGFloat stride=self.expanded?(width-extra-4)/4:18;
    for (UIButton *b in self.buttons) {
        b.userInteractionEnabled=self.expanded;
        b.isAccessibilityElement=self.expanded;
        b.frame=CGRectMake((self.expanded?2:5)+stride*b.tag,0,stride,h);
        CGFloat d=self.expanded?29:11;
        UIView *dot=[b viewWithTag:99];
        dot.bounds=CGRectMake(0,0,d,d);
        dot.center=CGPointMake(stride*.5,h*.5);
        dot.layer.cornerRadius=d*.5;
        UIView *symbol=[dot viewWithTag:98];
        symbol.bounds=CGRectMake(0,0,20,20);
        symbol.center=CGPointMake(d*.5,d*.5);
        symbol.alpha=self.expanded?1:0;
        b.alpha=(!self.expanded && b.tag==3)?0:1;
    }
}
- (void)animateLayout {
    if (UIAccessibilityIsReduceMotionEnabled()) { [self arrange]; return; }
    [UIView animateWithDuration:.29 delay:0 usingSpringWithDamping:.83 initialSpringVelocity:.18
        options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction
        animations:^{[self arrange];} completion:nil];
}
- (void)expireAfter:(double)seconds {
    NSUInteger token=++self.generation;
    __weak typeof(self) weak=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(seconds*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if (token==weak.generation && (weak.menuScroll.tracking || weak.menuScroll.decelerating)) {
            [weak expireAfter:5]; return;
        }
        if (token==weak.generation && !weak.pointing && !weak.tracking && !UIAccessibilityIsVoiceOverRunning()) [weak collapse];
    });
}
// Fade only the glass. Keep the compact launcher at the normal title
// position. Some releases stop routing events to fully transparent views.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    (void)other;
    return g==self.reveal || g==self.edgeHover;
}
- (void)edge:(UIGestureRecognizer *)g {
    if (!self.window || self.expanded || self.glass.alpha>.05 || !WBAutoHide) return;
    CGPoint p=[g locationInView:self.superview];
    if (p.y<0 || p.y>24 || p.x<0 || p.x>self.superview.bounds.size.width ||
        (g==self.reveal && CGRectContainsPoint(self.frame,p))) return;
    if (g==self.edgeHover && g.state!=UIGestureRecognizerStateBegan && g.state!=UIGestureRecognizerStateChanged) return;
    [self refreshVisibility];
}
- (void)willMoveToSuperview:(UIView *)parent {
    [super willMoveToSuperview:parent];
    if (self.reveal) [self.reveal.view removeGestureRecognizer:self.reveal];
    if (self.edgeHover) [self.edgeHover.view removeGestureRecognizer:self.edgeHover];
    if (!parent) return;
    self.reveal=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(edge:)];
    self.edgeHover=[[UIHoverGestureRecognizer alloc] initWithTarget:self action:@selector(edge:)];
    for (UIGestureRecognizer *g in @[self.reveal,self.edgeHover]) {
        g.cancelsTouchesInView=NO; g.delaysTouchesEnded=NO; g.delegate=self;
        UIView *page=parent;
        while (page && ![page isKindOfClass:NSClassFromString(@"SBAppSwitcherPageView")]) page=page.superview;
        [(page ?: parent) addGestureRecognizer:g];
    }
}
- (void)refreshVisibility {
    self.glass.alpha=1;
    NSUInteger seq=++self.visibility;
    if (!WBAutoHide || self.expanded || !self.window) return;
    __weak typeof(self) weak=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2500*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        typeof(self) v=weak;
        if (!v || seq!=v.visibility || !WBAutoHide || v.expanded || UIAccessibilityIsVoiceOverRunning()) return;
        if (v.tracking || v.pointing) { [v refreshVisibility]; return; }
        UIView *dots=WBGetObject(v.affordanceVC,"dotsView");
        if ([dots isKindOfClass:UIView.class]) WBManageDots(v.affordanceVC,dots,WBState.enabled && WBLiquidGlassControlsEnabled);
        [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled()?0:.22 delay:0
            options:UIViewAnimationOptionAllowUserInteraction|UIViewAnimationOptionBeginFromCurrentState
            animations:^{v.glass.alpha=0;} completion:nil];
    });
}
- (void)collapse {
    if (WBExpanded==self) WBExpanded=nil;
    self.generation++;
    self.tracking=NO;
    self.expanded=NO;
    [self refreshVisibility];
    [self.menuScroll removeFromSuperview]; self.menuScroll=nil;
    self.panel=nil;
    [self animateLayout];
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window && self.expanded) [self collapse];
    if (self.window) { [self arrange]; [self refreshVisibility]; }
}
- (void)expand:(UIButton *)sender {
    [self releasePress:sender];
    if (WBExpanded && WBExpanded!=self) [WBExpanded collapse];
    WBExpanded=self;
    self.expanded=YES;
    [self refreshVisibility];
    [self animateLayout];
    [self expireAfter:4.5];
}
- (void)press:(UIButton *)b {
    if (self.glass.alpha<.1) [self refreshVisibility];
    self.tracking=YES;
    UIView *view=b==self.launcher?self.glass:[b viewWithTag:99];
    [UIView animateWithDuration:.075 delay:0 options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction animations:^{
        view.alpha=.68;
        if (!UIAccessibilityIsReduceMotionEnabled()) view.transform=CGAffineTransformMakeScale(.88,.88);
    } completion:nil];
}
- (void)releasePress:(UIButton *)b {
    self.tracking=NO;
    UIView *view=b==self.launcher?self.glass:[b viewWithTag:99];
    [UIView animateWithDuration:.16 delay:0 options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction animations:^{
        view.transform=CGAffineTransformIdentity;
        view.alpha=1;
    } completion:nil];
    if (self.expanded) [self expireAfter:self.panel?10:4.5];
}
- (void)hover:(UIHoverGestureRecognizer *)g {
    self.pointing=g.state==UIGestureRecognizerStateBegan || g.state==UIGestureRecognizerStateChanged;
    if (self.pointing && !self.expanded) [self expand:self.launcher];
    if (!self.pointing) [self expireAfter:self.panel?4:.75];
}
- (void)hold:(UILongPressGestureRecognizer *)g {
    if (g.state!=UIGestureRecognizerStateBegan || self.panel) return;
    if (!self.expanded) [self expand:self.launcher];
    [self toggleMenu];
}
- (void)choose:(UIButton *)sender {
    [self releasePress:sender];
    if (!self.expanded) return;
    if (sender.tag==3) { [self toggleMenu]; return; }
    NSArray *keys=@[@[@"closeAction"],@[@"minimizeAction",@"removeFromSetAction"],@[@"maximizationAction",@"fullScreenAction"]][sender.tag];
    [self collapse];
    WBPerform(self.affordanceVC,keys,self);
}
- (void)toggleMenu {
    if (self.panel) {
        [self.menuScroll removeFromSuperview]; self.menuScroll=nil;
        self.panel=nil;
        [self animateLayout];
        [self expireAfter:4.5];
        return;
    }
    NSMutableArray *actions=[NSMutableArray array];
    for (UIMenu *section in [self windowMenu].children)
        for (UIAction *a in section.children)
            if ([a isKindOfClass:UIAction.class]) [actions addObject:a];
    if (!actions.count) return;
    [self presentActions:actions];
}
- (void)presentActions:(NSArray *)actions {
    [self.menuScroll removeFromSuperview];
    self.expanded=YES;
    [self refreshVisibility];
    WBExpanded=self;
    UIStackView *stack=[UIStackView new];
    stack.axis=UILayoutConstraintAxisVertical;
    stack.distribution=UIStackViewDistributionFillEqually;
    __weak typeof(self) weakSelf=self;
    for (UIAction *a in actions) {
        UIButtonConfiguration *config=[UIButtonConfiguration plainButtonConfiguration];
        config.image=a.image;config.title=a.title;config.imagePadding=12;
        config.baseForegroundColor=(a.attributes&UIMenuElementAttributesDestructive)?UIColor.systemRedColor:UIColor.labelColor;
        config.cornerStyle=UIButtonConfigurationCornerStyleMedium;
        UIButton *button=[UIButton buttonWithConfiguration:config primaryAction:nil];
        button.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeading;
        [button addAction:[UIAction actionWithHandler:^(__unused UIAction *sender) {
            typeof(self) strong=weakSelf;
            if (!strong.window || !strong.panel) return;
            if (![a.identifier isEqualToString:@"wb.arrange"]) [strong collapse];
            [a performWithSender:strong target:nil];
        }] forControlEvents:UIControlEventTouchUpInside];
        [stack addArrangedSubview:button];
    }
    self.panel=stack;
    self.menuScroll=[UIScrollView new];
    self.menuScroll.delaysContentTouches=NO;
    self.menuScroll.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentNever;
    [self.menuScroll addSubview:stack];
    [self.glass.contentView addSubview:self.menuScroll];
    [self animateLayout];
    [self expireAfter:10];
}
- (BOOL)tile:(WBPlace)place {
    @try {
        id vc=self.affordanceVC;
        UIAction *action=WBSystemAction(vc,@"maximizationAction");
        if (action && self.window && WBStartPlacement(vc,self,place)) {
            [action performWithSender:self target:nil]; return YES;
        }
    } @catch (__unused NSException *e) {}
    return NO;
}
- (NSArray *)placements {
    NSMutableArray *actions=[NSMutableArray array];
    NSArray *names=@[@"",WBText(@"左半屏",@"左半螢幕",@"Left Half"),WBText(@"右半屏",@"右半螢幕",@"Right Half"),
        WBText(@"上半屏",@"上半螢幕",@"Top Half"),WBText(@"下半屏",@"下半螢幕",@"Bottom Half"),
        WBText(@"居中",@"置中",@"Center"),WBText(@"左上角",@"左上角",@"Top Left"),
        WBText(@"右上角",@"右上角",@"Top Right"),WBText(@"左下角",@"左下角",@"Bottom Left"),
        WBText(@"右下角",@"右下角",@"Bottom Right"),WBText(@"左侧三分之一",@"左側三分之一",@"Left Third"),
        WBText(@"中间三分之一",@"中間三分之一",@"Middle Third"),WBText(@"右侧三分之一",@"右側三分之一",@"Right Third")];
    NSArray *icons=@[@"",@"rectangle.lefthalf.inset.filled",@"rectangle.righthalf.inset.filled",
        @"rectangle.tophalf.inset.filled",@"rectangle.bottomhalf.inset.filled",@"scope",
        @"arrow.up.left",@"arrow.up.right",@"arrow.down.left",@"arrow.down.right",
        @"rectangle.split.3x1",@"rectangle.split.3x1",@"rectangle.split.3x1"];
    __weak typeof(self) weakSelf=self;
    if (WBSystemAction(self.affordanceVC,@"addToSetAction")) {
        for(int i=WBLeft;i<=WBRight;i++) {
            if (CGRectIsEmpty(WBPlacementFrame(self,i))) continue;
            NSString *title=i==WBLeft?WBText(@"靠左并选另一应用",@"靠左並選其他 App",@"Left + Choose App"):
                WBText(@"靠右并选另一应用",@"靠右並選其他 App",@"Right + Choose App");
            [actions addObject:[UIAction actionWithTitle:title image:[UIImage systemImageNamed:@"rectangle.split.2x1"]
                identifier:nil handler:^(__unused UIAction *a){
                    if ([weakSelf tile:i]) WBPairAfterMove(weakSelf.affordanceVC,weakSelf,i);
                }]];
        }
    }
    for (int i=WBLeft;i<WBUndo;i++) {
        if (CGRectIsEmpty(WBPlacementFrame(self,i))) continue;
        [actions addObject:[UIAction actionWithTitle:names[i] image:[UIImage systemImageNamed:icons[i]]
            identifier:nil handler:^(__unused UIAction *a){ [weakSelf tile:i]; }]];
    }
    return actions;
}
- (UIMenu *)windowMenu {
    NSMutableArray<UIMenuElement *> *sections=[NSMutableArray array];
    __weak typeof(self) weakSelf=self;
    void (^group)(NSArray *)=^(NSArray *rows){
        NSMutableArray *items=[NSMutableArray array];
        for (NSArray *row in rows) {
            NSArray *keys=row[0];
            if ([keys containsObject:@"slideOverAction"] && WBContainer(weakSelf) && WBReplaceAttributes && WBSystemAction(weakSelf.affordanceVC,@"maximizationAction")) continue;
            if ([keys containsObject:@"moveToDisplayAction"] && !WBMultipleDisplays(weakSelf.affordanceVC)) continue;
            UIAction *system=WBFirstAction(weakSelf.affordanceVC,keys);
            if (!system) continue;
            UIAction *item=[UIAction actionWithTitle:row[1] image:[UIImage systemImageNamed:row[2]]
                identifier:nil handler:^(__unused UIAction *a) {
                    WBPerform(weakSelf.affordanceVC,keys,weakSelf);
                }];
            if ([keys containsObject:@"closeAction"]) item.attributes=UIMenuElementAttributesDestructive;
            [items addObject:item];
        }
        if (items.count) [sections addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:items]];
    };
    if (WBContainer(self) && WBReplaceAttributes && WBSystemAction(self.affordanceVC,@"maximizationAction")) {
        NSMutableArray *rows=[NSMutableArray array];
        if ([self placements].count)
            [rows addObject:[UIAction actionWithTitle:WBText(@"排列窗口",@"排列視窗",@"Move & Resize")
                image:[UIImage systemImageNamed:@"rectangle.split.2x2"] identifier:@"wb.arrange"
                handler:^(__unused UIAction *a){[weakSelf presentActions:[weakSelf placements]];}]];
        BOOL pinned=WBPinned==self.affordanceVC;
        [rows addObject:[UIAction actionWithTitle:pinned?WBText(@"取消置顶",@"取消置頂",@"Unpin Window"):
            WBText(@"在当前组置顶",@"在目前群組置頂",@"Pin in This Group")
            image:[UIImage systemImageNamed:pinned?@"pin.slash":@"pin"] identifier:nil
            handler:^(__unused UIAction *a){WBTogglePin(weakSelf.affordanceVC);}]];
        if (WBCurrentBundle(self.affordanceVC)) {
            [rows addObject:[UIAction actionWithTitle:[NSString stringWithFormat:@"%@ · %@",WBWindowTitle(self.affordanceVC),WBText(@"菜单栏",@"選單列",@"Menu Bar")]
                image:[UIImage systemImageNamed:@"menubar.rectangle"] identifier:nil handler:^(__unused UIAction *a){
                    WBOpenCommandBar(weakSelf.affordanceVC,NO);
                }]];
            [rows addObject:[UIAction actionWithTitle:WBText(@"此应用的所有窗口",@"此 App 的所有視窗",@"All Windows of This App")
                image:[UIImage systemImageNamed:@"rectangle.on.rectangle"] identifier:nil handler:^(__unused UIAction *a){
                    WBOpenCommandBar(weakSelf.affordanceVC,YES);
                }]];
        }
        id slideHandle=WBGetObject(self.affordanceVC,"sceneHandle");
        if (slideHandle) {
            BOOL active=WBSameScene(WBSlide.handle,slideHandle);
            [rows addObject:[UIAction actionWithTitle:active?WBText(@"退出侧拉",@"退出側拉",@"Exit Slide Over"):
                WBText(@"进入侧拉",@"進入側拉",@"Enter Slide Over")
                image:[UIImage systemImageNamed:@"rectangle.righthalf.inset.filled"] identifier:nil handler:^(__unused UIAction *a){
                    id h=WBGetObject(weakSelf.affordanceVC,"sceneHandle");
                    if (!h) return;
                    if (WBSameScene(WBSlide.handle,h)) [WBSlide stop];
                    else WBShowSlide(weakSelf,h,WBGetObject(h,"application"),weakSelf.superview.bounds.size,NO);
                }]];
        }
        WBWindowBookmark *saved=objc_getAssociatedObject(WBGetObject(self.affordanceVC,"sceneHandle"),WBTileMark);
        if (saved && CGSizeEqualToSize(saved.stage,WBContainer(self).superview.bounds.size))
            [rows addObject:[UIAction actionWithTitle:WBText(@"撤销排列",@"復原排列",@"Undo Move & Resize")
                image:[UIImage systemImageNamed:@"arrow.uturn.backward"] identifier:nil
                handler:^(__unused UIAction *a){[weakSelf tile:WBUndo];}]];
        [sections addObject:[UIMenu menuWithTitle:@"" children:rows]];
    }
    if (WBState.free_resize_grid && WBCurrentBundle(self.affordanceVC) && self.window.screen==UIScreen.mainScreen) {
        UIAction *floating=[UIAction actionWithTitle:WBText(@"自由窗口",@"自由視窗",@"Free Window")
            image:[UIImage systemImageNamed:@"rectangle.on.rectangle.angled"] identifier:nil
            handler:^(__unused UIAction *action){WBOpenFreeWindow(weakSelf,weakSelf.affordanceVC);}];
        [sections addObject:[UIMenu menuWithTitle:@"" children:@[floating]]];
    }
    group(@[
        @[@[@"maximizationAction"],WBText(@"最大化或还原",@"最大化或還原",@"Zoom or Restore"),@"arrow.up.left.and.arrow.down.right"],
        @[@[@"fullScreenAction"],WBText(@"全屏",@"全螢幕",@"Full Screen"),@"rectangle.inset.filled"],
        @[@[@"primarySplitAction"],WBText(@"左侧分屏",@"左側分割顯示",@"Split Left"),@"rectangle.lefthalf.inset.filled"],
        @[@[@"sideSplitAction"],WBText(@"右侧分屏",@"右側分割顯示",@"Split Right"),@"rectangle.righthalf.inset.filled"],
        @[@[@"slideOverAction"],WBText(@"侧拉窗口",@"側拉視窗",@"Slide Over"),@"rectangle.righthalf.inset.filled"]
    ]);
    if (WBNavigator(self)) {
        NSMutableArray *items=[NSMutableArray array];
        NSArray *names=@[WBText(@"下一个窗口",@"下一個視窗",@"Next Window"),
            WBText(@"上一个窗口",@"上一個視窗",@"Previous Window"),
            WBText(@"切换同一应用的窗口",@"切換同一個 App 的視窗",@"Next Window of This App")];
        for (int i=0;i<3;i++) {
            [items addObject:[UIAction actionWithTitle:names[i]
                 image:[UIImage systemImageNamed:@[@"arrow.right.square",@"arrow.left.square",@"rectangle.stack"][i]]
                 identifier:nil handler:^(__unused UIAction *a){WBStep(weakSelf,i!=1,i==2);}]];
        }
        [sections addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:items]];
    }
    group(@[
        @[@[@"addToSetAction"],WBText(@"添加窗口",@"加入視窗",@"Add Window"),@"plus.rectangle.on.rectangle"],
        @[@[@"newWindowAction"],WBText(@"新建窗口",@"新增視窗",@"New Window"),@"plus.rectangle"],
        @[@[@"showAllWindowsAction"],WBText(@"显示所有窗口",@"顯示所有視窗",@"Show All Windows"),@"rectangle.on.rectangle"],
        @[@[@"moveToDisplayAction",@"moveToExternalDisplayAction"],WBText(@"移至另一显示器",@"移到其他顯示器",@"Move to Display"),@"display"]
    ]);
    group(@[
        @[@[@"minimizeAction",@"removeFromSetAction"],WBText(@"最小化",@"最小化",@"Minimize"),@"minus.circle"],
        @[@[@"closeAction"],WBText(@"关闭窗口",@"關閉視窗",@"Close Window"),@"xmark.circle"]
    ]);
    return [UIMenu menuWithChildren:sections];
}
@end
