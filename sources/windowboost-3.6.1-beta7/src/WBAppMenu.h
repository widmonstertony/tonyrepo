// The menu belongs to the active UIWindowScene. A notification can only
// present UI. Every command, including creating a scene, requires a tap.
#import <objc/message.h>
#import <objc/runtime.h>
static NSString *WBL(NSString *zh,NSString *tw,NSString *en){
    NSString *lang=NSLocale.preferredLanguages.firstObject.lowercaseString;
    if (![lang hasPrefix:@"zh"]) return en;
    return [lang containsString:@"hant"] || [lang hasPrefix:@"zh-tw"] || [lang hasPrefix:@"zh-hk"]?tw:zh;
}
static NSArray<UIMenu *> *WBMenuSnapshot;
static void (*WBBuildMenus)(id,SEL,id<UIMenuBuilder>);
static void WBCollectMenus(id app,SEL selector,id<UIMenuBuilder> builder) {
    WBBuildMenus(app,selector,builder);
    if (!NSThread.isMainThread || builder.system!=UIMenuSystem.mainSystem) return;
    NSMutableArray *menus=[NSMutableArray array];
    for (NSString *key in @[UIMenuApplication,UIMenuFile,UIMenuEdit,UIMenuView,UIMenuWindow,UIMenuHelp]) {
        UIMenu *menu=[builder menuForIdentifier:key];
        if (menu.children.count) [menus addObject:menu];
    }
    WBMenuSnapshot=[menus copy];
}
static void WBObserveMenus(void) {
    Class c=object_getClass(UIApplication.sharedApplication);
    SEL s=@selector(buildMenuWithBuilder:);
    Method m=class_getInstanceMethod(c,s);
    if (!m || WBBuildMenus || strcmp(method_getTypeEncoding(m),"v24@0:8@16")) return;
    WBBuildMenus=(__typeof__(WBBuildMenus))method_getImplementation(m);
    class_replaceMethod(c,s,(IMP)WBCollectMenus,method_getTypeEncoding(m));
    [UIMenuSystem.mainSystem setNeedsRebuild];
}
@interface WBAppBar : UIVisualEffectView
@property(nonatomic,strong) UIScrollView *tabs,*scroll;
@property(nonatomic,strong) NSArray *groups;
@property(nonatomic,strong) NSMutableArray<UIButton *> *buttons;
@property(nonatomic) NSUInteger index;
+ (instancetype)barWithMaterial;
@end
static __weak WBAppBar *WBShownBar;
static UIWindow *WBActiveWindow(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (s.activationState!=UISceneActivationStateForegroundActive || ![s isKindOfClass:UIWindowScene.class]) continue;
        UIWindow *win=((UIWindowScene *)s).keyWindow;
        if (win && !win.hidden && win.windowLevel==UIWindowLevelNormal && win.isKeyWindow) return win;
    }
    return nil;
}
static NSArray *WBAppCommands(NSArray *entries,UIWindow *win,int depth) {
    if (depth>6) return @[];
    NSMutableArray *result=[NSMutableArray array];
    for (UIMenuElement *e in entries) {
        if ([e isKindOfClass:UIMenu.class]) {
            [result addObjectsFromArray:WBAppCommands(((UIMenu *)e).children,win,depth+1)];
        } else if ([e isKindOfClass:UIAction.class]) {
            UIAction *a=(UIAction *)e;
            if (a.title.length && !(a.attributes&(UIMenuElementAttributesHidden|UIMenuElementAttributesDisabled))) [result addObject:a];
        } else if ([e isKindOfClass:UICommand.class]) {
            UICommand *cmd=(UICommand *)e;
            if (!cmd.title.length || !cmd.action || cmd.attributes&(UIMenuElementAttributesDisabled|UIMenuElementAttributesHidden)) continue;
            UIResponder *target=[win targetForAction:cmd.action withSender:cmd];
            if (!target || ![target canPerformAction:cmd.action withSender:cmd]) continue;
            [result addObject:[UIAction actionWithTitle:cmd.title image:cmd.image identifier:nil handler:^(__unused UIAction *a){
                [UIApplication.sharedApplication sendAction:cmd.action to:nil from:cmd forEvent:nil];
            }]];
        }
    }
    return result;
}
@implementation WBAppBar
- (void)dismiss { [self removeFromSuperview]; }
- (void)openSession:(UISceneSession *)session {
    UIWindowScene *source=self.window.windowScene;
    if (!source || source.activationState!=UISceneActivationStateForegroundActive) return;
    if (session==source.session) { [self dismiss];return; }
    UISceneActivationRequestOptions *options=[UISceneActivationRequestOptions new];
    options.requestingScene=source;
    __weak UIViewController *presenter=self.window.rootViewController;
    [self dismiss];
    [UIApplication.sharedApplication requestSceneSessionActivation:session userActivity:nil options:options errorHandler:^(__unused NSError *e){
        dispatch_async(dispatch_get_main_queue(),^{
            if (!presenter.viewIfLoaded.window || presenter.presentedViewController) return;
            UIAlertController *alert=[UIAlertController alertControllerWithTitle:WBL(@"无法打开窗口",@"無法打開視窗",@"Can't open window")
                message:WBL(@"系统或应用未允许这次窗口请求。",@"系統或 App 未允許這次視窗要求。",@"The system or app declined the window request.") preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:WBL(@"好",@"好",@"OK") style:UIAlertActionStyleDefault handler:nil]];
            [presenter presentViewController:alert animated:YES completion:nil];
        });
    }];
}
- (void)display:(UIButton *)sender {
    self.index=sender.tag;
    for (UIButton *b in self.buttons) {
        b.backgroundColor=b==sender?UIColor.systemBlueColor:UIColor.clearColor;
        [b setTitleColor:b==sender?UIColor.whiteColor:UIColor.labelColor forState:UIControlStateNormal];
    }
    [self.tabs scrollRectToVisible:sender.frame animated:NO];
    for (UIView *v in self.scroll.subviews.copy) if ([v isKindOfClass:UIButton.class]) [v removeFromSuperview];
    __weak typeof(self) weak=self;
    CGFloat y=0;
    for (UIAction *action in self.groups[self.index][1]) {
        UIButtonConfiguration *cfg=[UIButtonConfiguration plainButtonConfiguration];
        cfg.image=action.image;
        cfg.title=action.title;cfg.imagePadding=10;
        cfg.baseForegroundColor=UIColor.labelColor;
        UIButton *b=[UIButton buttonWithConfiguration:cfg primaryAction:nil];
        b.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeading;
        b.accessibilityLabel=action.title;
        [b addAction:[UIAction actionWithHandler:^(__unused UIAction *a){
            typeof(self) strong=weak;
            if (!strong.window || !strong.window.isKeyWindow || strong.window.windowScene.activationState!=UISceneActivationStateForegroundActive) return;
            [action performWithSender:strong target:nil];
            [strong dismiss];
        }] forControlEvents:UIControlEventTouchUpInside];
        b.frame=CGRectMake(0,y,self.scroll.bounds.size.width,44);
        [self.scroll addSubview:b];y+=44;
    }
    self.scroll.contentOffset=CGPointZero;self.scroll.contentSize=CGSizeMake(self.scroll.bounds.size.width,y);
    CGRect r=self.frame;r.size.height=58+MIN(y,MAX(44,self.window.bounds.size.height-r.origin.y-82));
    self.frame=r;
    self.scroll.frame=CGRectMake(6,50,r.size.width-12,r.size.height-56);
}
- (void)show:(UIWindow *)win windows:(BOOL)windows {
    [WBShownBar dismiss];
    WBShownBar=self;
    __weak typeof(self) weak=self;
    UIApplication *app=UIApplication.sharedApplication;
    NSMutableArray *sessions=[NSMutableArray array];
    if (app.supportsMultipleScenes)
        [sessions addObject:[UIAction actionWithTitle:WBL(@"新建窗口",@"新增視窗",@"New Window")
            image:[UIImage systemImageNamed:@"plus.rectangle"] identifier:nil handler:^(__unused UIAction *a){[weak openSession:nil];}]];
    NSArray *ordered=[app.openSessions.allObjects sortedArrayUsingComparator:^NSComparisonResult(UISceneSession *a,UISceneSession *b){
        return [a.persistentIdentifier compare:b.persistentIdentifier];
    }];
    int num=0;
    for (UISceneSession *s in ordered) {
        if (![s.role isEqualToString:UIWindowSceneSessionRoleApplication]) continue;
        ++num;
        NSString *name=s.scene.title;
        if (!name.length) name=[NSString stringWithFormat:@"%@ %d",WBL(@"窗口",@"視窗",@"Window"),num];
        BOOL here=s==win.windowScene.session;
        [sessions addObject:[UIAction actionWithTitle:name image:[UIImage systemImageNamed:here?@"checkmark.circle.fill":@"rectangle"]
            identifier:nil handler:^(__unused UIAction *a){[weak openSession:s];}]];
    }
    NSMutableArray *tabs=[NSMutableArray array];
    NSString *title=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"] ?: @"App";
    NSMutableArray *application=[NSMutableArray array];
    [application addObject:[UIAction actionWithTitle:WBL(@"所有窗口",@"所有視窗",@"All Windows") image:[UIImage systemImageNamed:@"rectangle.on.rectangle"]
        identifier:nil handler:^(__unused UIAction *a){ UIWindow *w=weak.window;if(w)[[WBAppBar barWithMaterial] show:w windows:YES]; }]];
    [tabs addObject:@[title,application]];
    for (UIMenu *m in WBMenuSnapshot) {
        NSArray *items=WBAppCommands(m.children,win,0);
        if ([m.identifier isEqual:UIMenuApplication]) [application addObjectsFromArray:items];
        else if ([m.identifier isEqual:UIMenuWindow]) [sessions addObjectsFromArray:items];
        else if (m.title.length && items.count) [tabs addObject:@[m.title,items]];
    }
    if (tabs.count==1) {
        NSMutableArray *keys=[NSMutableArray array];
        for (UIResponder *r in @[win,win.rootViewController ?: win,app])
            [keys addObjectsFromArray:r.keyCommands ?: @[]];
        NSArray *items=WBAppCommands(keys,win,0);
        if (items.count) [tabs addObject:@[WBL(@"命令",@"指令",@"Commands"),items]];
    }
    [tabs addObject:@[WBL(@"窗口",@"視窗",@"Window"),sessions]];
    self.groups=tabs;
    CGFloat width=MIN(610,win.bounds.size.width-20);
    if (width<160) return;
    self.frame=CGRectMake(10,MAX(56,win.safeAreaInsets.top+6),width,100);
    self.layer.cornerRadius=17;self.clipsToBounds=YES;
    self.tabs=[[UIScrollView alloc] initWithFrame:CGRectMake(6,6,width-56,38)];
    self.tabs.showsHorizontalScrollIndicator=NO;
    self.scroll=[[UIScrollView alloc] initWithFrame:CGRectMake(6,50,width-12,44)];
    [self.contentView addSubview:self.tabs];[self.contentView addSubview:self.scroll];
    self.buttons=[NSMutableArray array];
    CGFloat x=0;
    for (NSArray *g in tabs) {
        UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:g[0] forState:UIControlStateNormal];b.titleLabel.font=[UIFont boldSystemFontOfSize:15];
        b.layer.cornerRadius=11;
        b.frame=CGRectMake(x,0,MIN(146,MAX(68,b.intrinsicContentSize.width+28)),38);
        x=CGRectGetMaxX(b.frame)+3;
        b.tag=self.buttons.count;[self.buttons addObject:b];[self.tabs addSubview:b];
        [b addTarget:self action:@selector(display:) forControlEvents:UIControlEventTouchUpInside];
    }
    self.tabs.contentSize=CGSizeMake(x,38);
    UIButton *close=[UIButton buttonWithType:UIButtonTypeClose];close.frame=CGRectMake(width-46,2,44,44);
    [close addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:close];
    [win addSubview:self];[self display:windows?self.buttons.lastObject:self.buttons.firstObject];
}
+ (instancetype)barWithMaterial {
    return [[self alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
}
@end
static void WBRegisterAppMenu(void) {
    WBObserveMenus();
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
        usingBlock:^(__unused NSNotification *n){if (!WBBuildMenus) WBObserveMenus();}];
    for (NSString *key in @[@"windows",@"menu"]) {
        int token;
        NSString *topic=[NSString stringWithFormat:@"com.tony.windowboost.%@.%@",key,NSBundle.mainBundle.bundleIdentifier];
        notify_register_dispatch(topic.UTF8String,&token,dispatch_get_main_queue(),^(__unused int t){
            UIWindow *win=WBActiveWindow();
            if (win && WBPhonePref(@"Enabled") && WBPhonePref(@"LiquidGlassControls"))
                [[WBAppBar barWithMaterial] show:win windows:[key isEqual:@"windows"]];
        });
    }
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil
        usingBlock:^(__unused NSNotification *n){[WBShownBar dismiss];}];
}
