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

typedef struct {
    BOOL enabled;
    MPArrowStyle style;
    double scale; // 0.8 .. 1.6, default 1.05
    BOOL hideShadow;
} MPConfig;

static MPConfig MPState = { YES, MP_STYLE_CLASSIC_BLACK, 1.05, NO };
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
    MPConfig cfg = { YES, MP_STYLE_CLASSIC_BLACK, 1.05, NO };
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

static void MPApplyVisualState(UIView *view) {
    if (!view) return;
    NSNumber *defNum = objc_getAssociatedObject(view, kMPIsDefaultKey);
    BOOL isDefault = defNum ? [defNum boolValue] : YES;
    BOOL showArrow = MPState.enabled && isDefault;

    CAShapeLayer *outline = nil, *fill = nil;
    MPEnsureArrowLayers(view, &outline, &fill);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    if (showArrow) {
        view.clipsToBounds = NO;
        view.layer.masksToBounds = NO;

        CGFloat sc = (CGFloat)MPState.scale;
        CGPathRef path = MPCreateArrowPath(sc);
        outline.path = path;
        fill.path = path;
        CGPathRelease(path);

        BOOL isWhiteFill = (MPState.style == MP_STYLE_CLASSIC_WHITE);
        UIColor *fillCol = isWhiteFill ? [UIColor whiteColor] : [UIColor blackColor];
        UIColor *borderCol = isWhiteFill ? [UIColor blackColor] : [UIColor whiteColor];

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
        outline.position = CGPointMake(CGRectGetMidX(view.bounds), CGRectGetMidY(view.bounds));
        outline.hidden = NO;
    } else {
        outline.hidden = YES;
    }

    // Hide the native circular backdrop ONLY while our arrow is displayed.
    id backdropContainer = MPGetIvarObject(view, "_shapeMorphingBackdropContainer");
    if ([backdropContainer isKindOfClass:[UIView class]]) {
        ((UIView *)backdropContainer).alpha = showArrow ? 0.0 : 1.0;
    }
    id morphView = MPGetIvarObject(view, "_shapeMorphingView");
    if ([morphView isKindOfClass:[UIView class]]) {
        ((UIView *)morphView).alpha = showArrow ? 0.0 : 1.0;
    }
    id axDot = MPGetIvarObject(view, "_axCenterDotShapeLayer");
    if ([axDot isKindOfClass:[CALayer class]]) {
        ((CALayer *)axDot).hidden = showArrow;
    }

    [CATransaction commit];
}

static void hook_setPointerShapeAnimated(id selfObj, SEL _cmd, id shape, BOOL animated, id completion) {
    if (MPLiveShapeViews) [MPLiveShapeViews addObject:selfObj];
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

        Method mSet = class_getInstanceMethod(shapeViewCls, sel_registerName("setPointerShape:animated:completion:"));
        if (mSet) {
            orig_setPointerShapeAnimated = (void (*)(id, SEL, id, BOOL, id))method_setImplementation(mSet, (IMP)hook_setPointerShapeAnimated);
        }
        Method mLayout = class_getInstanceMethod(shapeViewCls, @selector(layoutSubviews));
        if (mLayout) {
            orig_layoutSubviews = (void (*)(id, SEL))method_setImplementation(mLayout, (IMP)hook_layoutSubviews);
        }

        int token = -1;
        notify_register_dispatch(MP_PREFS_CHANGED, &token, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            MPReloadConfig();
            MPRefreshAllViews();
        });
    }
}
