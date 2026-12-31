// The OS reuses and animates its dots whenever focus changes. Suppress only
// the actual view returned by SBTopAffordanceViewController.dotsView.
// Remember the most recent system request for when the feature is turned off.
@interface WBSystemDots : NSObject
@property(nonatomic,weak) UIView *view;
@property(nonatomic) BOOL hidden,interactive;
@property(nonatomic) CGFloat alpha;
@end
@implementation WBSystemDots
@end
static const void *WBDotsKey=&WBDotsKey;
static const void *WBDotsOwner=&WBDotsOwner;
static IMP WBDotsOriginal(Class cls,SEL sel) {
    return (IMP)[objc_getAssociatedObject(cls,sel) pointerValue];
}
static void WBDotHidden(UIView *v,SEL cmd,BOOL value) {
    WBSystemDots *state=objc_getAssociatedObject(v,WBDotsKey);
    if (state) state.hidden=value;
    Class cls=object_getClass(v);
    while (cls && !WBDotsOriginal(cls,cmd)) cls=class_getSuperclass(cls);
    if (cls) ((void(*)(id,SEL,BOOL))WBDotsOriginal(cls,cmd))(v,cmd,state?YES:value);
}
static void WBDotAlpha(UIView *v,SEL cmd,CGFloat value) {
    WBSystemDots *state=objc_getAssociatedObject(v,WBDotsKey);
    if (state) state.alpha=value;
    Class cls=object_getClass(v);
    while (cls && !WBDotsOriginal(cls,cmd)) cls=class_getSuperclass(cls);
    if (cls) ((void(*)(id,SEL,CGFloat))WBDotsOriginal(cls,cmd))(v,cmd,state?0:value);
}
static void WBManageDots(id vc,UIView *dots,BOOL enabled) {
    WBSystemDots *state=objc_getAssociatedObject(vc,WBDotsOwner);
    UIView *old=state.view;
    if (state && (old!=dots || !enabled)) {
        if (old && objc_getAssociatedObject(old,WBDotsKey)==state) {
            objc_setAssociatedObject(old,WBDotsKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            old.hidden=state.hidden;old.alpha=state.alpha;old.userInteractionEnabled=state.interactive;
        }
        objc_setAssociatedObject(vc,WBDotsOwner,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        state=nil;
    }
    if (!enabled || !dots || state) return;
    state=[WBSystemDots new];state.view=dots;
    state.hidden=dots.hidden;state.alpha=dots.alpha;state.interactive=dots.userInteractionEnabled;
    dots.hidden=YES;dots.alpha=0;dots.userInteractionEnabled=NO;
    objc_setAssociatedObject(dots,WBDotsKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(vc,WBDotsOwner,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    Class cls=object_getClass(dots);
    if (![NSStringFromClass(cls) containsString:@"Affordance"] || WBDotsOriginal(cls,@selector(setHidden:))) return;
    SEL keys[]={@selector(setHidden:),@selector(setAlpha:)};
    for(int i=0;i<2;i++){
        SEL key=keys[i];
        Method m=class_getInstanceMethod(cls,key);
        IMP orig=method_getImplementation(m);
        if (orig==(IMP)WBDotHidden || orig==(IMP)WBDotAlpha) continue;
        objc_setAssociatedObject(cls,key,[NSValue valueWithPointer:orig],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        class_replaceMethod(cls,key,i?(IMP)WBDotAlpha:(IMP)WBDotHidden,method_getTypeEncoding(m));
    }
}
