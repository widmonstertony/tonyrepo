// The second presenter is limited to the visible peer, and is released
// before leaving the current group. Never move the backing app layout.
- (void)endPair {
    WBSlidePanel *peer=self.partner;
    if (!peer) return;
    self.partner=nil;
    [self.divider removeFromSuperview];self.divider=nil;
    [peer releaseContent:YES];[peer restoreLeaf];[peer removeFromSuperview];
    self.splitRect=CGRectZero;self.adjusting=NO;
    self.originY=self.savedDisplay.origin.y;
    if (self.preview && WBPinAllowed() && self.savedDisplay.size.width>0)
        [self resizeDisplay:self.savedDisplay.size];
    [self arrangeSlide];
}
- (BOOL)layoutPair:(CGFloat)x {
    WBSlidePanel *peer=self.partner;
    if (!peer.preview || !self.preview || !WBPinAllowed()) return NO;
    CGRect b=UIEdgeInsetsInsetRect(self.stageView.bounds,self.stageView.safeAreaInsets);
    CGFloat y=MAX(36,CGRectGetMinY(b)+12),bottom=MIN(CGRectGetMaxY(b)-20,self.stageSize.height-152);
    WBBox a,c;
    if (!WBSplitFrames((WBBox){b.origin.x+19,y,b.size.width-38,bottom-y},x,&a,&c)) return NO;
    CGRect l=CGRectMake(a.x,a.y,a.w,a.h),r=CGRectMake(c.x,c.y,c.w,c.h);
    self.splitRect=self.left?l:r;peer.splitRect=self.left?r:l;
    if (![self resizeDisplay:self.splitRect.size] || ![peer resizeDisplay:peer.splitRect.size]) return NO;
    self.divider.center=CGPointMake(CGRectGetMaxX(l)+8,CGRectGetMidY(l));
    NSString *line=[NSString stringWithFormat:@"left=%.0fx%.0f right=%.0fx%.0f divider=%.0f",a.w,a.h,c.w,c.h,self.divider.center.x];
    if (!self.adjusting) [line writeToFile:@"/tmp/wb_pair.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
    return YES;
}
- (void)moveDivider:(UIPanGestureRecognizer *)pan {
    if (!self.partner) return;
    if (pan.state==UIGestureRecognizerStateBegan) {
        self.adjusting=YES;self.seamStart=self.divider.center.x;self.lastResize=0;
    }
    if (pan.state>=UIGestureRecognizerStateEnded) self.adjusting=NO;
    if (self.adjusting && CACurrentMediaTime()-self.lastResize<.045) return;
    self.lastResize=CACurrentMediaTime();
    CGFloat dx=pan.state>UIGestureRecognizerStateEnded?0:[pan translationInView:self.superview].x;
    if (![self layoutPair:self.seamStart+dx]) [self endPair];
}
- (void)togglePair {
    if (self.partner) {[self endPair];return;}
    if (self.phone || self.stowed || !self.preview || self.adjusting || WBSwitching() || !WBPinAllowed()) return;
    UIViewController *target=nil;
    CGFloat biggest=0;
    for (UIViewController *vc in WBControllers.allObjects) {
        id h=WBGetObject(vc,"sceneHandle");
        if (!h || WBSameScene(h,self.handle) || WBFlag(h,"isHostedSecureApp",NO) ||
            WBOnStage(h,self.stageView)!=vc) continue;
        UIView *view=vc.viewIfLoaded;
        CGFloat score=view.bounds.size.width*view.bounds.size.height;
        if (WBGetObject(h,"application")==WBActiveApp()) score+=1e8;
        if (score>biggest) {target=vc;biggest=score;}
    }
    if (!target) {WBStatus(@"no foreground peer");return;}
    WBSlidePanel *p=[WBSlidePanel new];
    p.handle=WBGetObject(target,"sceneHandle");p.app=WBGetObject(p.handle,"application");
    p.mode=4;p.orientation=self.orientation;p.stageView=self.stageView;p.stageSize=self.stageSize;
    p.confirmed=YES;p.left=!self.left;p.fromDock=YES;p.secondary=YES;
    p.reference=p.sourceSize=target.viewIfLoaded.bounds.size;
    if (!p.app || p.reference.width<120 || p.reference.height<120) return;
    [p buildChrome];[self.superview insertSubview:p belowSubview:self];
    self.savedDisplay=[self.clip convertRect:self.clip.bounds toView:self.superview];
    self.partner=p;
    if (![p moveLeaf:target]) {[self endPair];return;}
    [p previewIfAvailable];
    if (!p.preview || !p.window) {[self endPair];return;}
    UIView *d=[[UIView alloc] initWithFrame:CGRectMake(0,0,38,132)];
    UIView *mark=[[UIView alloc] initWithFrame:CGRectMake(16,32,6,68)];
    mark.layer.cornerRadius=3;mark.backgroundColor=UIColor.whiteColor;mark.layer.shadowOpacity=.65;
    mark.layer.shadowRadius=3;mark.layer.shadowOffset=CGSizeZero;
    [d addSubview:mark];
    [d addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(moveDivider:)]];
    [d addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(endPair)]];
    d.accessibilityLabel=WBText(@"拖动调整两侧，轻点退出并排",@"拖移調整兩側，點一下結束並排",@"Drag to resize both windows, tap to exit");
    self.divider=d;[self.superview addSubview:d];
    if (![self layoutPair:self.stageSize.width*.5]) [self endPair];
}
