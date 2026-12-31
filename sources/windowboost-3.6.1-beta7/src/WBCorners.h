// The page uses the same mask for hit-testing as for drawing. Leave the
// corner views in the hierarchy and mask only their artwork.
static BOOL WBFourCorners;
static NSUInteger (*originalCorners)(id,SEL,NSInteger,id);
static void (*originalPageCorners)(UIView *,SEL,NSUInteger);
static const void *WBMarkKey=&WBMarkKey;
static BOOL WBAllCornersEnabled(void) {
    return WBState.enabled && WBState.free_resize_grid && WBFourCorners;
}
static NSUInteger WBCorners(id obj,SEL cmd,NSInteger role,id layout) {
    NSUInteger allowed=originalCorners(obj,cmd,role,layout);
    return WBTouchCorners(allowed,layout && WBAllCornersEnabled());
}
// On 16.x the grabber has a system shape mask. Keep it for reuse when
// the window changes size or the user turns off four-corner dragging.
static const void *WBShapeKey=&WBShapeKey;
static void WBHideMark(CALayer *layer,BOOL hide) {
    CALayer *own=objc_getAssociatedObject(layer,WBMarkKey);
    if (hide && (!own || layer.mask!=own)) {
        if (!own) {
            own=[CALayer layer];
            objc_setAssociatedObject(layer,WBMarkKey,own,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        objc_setAssociatedObject(layer,WBShapeKey,layer.mask,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        layer.mask=own;
    } else if (!hide && own) {
        if (layer.mask==own) layer.mask=objc_getAssociatedObject(layer,WBShapeKey);
        objc_setAssociatedObject(layer,WBShapeKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(layer,WBMarkKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
static void WBApplyMarks(UIView *page,UIView *host,int depth,NSUInteger visible) {
    Class grabber=NSClassFromString(@"SBAppResizeGrabberView");
    for (UIView *v in host.subviews) {
        if (![v isKindOfClass:grabber]) {
            if (depth && v.subviews.count)
                WBApplyMarks(page,v,depth-1,visible);
            continue;
        }
        CGPoint center=[host convertPoint:v.center toView:page];
        NSUInteger bit=(center.y>CGRectGetMidY(page.bounds)?4:1)*
                       (center.x>CGRectGetMidX(page.bounds)?2:1);
        WBHideMark(v.layer,!(visible & bit));
    }
}
static void (*WBUpdateGrabbers)(UIView *,SEL);
static void WBRefreshMarks(UIView *v) {
    NSUInteger mask=((NSUInteger(*)(id,SEL))objc_msgSend)(v,sel_registerName("allowedTouchResizeCorners"));
    NSUInteger visible=15;
    if (mask==15 && WBAllCornersEnabled()) {
        CGSize size=v.bounds.size, screen=v.window.bounds.size;
        BOOL full=screen.width>0 && fabs(MAX(screen.width,screen.height)-MAX(size.width,size.height))<2 &&
            fabs(MIN(screen.width,screen.height)-MIN(size.width,size.height))<2;
        visible=full?0:WBVisibleCorners(mask,true);
    }
    WBApplyMarks(v,v,WBUpdateGrabbers ? 5 : 0,visible);
}

static void WBScheduleMarks(UIView *page);
static void WBUpdateMarks(UIView *page,SEL cmd) {
    WBUpdateGrabbers(page,cmd);
    WBScheduleMarks(page);
}
static const void *WBMarkPending=&WBMarkPending;
static void WBScheduleMarks(UIView *page) {
    if (objc_getAssociatedObject(page,WBMarkPending)) return;
    objc_setAssociatedObject(page,WBMarkPending,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weak=page;
    dispatch_async(dispatch_get_main_queue(),^{
        UIView *v=weak;if(!v)return;
        objc_setAssociatedObject(v,WBMarkPending,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        WBRefreshMarks(v);
    });
}
static void WBPageCorners(UIView *page,SEL cmd,NSUInteger mask) {
    originalPageCorners(page,cmd,mask);
    WBScheduleMarks(page);
}
static void WBInstallCorners(void) {
    Class cls=objc_getClass("SBFullScreenContinuousExposeSwitcherModifier");
    Class page=objc_getClass("SBAppSwitcherPageView");
    SEL sel=sel_registerName("activeCornersForTouchResizeForLayoutRole:inAppLayout:");
    SEL set=sel_registerName("setAllowedTouchResizeCorners:");
    if (!cls || !page || !objc_getClass("SBAppResizeGrabberView") || !WBClassOwnsSelector(cls,sel) || !WBClassOwnsSelector(page,set)) return;
    Method m=class_getInstanceMethod(cls,sel),p=class_getInstanceMethod(page,set);
    Method get=class_getInstanceMethod(page,sel_registerName("allowedTouchResizeCorners"));
    if (!m || !p || !get || strcmp(method_getTypeEncoding(get),"Q16@0:8") ||
        strcmp(method_getTypeEncoding(m),"Q32@0:8q16@24") || strcmp(method_getTypeEncoding(p),"v24@0:8Q16")) return;
    SEL refresh=sel_registerName("_updateGrabberVisibilities");
    Method refreshMethod=class_getInstanceMethod(page,refresh);
    if (refreshMethod && WBClassOwnsSelector(page,refresh) && !strcmp(method_getTypeEncoding(refreshMethod),"v16@0:8"))
        WBUpdateGrabbers=(__typeof__(WBUpdateGrabbers))method_setImplementation(refreshMethod,(IMP)WBUpdateMarks);
    originalPageCorners=(__typeof__(originalPageCorners))method_setImplementation(p,(IMP)WBPageCorners);
    originalCorners=(__typeof__(originalCorners))method_setImplementation(m,(IMP)WBCorners);
}
