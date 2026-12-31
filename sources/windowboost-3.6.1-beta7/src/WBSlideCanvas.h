// The size in FBSceneSettings is in display coordinates. Keep its origin,
// honor whichever orientation the original used, and relinquish only a
// frame that we still own. Never touch a replacement scene.
// Only the app with an explicitly fitted panel and matching geometry
// should reconcile its own view hierarchy. No app data crosses the process.
- (void)signalLayout:(CGSize)s {
    BOOL on=self.fitNarrow && s.width>=600 && s.height>=420 && !self.phone;
    if (!on) {
        if (self.layoutTopic) {
            notify_set_state(self.layoutToken,0);
            notify_post(self.layoutTopic.UTF8String);
            notify_cancel(self.layoutToken);
            self.layoutTopic=nil;self.layoutValue=0;
        }
        return;
    }
    if (!self.layoutTopic) {
        NSString *bid=WBGetObject(self.app,"bundleIdentifier");
        if (!bid.length || [bid hasPrefix:@"com.apple."]) return;
        NSString *topic=[@"com.tony.windowboost.content." stringByAppendingString:bid];
        int t;
        if (notify_register_check(topic.UTF8String,&t)!=NOTIFY_STATUS_OK) return;
        self.layoutToken=t;self.layoutTopic=topic;
    }
    uint64_t value=((uint64_t)llround(s.width)<<32)|(uint32_t)llround(s.height);
    NSTimeInterval now=CACurrentMediaTime();
    if (self.layoutValue==value && now-self.layoutSent<2) return;
    if (notify_set_state(self.layoutToken,value)==NOTIFY_STATUS_OK) {
        self.layoutValue=value; self.layoutSent=now;
        notify_post(self.layoutTopic.UTF8String);
    }
}
- (CGSize)canvasFrame {
    id settings=WBGetObject(self.presentedScene,"settings");
    if (!WBSignature(settings,@selector(frame),"{CGRect={CGPoint=dd}{CGSize=dd}}16@0:8")) return CGSizeZero;
    CGRect f=((CGRect(*)(id,SEL))objc_msgSend)(settings,@selector(frame));
    return f.size;
}
- (BOOL)writeFrame:(CGSize)size {
    id scene=self.presentedScene;
    SEL update=sel_registerName("updateSettingsWithBlock:");
    if (self.phone || !scene || WBGetObject(self.handle,"sceneIfExists")!=scene ||
        !WBSignature(scene,update,"v24@0:8@?16") || !WBFlag(scene,"isValid",YES) ||
        !isfinite(size.width+size.height) || size.width<120 || size.height<120) return NO;
    @try {
        void (^change)(id)=^(id m){
            if (!WBSignature(m,@selector(setFrame:),"v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16")) return;
            CGRect f=((CGRect(*)(id,SEL))objc_msgSend)(m,@selector(frame));
            f.size=size;
            ((void(*)(id,SEL,CGRect))objc_msgSend)(m,@selector(setFrame:),f);
        };
        ((void(*)(id,SEL,id))objc_msgSend)(scene,update,change);
        return CGSizeEqualToSize([self canvasFrame],size);
    } @catch (NSException *e) {WBSlideError(@"canvas",e);return NO;}
}
- (void)restoreCanvas {
    if (self.lastFrame.width && CGSizeEqualToSize([self canvasFrame],self.lastFrame)) {
        CGSize prior=self.previousFrame;
        CGSize local=self.nativeView.bounds.size;
        if (local.width>=120 && local.height>=120 && !CGSizeEqualToSize(local,self.sourceSize) &&
            !CGSizeEqualToSize(local,self.requestedCanvas)) {
            BOOL swapped=fabs(prior.width-self.sourceSize.height)+fabs(prior.height-self.sourceSize.width) <
                         fabs(prior.width-self.sourceSize.width)+fabs(prior.height-self.sourceSize.height);
            prior=swapped?CGSizeMake(local.height,local.width):local;
            self.sourceSize=local;
        }
        [self writeFrame:prior];
    }
    self.previousFrame=CGSizeZero;self.lastFrame=CGSizeZero;
}
- (BOOL)applyCanvas:(CGSize)size {
    if (!WBPinAllowed() || !self.preview || self.phone) return NO;
    CGSize live=[self canvasFrame];
    if (live.width<120 || live.height<120) return NO;
    CGSize base=self.previousFrame.width && CGSizeEqualToSize(live,self.lastFrame)?self.previousFrame:live;
    CGSize src=self.sourceSize;
    BOOL swapped=fabs(base.width-src.height)+fabs(base.height-src.width) <
                 fabs(base.width-src.width)+fabs(base.height-src.height);
    // A background page may have stale or portrait reference bounds.
    // Stage coordinates, not the thumbnail, determine the display axes.
    if (self.fromDock) swapped=self.stageSize.width>self.stageSize.height;
    CGSize frame=swapped?CGSizeMake(size.height,size.width):size;
    if (!CGSizeEqualToSize(live,frame) && ![self writeFrame:frame]) return NO;
    self.previousFrame=base;self.lastFrame=frame;
    return YES;
}
- (BOOL)requestCanvas:(CGSize)size {
    return [self resizeDisplay:size];
}
- (BOOL)resizeDisplay:(CGSize)visible {
    if (!self.preview || self.phone || visible.width<200 || visible.height<180) return NO;
    double k=CGRectIsEmpty(self.splitRect)?
        WBLayoutScale(visible.width,visible.height,self.fitNarrow):
        WBSplitScale(visible.width,visible.height,self.stageSize.height,self.fitNarrow);
    CGSize size=CGSizeMake(round(visible.width*k),round(visible.height*k));
    if (![self applyCanvas:size]) return NO;
    self.requestedCanvas=size;
    if (!self.adjusting) [self signalLayout:size];
    self.reference=size;self.desiredWidth=visible.width;
    self.preview.transform=CGAffineTransformIdentity;
    self.preview.bounds=(CGRect){CGPointZero,size};
    [self arrangeSlide];
    [self.preview setNeedsLayout];[self.preview layoutIfNeeded];
    return YES;
}
