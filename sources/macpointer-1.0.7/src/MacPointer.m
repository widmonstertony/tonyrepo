// MacPointer.dylib: Backports iPadOS 26's macOS-style crisp arrow pointer to iPadOS 16-17.
// Injects ONLY into pointeruid (never SpringBoard, backboardd, or VirtualMac).
// Replaces only the free-space default circular pointer (PSPointerShape systemShape) with a
// tip-anchored black/white arrow CAShapeLayer while preserving 100% of native iPadOS I-beam,
// magnetic button hover morphing, app-icon lift, external display, and auto-hide behavior.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <sys/stat.h>
#import "Release.h"
#import "MPHost.h"
#import "MPOrientation.h"

typedef struct {
    BOOL enabled;
    MPArrowStyle style;
    double scale; // 0.8 .. 1.6, default 1.05
    BOOL hideShadow;
    int rotation;
} MPConfig;

static uint32_t MPSkip, MPLive, MPFeedback;
static MPConfig MPState = { YES, MP_STYLE_CLASSIC_BLACK, 1.05, NO, 0 };
static NSHashTable *MPLiveShapeViews = nil;
static const void *kMPArrowLayerKey = &kMPArrowLayerKey;
static const void *kMPFillLayerKey = &kMPFillLayerKey;
static const void *kMPIsDefaultKey = &kMPIsDefaultKey;

static void (*orig_setPointerShapeAnimated)(id, SEL, id, BOOL, id) = NULL;
static void (*orig_layoutSubviews)(id, SEL) = NULL;

static NSDictionary *MPLoadDiskPrefs(void) {
    struct stat stStd, stJb;
    BOOL hasStd = (stat(MP_PREFS_PATH, &stStd) == 0);
    BOOL hasJb  = (stat(MP_PREFS_JB_PATH, &stJb) == 0);
    const char *p = NULL;
    if (hasStd && hasJb) p = (stJb.st_mtime > stStd.st_mtime) ? MP_PREFS_JB_PATH : MP_PREFS_PATH;
    else if (hasStd) p = MP_PREFS_PATH;
    else if (hasJb) p = MP_PREFS_JB_PATH;
    if (!p) return nil;
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:@(p)];
    return [d isKindOfClass:[NSDictionary class]] ? d : nil;
}

static void MPReloadConfig(void) {
    MPConfig cfg = { YES, MP_STYLE_CLASSIC_BLACK, 1.05, NO, 0 };
    CFPreferencesAppSynchronize(MP_DOMAIN);
    NSDictionary *disk = MPLoadDiskPrefs();

    id (^readVal)(NSString *) = ^id(NSString *key) {
        if (disk && disk[key]) return disk[key];
        CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, MP_DOMAIN);
        return v ? (__bridge_transfer id)v : nil;
    };

    id en = readVal(@"Enabled");
    if ([en respondsToSelector:@selector(boolValue)]) cfg.enabled = [en boolValue];
    id st = readVal(@"Style");
    if ([st respondsToSelector:@selector(intValue)]) {
        int s = [st intValue];
        cfg.style = (s == MP_STYLE_CLASSIC_WHITE) ? MP_STYLE_CLASSIC_WHITE : MP_STYLE_CLASSIC_BLACK;
    }
    id sc = readVal(@"Scale");
    if ([sc respondsToSelector:@selector(doubleValue)]) {
        double v = [sc doubleValue];
        if (v < 0.8) v = 0.8;
        if (v > 1.6) v = 1.6;
        cfg.scale = v;
    }
    id hs = readVal(@"HideShadow");
    if ([hs respondsToSelector:@selector(boolValue)]) cfg.hideShadow = [hs boolValue];

    id rot = readVal(@"ArrowRotation");
    if ([rot respondsToSelector:@selector(intValue)]) cfg.rotation = [rot intValue];
    NSNumber *skip=readVal(@"IgnoreArrowHost");
    NSNumber *live=readVal(@"MovingArrowHost");
    MPSkip=[skip respondsToSelector:@selector(unsignedIntValue)] ? skip.unsignedIntValue : 0;
    MPLive=[live respondsToSelector:@selector(unsignedIntValue)] ? live.unsignedIntValue : 0;
    NSNumber *feedback=readVal(@"PressFeedbackLayer");
    MPFeedback=[feedback respondsToSelector:@selector(unsignedIntValue)] ? feedback.unsignedIntValue : 0;
    MPState = cfg;
}

// Classic macOS / iPadOS 26 arrow path with click-tip anchored precisely at (0, 0).
static CGPathRef MPCreateArrowPath(CGFloat s) {
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, 0.0 * s, 0.0 * s);
    CGPathAddLineToPoint(path, NULL, 0.0 * s, 17.6 * s);
    CGPathAddLineToPoint(path, NULL, 4.3 * s, 13.6 * s);
    CGPathAddLineToPoint(path, NULL, 7.5 * s, 20.4 * s);
    CGPathAddLineToPoint(path, NULL, 9.9 * s, 19.2 * s);
    CGPathAddLineToPoint(path, NULL, 6.8 * s, 12.5 * s);
    CGPathAddLineToPoint(path, NULL, 12.6 * s, 12.5 * s);
    CGPathCloseSubpath(path);
    return path;
}

static BOOL MPIsDefaultCircularShape(id shape) {
    if (!shape) return YES;
    Class cls = objc_getClass("PSPointerShape");
    if (cls && [cls respondsToSelector:sel_registerName("systemShape")]) {
        id sys = ((id (*)(id, SEL))objc_msgSend)(cls, sel_registerName("systemShape"));
        if (sys && [shape isEqual:sys]) return YES;
    }
    if ([shape respondsToSelector:sel_registerName("shapeType")]) {
        NSInteger st = ((NSInteger (*)(id, SEL))objc_msgSend)(shape, sel_registerName("shapeType"));
        if (st == 0) return YES;
    }
    return NO;
}

static void MPEnsureArrowLayers(UIView *view, CAShapeLayer **outOutline, CAShapeLayer **outFill) {
    CAShapeLayer *outline = objc_getAssociatedObject(view, kMPArrowLayerKey);
    CAShapeLayer *fill = objc_getAssociatedObject(view, kMPFillLayerKey);
    if (!outline) {
        outline = [CAShapeLayer layer];
        outline.lineJoin = kCALineJoinRound;
        outline.lineCap = kCALineCapRound;
        outline.zPosition = 9999.0;
        outline.allowsEdgeAntialiasing = YES;

        fill = [CAShapeLayer layer];
        fill.lineJoin = kCALineJoinRound;
        fill.allowsEdgeAntialiasing = YES;
        [outline addSublayer:fill];

        [view.layer addSublayer:outline];
        objc_setAssociatedObject(view, kMPArrowLayerKey, outline, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, kMPFillLayerKey, fill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (outOutline) *outOutline = outline;
    if (outFill) *outFill = fill;
}

static id MPGetIvarObject(id obj, const char *ivarName) {
    Ivar iv = class_getInstanceVariable(object_getClass(obj), ivarName);
    return iv ? object_getIvar(obj, iv) : nil;
}

// The system owns the hotspot and the motion transform. Only the two
// artwork layers should counter-rotate. Use the display of this window,
// never the foreground app's orientation or the main screen by assumption.
static int MPTurns(UIView *view) {
    if (MPState.rotation == 1) return 0;
    if (MPState.rotation == 2) return 1;
    if (MPState.rotation == 3) return -1;
    if (MPState.rotation == 4) return 2;
    UIWindow *window = view.window;
    if (!window) return 0;
    UIScreen *display = window.windowScene.screen ?: window.screen;
    id<UICoordinateSpace> space = display.coordinateSpace;
    if (!space) return 0;
    CGPoint origin = [view convertPoint:CGPointZero toCoordinateSpace:space];
    CGPoint right = [view convertPoint:CGPointMake(16,0) toCoordinateSpace:space];
    CGPoint down = [view convertPoint:CGPointMake(0,16) toCoordinateSpace:space];
    return MPCompensation(right.x-origin.x, right.y-origin.y, down.x-origin.x, down.y-origin.y);
}

static void MPOrient(UIView *view, CAShapeLayer *outline) {
    int turns = MPTurns(view);
    outline.anchorPoint = CGPointZero;
    outline.affineTransform = CGAffineTransformMakeRotation((CGFloat)turns * M_PI_2);
    static int last = 99;
    static int token = -1;
    if (last != turns) {
        if (token < 0) notify_register_check("com.tony.macpointer.orientation", &token);
        if (token >= 0) notify_set_state(token, (uint64_t)(10 + turns));
        last = turns;
    }
}

// Never replace an inherited method on UIView or a shared intermediate class.
// Reserve the subclass slot first and retain the original chain for that slot.
static BOOL MPInstall(Class cls,SEL sel,IMP replacement,IMP *original) {
    Method method=class_getInstanceMethod(cls,sel);
    if (!method) return NO;
    *original=method_getImplementation(method);
    if (class_addMethod(cls,sel,replacement,method_getTypeEncoding(method))) return YES;
    *original=method_setImplementation(class_getInstanceMethod(cls,sel),replacement);
    return NO;
}
static Class MPShapeClass;
static char MPIDKey, MPTagKey, MPSetKey;
static unsigned MPSerial;
static BOOL MPTags;
static BOOL MPSharp=YES, MPCircle=YES;

static unsigned MPSkipID;
static unsigned MPViewID(UIView *v) {
    NSNumber *idNum=objc_getAssociatedObject(v,&MPIDKey);
    if (!idNum) {
        idNum=@(++MPSerial);
        objc_setAssociatedObject(v,&MPIDKey,idNum,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return idNum.unsignedIntValue;
}
static uint32_t MPRole(UIView *v) {
    uint32_t hash=5381;
    for (UIView *p=v;p;p=p.superview) hash=MPHostComponent(hash,object_getClassName(p));
    hash=MPHostComponent(hash,v.window ? "window" : "no-window");
    if (v.window.rootViewController) hash=MPHostComponent(hash,object_getClassName(v.window.rootViewController));
    return (hash & 0x7fffffffU) ?: 1;
}
// A visible tag belongs to the artwork alone. No mouse or app information is collected.
static void MPTag(UIView *v, CAShapeLayer *outline, unsigned index, BOOL show) {
    CATextLayer *badge=objc_getAssociatedObject(v,&MPTagKey);
    if (!show) { badge.hidden=YES; return; }
    if (!badge) {
        badge=[CATextLayer layer];
        badge.contentsScale=3;
        badge.alignmentMode=kCAAlignmentCenter;
        badge.fontSize=14;
        badge.cornerRadius=4;
        badge.backgroundColor=UIColor.systemIndigoColor.CGColor;
        badge.foregroundColor=UIColor.whiteColor.CGColor;
        badge.frame=CGRectMake(13,5,28,19);
        badge.string=[NSString stringWithFormat:@"%u",index];
        [outline addSublayer:badge];
        objc_setAssociatedObject(v,&MPTagKey,badge,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    badge.hidden=NO;
}
static void MPPublish(const char *key,uint64_t state) {
    static NSMutableDictionary<NSString *,NSNumber *> *tokens;
    if (!tokens) tokens=[NSMutableDictionary new];
    NSNumber *num=tokens[@(key)];
    if (!num) {
        int token=-1;
        if (notify_register_check(key,&token)!=NOTIFY_STATUS_OK) return;
        num=@(token);
        tokens[@(key)]=num;
    }
    notify_set_state(num.intValue,state);
}
static void MPCensus(void) {
    unsigned count=0;
    for (UIView *v in MPLiveShapeViews.allObjects) {
        unsigned idx=MPViewID(v);
        if (idx>99) continue;
        ++count;
        CALayer *outline=objc_getAssociatedObject(v,kMPArrowLayerKey);
        unsigned bits=(v.window?1:0) | (v.hidden?2:0) | (outline.hidden?4:0) |
          (objc_getAssociatedObject(v,&MPSetKey)?8:0) | (MPGetIvarObject(v,"_pointerShape")?16:0) |
          (v.superview?32:0) | (CGRectIsEmpty(v.bounds)?64:0) | (v.layer.superlayer?128:0);
        char key[80];
        snprintf(key,sizeof(key),"com.tony.macpointer.v%u",idx);
        MPPublish(key,(uint64_t)MPRole(v)*1000+bits);
    }
    MPPublish("com.tony.macpointer.count",count*1000+MPSerial);
}
// Leave the host and all sibling sublayers alone. Reassert opacity only
// for the two native views that supply the system dot during a click.
static void MPFade(id obj,BOOL hide) {
    if (![obj isKindOfClass:UIView.class]) return;
    UIView *v=obj;
    CGFloat opacity=hide ? 0 : 1;
    if (v.alpha!=opacity) v.alpha=opacity;
    if (hide && MPCircle && [v.layer animationForKey:@"opacity"])
        [v.layer removeAnimationForKey:@"opacity"];
}

// Native button feedback can be another drawable within the shape, or
// a dedicated effect view beside it. Only modify pointeruid artwork.
static char MPMutedKey;
static unsigned MPNativeMode=1;
static NSHashTable<CALayer *> *MPMuted;
static NSMutableDictionary<NSNumber *,NSString *> *MPMap;
static CFTimeInterval MPMapUntil;
static BOOL MPProtected(CALayer *l) {
    if ([l.delegate isKindOfClass:MPShapeClass]) return YES;
    for (UIView *v in MPLiveShapeViews.allObjects) {
        if (l==objc_getAssociatedObject(v,kMPArrowLayerKey)) return YES;
        for (CALayer *p=v.layer;p;p=p.superlayer) if (l==p) return YES;
    }
    return NO;
}
static void MPMute(CALayer *l,BOOL hide) {
    NSNumber *saved=objc_getAssociatedObject(l,&MPMutedKey);
    if (hide) {
        if (!saved) {
            objc_setAssociatedObject(l,&MPMutedKey,@(l.hidden),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [MPMuted addObject:l];
        }
        if (!l.hidden) l.hidden=YES;
    } else if (saved) {
        if (l.hidden) l.hidden=saved.boolValue;
        objc_setAssociatedObject(l,&MPMutedKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [MPMuted removeObject:l];
    }
}
static unsigned MPKey(CALayer *l) {
    uint32_t key=5381;
    for (CALayer *p=l;p;p=p.superlayer) {
        key=MPHostComponent(key,object_getClassName(p));
        if (p.delegate) key=MPHostComponent(key,object_getClassName(p.delegate));
    }
    return (key&0x7fffffffU) ?: 1;
}
// On-demand tree report contains only class names, layer type, and flags.
// Never includes input coordinates, display content, app names or text.
static void MPObserve(CALayer *l, NSString *where) {
    if (!l || !MPMap || CACurrentMediaTime()>MPMapUntil || MPMap.count>=64) return;
    unsigned key=MPKey(l);
    NSString *name=l.delegate ? NSStringFromClass([l.delegate class]) : @"-";
    NSString *kind=NSStringFromClass(l.class);
    NSString *record=[NSString stringWithFormat:@"%@ %u %@/%@ %d%d%d%d", where,key,name,kind,
          l.hidden, l.opacity<0.01, l.animationKeys.count>0, objc_getAssociatedObject(l,&MPMutedKey)!=nil];
    NSString *last=MPMap[@(key)];
    if (!last || l.animationKeys.count || (!l.hidden && l.opacity>0.01))
        MPMap[@(key)]=record;
}
static void MPDump(void) {
    NSString *text=[MPMap.allValues componentsJoinedByString:@"\n"];
    NSData *data=[text dataUsingEncoding:NSUTF8StringEncoding];
    const uint8_t *bytes=data.bytes;
    unsigned length=(unsigned)MIN(data.length,2800);
    for(unsigned i=0;i<length;i+=7) {
        char key[80];
        uint64_t word=0;
        for(unsigned j=0;j<7 && i+j<length;j++) word|=(uint64_t)bytes[i+j]<<(j*8);
        snprintf(key,sizeof(key),"com.tony.macpointer.tree%u",i/7);
        MPPublish(key,word);
    }
    MPPublish("com.tony.macpointer.length",length);
}
static void MPInspectBranch(CALayer *branch,NSString *where,BOOL active,BOOL native,unsigned depth) {
    if (!branch) return;
    BOOL observing=MPMap && CACurrentMediaTime()<MPMapUntil;
    for (CALayer *l in branch.sublayers) {
        if (observing) MPObserve(l,where);
        BOOL match=MPFeedback && MPKey(l)==MPFeedback;
        BOOL candidate=(native && (MPNativeMode&1)) || match;
        BOOL protected=candidate && MPProtected(l);
        if (candidate || objc_getAssociatedObject(l,&MPMutedKey))
            MPMute(l,MPMayMask(MPCircle,active,protected,native && (MPNativeMode&1),match));
        if (depth && (observing || MPFeedback) && ![l.delegate isKindOfClass:MPShapeClass] &&
            ![l.delegate isKindOfClass:UIWindow.class] && ![l isKindOfClass:CATextLayer.class])
            MPInspectBranch(l,[where stringByAppendingString:@"."],active,NO,depth-1);
    }
}
static void MPPress(UIView *view,BOOL active) {
    if (!view || ![view isKindOfClass:MPShapeClass]) return;
    if (!MPMuted) MPMuted=[NSHashTable weakObjectsHashTable];
    CALayer *shape=view.layer;
    MPInspectBranch(shape,@"art",active,YES,1);
    if (!(MPFeedback || (MPMap && CACurrentMediaTime()<MPMapUntil))) return;
    CALayer *branch=shape;
    for (unsigned i=0;branch && i<5;i++,branch=branch.superlayer) {
        MPObserve(branch,[NSString stringWithFormat:@"host%u",i]);
        for (CALayer *l in branch.superlayer.sublayers) {
            if (l==branch) continue;
            NSString *label=[NSString stringWithFormat:@"peer%u",i];
            MPObserve(l,label);
            if (MPFeedback && MPKey(l)==MPFeedback)
                MPMute(l,MPMayMask(MPCircle,active,MPProtected(l),NO,YES));
            if (![l.delegate isKindOfClass:MPShapeClass])
                MPInspectBranch(l,label,active,NO,1);
        }
    }
}
static void MPResetMuted(void) {
    for (CALayer *l in MPMuted.allObjects) MPMute(l,NO);
}

static void MPApplyVisualState(UIView *view) {
    if (!view || ![view isKindOfClass:MPShapeClass]) return;
    unsigned index=MPViewID(view);
    NSNumber *defNum = objc_getAssociatedObject(view, kMPIsDefaultKey);
    BOOL isDefault = defNum ? [defNum boolValue] : YES;
    BOOL replace = MPState.enabled && isDefault;
    BOOL excluded = MPSkipID==index || (MPSkip && MPExcluded(MPRole(view),MPSkip,MPLive));
    BOOL showArrow = replace && !excluded;

    CAShapeLayer *outline = nil, *fill = nil;
    MPEnsureArrowLayers(view, &outline, &fill);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    if (showArrow) {
        view.clipsToBounds = NO;
        view.layer.masksToBounds = NO;

        CGFloat density=MPSharp ? MAX(3.0,view.window.screen.scale) : 1.0;
        outline.contentsScale=fill.contentsScale=density;
        outline.rasterizationScale=fill.rasterizationScale=density;
        outline.shouldRasterize=fill.shouldRasterize=NO;
        CGFloat sc = (CGFloat)MPState.scale;
        CGPathRef path = MPCreateArrowPath(sc);
        outline.path = path;
        fill.path = path;
        CGPathRelease(path);

        BOOL isWhiteFill = (MPState.style == MP_STYLE_CLASSIC_WHITE);
        UIColor *fillCol = isWhiteFill ? [UIColor whiteColor] : [UIColor blackColor];
        UIColor *borderCol = isWhiteFill ? [UIColor blackColor] : [UIColor whiteColor];

        if (MPTags) {
            fillCol=[UIColor colorWithHue:fmod(0.61803399*index,1.0) saturation:0.92 brightness:1 alpha:1];
            borderCol=UIColor.blackColor;
        }
        outline.fillColor = borderCol.CGColor;
        outline.strokeColor = borderCol.CGColor;
        outline.lineWidth = 2.6 * sc;
        fill.fillColor = fillCol.CGColor;
        fill.strokeColor = NULL;

        if (!MPState.hideShadow) {
            outline.shadowColor = [UIColor blackColor].CGColor;
            outline.shadowOpacity = 0.36f;
            outline.shadowRadius = 2.2f * sc;
            outline.shadowOffset = CGSizeMake(0.0, 1.4 * sc);
        } else {
            outline.shadowOpacity = 0.0f;
        }

        // Anchor the arrow tip precisely at the pointer hotspot (center of PUIDPointerShapeView).
        MPOrient(view, outline);
        CGPoint tip=CGPointMake(CGRectGetMidX(view.bounds),CGRectGetMidY(view.bounds));
        CGFloat native=view.window.screen.scale ?: 2;
        if (MPSharp) tip=CGPointMake(round(tip.x*native)/native,round(tip.y*native)/native);
        outline.position=tip;
        MPTag(view,outline,index,MPTags);
        outline.hidden = NO;
    } else {
        outline.hidden = YES;
    }

    MPFade(MPGetIvarObject(view,"_shapeMorphingBackdropContainer"),replace);
    MPFade(MPGetIvarObject(view,"_shapeMorphingView"),replace);
    id dot=MPGetIvarObject(view,"_axCenterDotShapeLayer");
    if ([dot isKindOfClass:CALayer.class]) ((CALayer *)dot).hidden=replace;

    MPPress(view,replace);
    [CATransaction commit];
}

static void hook_setPointerShapeAnimated(id selfObj, SEL _cmd, id shape, BOOL animated, id completion) {
    if (MPLiveShapeViews) [MPLiveShapeViews addObject:selfObj];
    objc_setAssociatedObject(selfObj,&MPSetKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL isDefault = MPIsDefaultCircularShape(shape);
    objc_setAssociatedObject(selfObj, kMPIsDefaultKey, @(isDefault), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    void (^origComp)(BOOL) = completion;
    __weak UIView *weakView = (UIView *)selfObj;
    void (^wrappedComp)(BOOL) = ^(BOOL finished) {
        UIView *strongView = weakView;
        if (strongView) MPApplyVisualState(strongView);
        if (origComp) origComp(finished);
    };

    if (orig_setPointerShapeAnimated) {
        orig_setPointerShapeAnimated(selfObj, _cmd, shape, animated, wrappedComp);
    }
    MPApplyVisualState((UIView *)selfObj);
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *strongView = weakView;
        if (strongView) MPApplyVisualState(strongView);
    });
}

static void hook_layoutSubviews(id selfObj, SEL _cmd) {
    if (MPLiveShapeViews) [MPLiveShapeViews addObject:selfObj];
    if (orig_layoutSubviews) orig_layoutSubviews(selfObj, _cmd);
    if (!objc_getAssociatedObject(selfObj, kMPIsDefaultKey)) {
        id curShape = MPGetIvarObject(selfObj, "_pointerShape");
        objc_setAssociatedObject(selfObj, kMPIsDefaultKey,
                                 @(MPIsDefaultCircularShape(curShape)),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    MPApplyVisualState((UIView *)selfObj);
}

static void MPRefreshAllViews(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIView *v in [MPLiveShapeViews allObjects]) {
            MPApplyVisualState(v);
        }
    });
}

__attribute__((constructor)) static void MPMacPointerInit(void) {
    @autoreleasepool {
        MPLiveShapeViews = [NSHashTable weakObjectsHashTable];
        MPReloadConfig();

        Class shapeViewCls = objc_getClass("PUIDPointerShapeView");
        if (!shapeViewCls) return;

        MPShapeClass=shapeViewCls;
        BOOL inheritedShape=MPInstall(shapeViewCls,sel_registerName("setPointerShape:animated:completion:"),
                                      (IMP)hook_setPointerShapeAnimated,(IMP *)&orig_setPointerShapeAnimated);
        BOOL inheritedLayout=MPInstall(shapeViewCls,@selector(layoutSubviews),(IMP)hook_layoutSubviews,(IMP *)&orig_layoutSubviews);
        MPPublish("com.tony.macpointer.hooks",10700+inheritedShape*10+inheritedLayout);
        int probe=-1;
        notify_register_dispatch("com.tony.macpointer.probe",&probe,dispatch_get_main_queue(),^(int t){
            uint64_t command=0;
            if (notify_get_state(t,&command)) return;
            if (command==10) { MPMap=[NSMutableDictionary new]; MPMapUntil=CACurrentMediaTime()+45.0; }
            if (command==11) { MPDump(); return; }
            if (command==12) { MPMapUntil=0; MPMap=nil; }
            if (command==13 || command==14) { MPResetMuted(); MPNativeMode=command==13; }
            if (command==6 || command==9) MPResetMuted();
            if (command==1 || command==2) MPTags=command==1;
            if (command==3 || command==4) MPSharp=command==3;
            if (command==5 || command==6) MPCircle=command==5;
            if (command>=100 && command<200) MPSkipID=(unsigned)(command-100);
            if (command==9) { MPSkipID=0; MPSkip=MPLive=0; MPTags=NO; MPSharp=NO; MPCircle=NO; }
            if (command!=0) MPRefreshAllViews();
            dispatch_async(dispatch_get_main_queue(),^{ MPCensus(); });
        });
        dispatch_async(dispatch_get_main_queue(),^{
            NSTimer *timer=[NSTimer timerWithTimeInterval:0.10 repeats:YES block:^(__unused NSTimer *timer) {
                if (!MPState.enabled || !MPCircle) return;
                for (UIView *v in MPLiveShapeViews.allObjects) {
                    NSNumber *def=objc_getAssociatedObject(v,kMPIsDefaultKey);
                    MPPress(v,def.boolValue);
                    if (!def.boolValue) continue;
                    MPFade(MPGetIvarObject(v,"_shapeMorphingBackdropContainer"),YES);
                    MPFade(MPGetIvarObject(v,"_shapeMorphingView"),YES);
                }
            }];
            timer.tolerance=.03;
            [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
        });
        NSArray *changes = @[UIWindowDidBecomeVisibleNotification, UIScreenModeDidChangeNotification,
                             UISceneDidActivateNotification, UIDeviceOrientationDidChangeNotification];
        for (NSNotificationName change in changes) {
            [[NSNotificationCenter defaultCenter] addObserverForName:change object:nil
                 queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
                     MPRefreshAllViews();
                     dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 450 * NSEC_PER_MSEC),
                                    dispatch_get_main_queue(), ^{ MPRefreshAllViews(); });
                 }];
        }
        int token = -1;
        notify_register_dispatch(MP_PREFS_CHANGED, &token, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            MPResetMuted();
            MPReloadConfig();
            MPRefreshAllViews();
        });
    }
}
