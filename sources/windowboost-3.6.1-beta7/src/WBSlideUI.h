// Included in WBSlidePanel. Keep all decoration outside the app's hit area,
// except for the compact controls, top drag strip and one lower-corner grip.
- (void)activate {
    if (self.confirmed || !WBPinAllowed() || WBSwitching() || WBActiveApp()!=self.app) { [self stop];return; }
    self.confirmed=YES;
    [self.prompt removeFromSuperview];self.prompt=nil;
    self.alpha=0;self.userInteractionEnabled=NO;
}
- (void)exitToWindow {
    if (!WBPinAllowed() || WBSwitching()) { [self stop];return; }
    NSString *bid=WBGetObject(self.app,"bundleIdentifier");
    [self stop];
    if (!bid.length) return;
    id ws=WBGetObject(NSClassFromString(@"LSApplicationWorkspace"),"defaultWorkspace");
    SEL open=sel_registerName("openApplicationWithBundleID:");
    if ((WBSignature(ws,open,"B24@0:8@16") || WBSignature(ws,open,"c24@0:8@16")) &&
        ((BOOL(*)(id,SEL,id))objc_msgSend)(ws,open,bid)) return;
    UIApplication *ui=UIApplication.sharedApplication;
    SEL launch=sel_registerName("launchApplicationWithIdentifier:suspended:");
    if (WBSignature(ui,launch,"B28@0:8@16B24"))
        ((BOOL(*)(id,SEL,id,BOOL))objc_msgSend)(ui,launch,bid,NO);
}
- (void)buildChrome {
    self.layer.shadowColor=UIColor.blackColor.CGColor;
    self.layer.shadowOpacity=.24;self.layer.shadowRadius=23;self.layer.shadowOffset=CGSizeMake(0,8);
    UIVisualEffectView *(^glass)(CGFloat)=^UIVisualEffectView *(CGFloat radius){
        UIVisualEffectView *v=[[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]];
        v.layer.cornerRadius=radius;v.layer.cornerCurve=kCACornerCurveContinuous;
        v.clipsToBounds=YES;v.layer.borderWidth=.65;v.layer.borderColor=[UIColor.whiteColor colorWithAlphaComponent:.48].CGColor;
        return v;
    };
    self.rim=glass(self.phone?24:37);
    // Frost only the rim, never the space behind the app surface.
    self.rim.userInteractionEnabled=NO;
    [self addSubview:self.rim];
    self.clip=[UIView new];self.clip.clipsToBounds=YES;
    self.clip.layer.cornerRadius=self.phone?18:28;self.clip.layer.cornerCurve=kCACornerCurveContinuous;
    [self addSubview:self.clip];
    for (int i=0;i<3;i++) {
        UIButton *strip=[UIButton buttonWithType:UIButtonTypeCustom];strip.isAccessibilityElement=NO;strip.tag=301+i;
        strip.backgroundColor=[UIColor.whiteColor colorWithAlphaComponent:.025];
        [strip addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)]];
        [self addSubview:strip];
    }
    self.grip=[UIButton buttonWithType:UIButtonTypeCustom];
    self.grip.backgroundColor=[UIColor.whiteColor colorWithAlphaComponent:.025];
    self.grip.layer.cornerRadius=24;
    self.grip.isAccessibilityElement=YES;
    self.grip.accessibilityLabel=WBText(@"缩放侧拉窗口",@"縮放側拉視窗",@"Resize Slide Over");
    [self.grip addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(scaleDrag:)]];
    [self addSubview:self.grip];
    self.arc=[CAShapeLayer layer];
    self.arc.fillColor=UIColor.clearColor.CGColor;
    self.arc.strokeColor=UIColor.whiteColor.CGColor;
    self.arc.lineCap=kCALineCapRound;self.arc.lineWidth=3.4;
    self.arc.shadowColor=UIColor.blackColor.CGColor;self.arc.shadowOpacity=.88;
    self.arc.shadowRadius=1.3;self.arc.shadowOffset=CGSizeZero;
    [self.grip.layer addSublayer:self.arc];
    self.controls=glass(12);
    [self addSubview:self.controls];
    NSArray *colors=@[UIColor.systemRedColor,UIColor.systemYellowColor,UIColor.systemGreenColor];
    NSArray *names=@[WBText(@"关闭侧拉窗口",@"關閉側拉視窗",@"Close Slide Over"),
        WBText(@"收至屏幕边缘",@"收至螢幕邊緣",@"Hide at Edge"),WBText(@"退出侧拉",@"退出側拉",@"Exit Slide Over")];
    for (int i=0;i<3;i++) {
        UIButton *item=[UIButton buttonWithType:UIButtonTypeCustom];item.tag=51+i;
        item.accessibilityLabel=names[i];
        UIView *dot=[UIView new];dot.tag=68;dot.backgroundColor=colors[i];dot.userInteractionEnabled=NO;
        [item addSubview:dot];
        UIImageView *symbol=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@[@"xmark",@"minus",@"arrow.up.left.and.arrow.down.right"][i]
            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightBold]]];
        symbol.tag=69;symbol.tintColor=[UIColor.blackColor colorWithAlphaComponent:.75];[item addSubview:symbol];
        [item addTarget:self action:i==0?@selector(stop):i==1?@selector(stash):@selector(exitToWindow) forControlEvents:UIControlEventTouchUpInside];
        [self.controls.contentView addSubview:item];
    }
    self.launcher=[UIButton buttonWithType:UIButtonTypeCustom];
    self.launcher.accessibilityLabel=WBText(@"侧拉窗口控制",@"側拉視窗控制",@"Slide Over Controls");
    [self.launcher addTarget:self action:@selector(expand) forControlEvents:UIControlEventTouchUpInside];
    [self.launcher addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)]];
    [self.launcher addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)]];
    [self addSubview:self.launcher];
    self.exitButton=[UIButton buttonWithType:UIButtonTypeSystem];
    [self.exitButton setTitle:names[2] forState:UIControlStateNormal];
    self.exitButton.titleLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    self.exitButton.backgroundColor=UIColor.secondarySystemBackgroundColor;
    self.exitButton.layer.cornerRadius=15;
    [self.exitButton addTarget:self action:@selector(exitToWindow) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:self.exitButton];
    if (!self.phone) {
        UIButton *fit=[UIButton buttonWithType:UIButtonTypeSystem];
        fit.titleLabel.font=self.exitButton.titleLabel.font;
        fit.backgroundColor=UIColor.secondarySystemBackgroundColor;
        fit.layer.cornerRadius=15;
        [fit addTarget:self action:@selector(toggleFit) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:fit];self.fitButton=fit;
        UIButton *pair=[UIButton buttonWithType:UIButtonTypeSystem];
        pair.titleLabel.font=fit.titleLabel.font;pair.layer.cornerRadius=15;pair.backgroundColor=fit.backgroundColor;
        [pair addTarget:self action:@selector(togglePair) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:pair];self.pairButton=pair;
    }
    self.tab=glass(16);self.tab.hidden=YES;
    UIButton *back=[UIButton buttonWithType:UIButtonTypeSystem];back.tag=88;back.tintColor=UIColor.labelColor;
    back.accessibilityLabel=WBText(@"拉回侧拉窗口",@"拉回側拉視窗",@"Show Slide Over");
    [back addTarget:self action:@selector(unhidePanel) forControlEvents:UIControlEventTouchUpInside];
    [back addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(edgePull:)]];
    [self.tab.contentView addSubview:back];
    [self addSubview:self.tab];
    self.rim.hidden=YES;
}
- (void)layoutControls {
    BOOL large=self.expanded;
    CGFloat d=large?24:7,dx=large?40:12;
    self.controls.layer.cornerRadius=large?22:12;
    self.controls.frame=CGRectMake(large?11:22,large?10:19,large?128:48,large?44:24);
    for (NSInteger i=0;i<3;i++) {
        UIButton *b=(UIButton *)[self.controls.contentView viewWithTag:51+i];
        b.userInteractionEnabled=large;b.isAccessibilityElement=large;
        b.frame=CGRectMake((large?4:6)+dx*i,0,dx,large?44:24);
        UIView *dot=[b viewWithTag:68];
        dot.bounds=CGRectMake(0,0,d,d);
        dot.center=CGPointMake(dx*.5,large?22:12);dot.layer.cornerRadius=d*.5;
        UIImageView *symbol=(UIImageView *)[b viewWithTag:69];symbol.center=dot.center;symbol.hidden=!large;
    }
    self.exitButton.frame=CGRectMake(11,56,MIN(171,self.bounds.size.width-22),44);
    self.exitButton.hidden=!large;
    self.fitButton.frame=CGRectOffset(self.exitButton.frame,0,48);
    self.pairButton.frame=CGRectOffset(self.exitButton.frame,0,96);
    self.pairButton.hidden=!large || !WBState.free_resize_grid;
    [self.pairButton setTitle:self.partner?WBText(@"退出并排",@"結束並排",@"Exit Split"):WBText(@"与当前应用并排",@"與目前 App 並排",@"Split with Current App") forState:UIControlStateNormal];
    self.fitButton.hidden=!large || !WBState.free_resize_grid;
    [self.fitButton setTitle:self.fitNarrow?WBText(@"原生布局",@"原生佈局",@"Native Layout"):WBText(@"适配窄窗",@"適應窄窗",@"Fit Narrow Window") forState:UIControlStateNormal];
    self.launcher.hidden=large;self.launcher.frame=CGRectMake(13,9,66,44);
}
- (void)expand {
    if (self.stowed || !self.preview) return;
    self.expanded=YES;
    NSUInteger n=++self.generation;
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled()?0:.18 animations:^{[self layoutControls];}];
    __weak typeof(self) weak=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,4*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if (weak.generation!=n || UIAccessibilityIsVoiceOverRunning()) return;
        weak.expanded=NO;[weak layoutControls];
    });
}
- (void)held:(UILongPressGestureRecognizer *)g { if (g.state==UIGestureRecognizerStateBegan) [self expand]; }
- (void)arrangeSlide {
    if (!self.superview || !self.confirmed) return;
    CGRect area=UIEdgeInsetsInsetRect(self.superview.bounds,self.stageView.safeAreaInsets);
    if (!self.phone && area.origin.y<26) {area.size.height-=26-area.origin.y;area.origin.y=26;}
    CGFloat edge=self.phone?6:10;
    WBBox b=WBSlideBox((WBBox){area.origin.x,area.origin.y,area.size.width,area.size.height},
        self.reference.width,self.reference.height,self.desiredWidth,self.originY,self.left,self.phone);
    if (self.floating) b.x=MAX(area.origin.x+19,MIN(CGRectGetMaxX(area)-b.w-19,self.originX));
    if (!CGRectIsEmpty(self.splitRect)) {
        CGRect s=self.splitRect;b=(WBBox){s.origin.x,s.origin.y,s.size.width,s.size.height};
    }
    if (b.w<=0 || b.h<=0) return;
    if (!self.phone && self.originY<0 && !self.stowed) {
        WBBox safe={area.origin.x,area.origin.y,area.size.width,area.size.height};
        for (UIViewController *peer in WBControllers.allObjects) {
            UIView *v=peer.viewIfLoaded;
            id other=WBGetObject(peer,"sceneHandle");
            if (!other || WBSameScene(other,self.handle) || v.window!=self.window ||
                ![v isDescendantOfView:self.stageView] || !WBPresent(v)) continue;
            CGRect r=[v convertRect:v.bounds toView:self.stageView];
            if (r.size.width<160 || r.size.height<140 || r.size.width<v.bounds.size.width*.89 ||
                r.size.height<v.bounds.size.height*.89 || !CGRectIntersectsRect(r,self.stageView.bounds)) continue;
            // A sole remaining peer can recenter as the group separation finishes.
            if (self.groupMove==2)
                b.y=WBSlideClearTitle(safe,b,(self.stageSize.height-r.size.height)*.5);
            if (CGRectGetMaxX(r)+24>b.x && CGRectGetMinX(r)-24<b.x+b.w)
                b.y=WBSlideClearTitle(safe,b,r.origin.y);
        }
        self.originY=b.y=WBSlideOpeningTop(safe,b,self.stageSize.height);
    }
    self.expanded=NO;++self.generation;
    for (UIView *v in self.subviews) v.hidden=self.stowed;
    self.tab.hidden=!self.stowed;
    self.layer.shadowOpacity=self.stowed?.11:.22;
    if (self.stowed) {
        self.frame=CGRectMake(self.left?-8:self.stageSize.width-28,
            MAX(48,MIN(self.stageSize.height-120,b.y+b.h*.5-33)),36,66);
        self.tab.frame=self.bounds;
        UIButton *button=(UIButton *)[self.tab.contentView viewWithTag:88];button.frame=self.tab.bounds;
        [button setImage:[UIImage systemImageNamed:self.left?@"chevron.right":@"chevron.left"] forState:UIControlStateNormal];
        return;
    }
    self.frame=CGRectInset(CGRectMake(b.x,b.y,b.w,b.h),-edge,-edge);
    self.rim.frame=self.bounds;
    UIBezierPath *ring=[UIBezierPath bezierPathWithRect:self.bounds];
    [ring appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectInset(self.bounds,edge+1,edge+1)
                                              cornerRadius:self.clip.layer.cornerRadius]];
    CAShapeLayer *mask=[CAShapeLayer layer];mask.fillRule=kCAFillRuleEvenOdd;mask.path=ring.CGPath;
    self.rim.layer.mask=mask;
    self.clip.frame=CGRectInset(self.bounds,edge,edge);
    self.preview.transform=CGAffineTransformMakeScale(b.w/self.reference.width,b.w/self.reference.width);
    self.preview.center=CGPointMake(b.w*.5,b.h*.5);
    [self viewWithTag:301].frame=CGRectMake(0,0,b.w+2*edge,edge+21);
    [self viewWithTag:302].frame=CGRectMake(0,edge+21,edge+2,b.h-21);
    [self viewWithTag:303].frame=CGRectMake(edge+b.w-2,edge+21,edge+2,b.h-21);
    self.grip.frame=CGRectMake(self.left?CGRectGetWidth(self.bounds)-48:0,CGRectGetHeight(self.bounds)-48,48,48);
    UIBezierPath *path=[UIBezierPath bezierPath];
    CGFloat r=48-edge-6;
    [path moveToPoint:CGPointMake(48-r,r-20)];
    [path addQuadCurveToPoint:CGPointMake(48-r+20,r) controlPoint:CGPointMake(48-r+2,r-2)];
    if (self.left) [path applyTransform:CGAffineTransformMake(-1,0,0,1,48,0)];
    self.arc.path=path.CGPath;
    [self layoutControls];
    if (!CGRectIsEmpty(self.splitRect)) {
        self.grip.hidden=YES;
        for (int i=301;i<=303;++i) [self viewWithTag:i].hidden=YES;
        if (self.secondary) {self.controls.hidden=YES;self.launcher.hidden=YES;}
    }
}
- (void)snap {
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled()?0:.27 delay:0 usingSpringWithDamping:.88 initialSpringVelocity:.2
        options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction animations:^{[self arrangeSlide];} completion:nil];
}
- (void)stash {
    [self endPair];
    self.stowed=YES;[self releaseContent:self.leaf!=nil];[self snap];
}
- (void)unhidePanel {
    if (!self.stowed) return;
    self.stowed=NO;self.alpha=0;[self update];
}
- (void)edgePull:(UIPanGestureRecognizer *)g {
    if (g.state!=UIGestureRecognizerStateEnded) return;
    CGFloat x=[g translationInView:self.superview].x;
    if (self.left?x>12:x< -12) [self unhidePanel];
}
- (void)pan:(UIPanGestureRecognizer *)g {
    if (self.partner) return;
    if (self.stowed || !self.preview) return;
    if (g.state==UIGestureRecognizerStateBegan) {
        self.adjusting=YES;++self.drags;self.start=self.frame.origin;
    }
    if (g.state>=UIGestureRecognizerStateEnded) self.adjusting=NO;
    CGPoint d=[g translationInView:self.superview];
    CGRect r=self.frame;
    r.origin.x=self.start.x+d.x;
    r.origin.y=MAX(24,MIN(self.stageSize.height-r.size.height-6,self.start.y+d.y));
    if (self.floating)
        r.origin.x=MAX(9,MIN(self.stageSize.width-r.size.width-9,r.origin.x));
    self.frame=r;
    if (g.state==UIGestureRecognizerStateEnded) {
        if (self.floating) {
            self.originX=CGRectGetMinX(r)+10;
            self.originY=CGRectGetMinY(r)+10;
            [self snap];return;
        }
        WBSlideTarget t=WBDropSlide(CGRectGetMidX(r),r.size.width,self.stageSize.width,d.x,[g velocityInView:self.superview].x);
        if (t==WBSlideExit) { [self exitToWindow];return; }
        self.left=t==WBSlideLeft || t==WBSlideHideLeft;
        self.originY=r.origin.y+(self.phone?6:10);
        if (t==WBSlideHideLeft || t==WBSlideHideRight) { [self stash];return; }
        [self snap];
    } else if (g.state==UIGestureRecognizerStateCancelled) [self snap];
}
- (void)toggleFit {
    if (self.adjusting || !self.preview || !WBPinAllowed()) return;
    self.fitNarrow=!self.fitNarrow;
    if (![self resizeDisplay:self.clip.bounds.size]) self.fitNarrow=!self.fitNarrow;
    [self layoutControls];
}
- (void)scaleDrag:(UIPanGestureRecognizer *)g {
    if (self.stowed || !self.preview) return;
    if (g.state==UIGestureRecognizerStateBegan) {
        self.adjusting=YES;++self.resizes;
        self.beforeDrag=self.clip.bounds.size;
        self.lastResize=0;
        self.dragBox=[self.clip convertRect:self.clip.bounds toView:self.superview];
        self.start=self.clip.frame.size.width>0?CGPointMake(self.clip.bounds.size.width,self.frame.origin.y):CGPointZero;
        self.originY=self.start.y+(self.phone?6:10);
    }
    CGPoint d=[g translationInView:self.superview];
    if (g.state>=UIGestureRecognizerStateEnded) self.adjusting=NO;
    if (!self.phone && WBState.free_resize_grid && self.dragBox.size.width>=220 && self.dragBox.size.height>=190) {
        CGRect r=self.dragBox;
        CGRect safe=CGRectInset(UIEdgeInsetsInsetRect(self.superview.bounds,self.stageView.safeAreaInsets),19,19);
        WBBox b=WBResizeBox((WBBox){safe.origin.x,safe.origin.y,safe.size.width,safe.size.height},
            (WBBox){r.origin.x,r.origin.y,r.size.width,r.size.height},d.x,d.y,!self.left,NO);
        CGSize target=CGSizeMake(round(MAX(b.w,244)),round(MAX(b.h,220)));
        // Use total translation against the original rectangle. Updating
        // the grip's frame must not feed back into the gesture coordinates.
        if (self.adjusting) {
            NSTimeInterval now=CACurrentMediaTime();
            if (now-self.lastResize<1.0/30 || CGSizeEqualToSize(target,self.clip.bounds.size)) return;
            self.lastResize=now;
            if ([self resizeDisplay:target]) ++self.liveFrames;
            return;
        }
        if (g.state!=UIGestureRecognizerStateEnded) {
            [self resizeDisplay:self.beforeDrag];return;
        }
        if ([self resizeDisplay:target] || self.requestedCanvas.width>0) return;
    }
    CGFloat k=self.reference.height/self.reference.width;
    CGFloat change=((self.left?d.x:-d.x)+k*d.y)/(1+k*k);
    self.desiredWidth=MAX(1,self.start.x+(g.state==UIGestureRecognizerStateCancelled?0:change));
    [self arrangeSlide];
}
