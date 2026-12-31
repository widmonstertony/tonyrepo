#import "WBPlacement.h"
// Carry the last windowed geometry through the system zoom transaction.
// Keep the bookmark on the scene, not on an app identifier or a recycled pill.
@interface WBWindowBookmark : NSObject
@property(nonatomic,strong) id attributes;
@property(nonatomic) CGSize stage;
@end
@implementation WBWindowBookmark
@end
static const void *WBBookmarkKey=&WBBookmarkKey;
static id (*WBReplaceAttributes)(id,SEL,id,id);
static id (*WBAutoPlace)(id,SEL,id,id,NSUInteger,NSInteger,id,NSInteger);
static id (*WBAutoPlace16)(id,SEL,id,NSInteger,id,CGFloat,CGFloat,id,id,CGRect,BOOL,BOOL);
static id WBZoomItem,WBZoomTarget;
static unsigned WBZoomSequence;
static SEL WBReframeSelector(void) {
    return sel_registerName("appLayoutByModifyingLayoutAttributes:forItem:");
}
static id WBAttributes(id layout,id item) {
    SEL sel=sel_registerName("layoutAttributesForItem:");
    if (!layout || !item || ![layout respondsToSelector:sel]) return nil;
    return ((id(*)(id,SEL,id))objc_msgSend)(layout,sel,item);
}
static id WBReplaceForZoom(id layout,SEL cmd,id attrs,id item) {
    if (NSThread.isMainThread && WBZoomItem && [item isEqual:WBZoomItem]) {
        if (WBZoomTarget && attrs && WBState.enabled) attrs=WBZoomTarget;
    }
    return WBReplaceAttributes(layout,cmd,attrs,item);
}
static id WBPlaceForZoom(id calc,SEL cmd,id layout,id previous,NSUInteger options,NSInteger orientation,id scene,NSInteger source) {
    if (NSThread.isMainThread && WBZoomItem && WBAttributes(layout,WBZoomItem)) {
        if (WBZoomTarget && WBState.enabled && WBReplaceAttributes)
            layout=WBReplaceAttributes(layout,WBReframeSelector(),WBZoomTarget,WBZoomItem) ?: layout;
    }
    return WBAutoPlace(calc,cmd,layout,previous,options,orientation,scene,source);
}
// 16.x takes drag state and container bounds instead of a previous
// layout and a window scene. Respect live drags and orientation changes.
static id WBPlaceForZoom16(id calc,SEL cmd,id layout,NSInteger orientation,id ch,CGFloat dock,CGFloat scale,
                           id drag,id previous,CGRect bounds,BOOL stripHidden,BOOL dockHidden) {
    if (!drag && !previous && NSThread.isMainThread && WBZoomItem && WBAttributes(layout,WBZoomItem)) {
        if (WBZoomTarget && WBState.enabled && WBReplaceAttributes)
            layout=WBReplaceAttributes(layout,WBReframeSelector(),WBZoomTarget,WBZoomItem) ?: layout;
    }
    return WBAutoPlace16(calc,cmd,layout,orientation,ch,dock,scale,drag,previous,bounds,stripHidden,dockHidden);
}
static void WBInstallZoom(void) {
    Class layout=objc_getClass("SBAppLayout"),calc=objc_getClass("SBDisplayItemLayoutAttributesCalculator");
    SEL sel=WBReframeSelector(),place=sel_registerName("appLayoutByPerformingAutoLayoutForAppLayout:previousAppLayout:options:containerOrientation:windowScene:source:");
    if (!calc || !layout || !WBClassOwnsSelector(layout,sel)) return;
    Method m=class_getInstanceMethod(layout,sel),p=class_getInstanceMethod(calc,place);
    if (!m || strcmp(method_getTypeEncoding(m),"@32@0:8@16@24")) return;
    if (p && WBClassOwnsSelector(calc,place) && !strcmp(method_getTypeEncoding(p),"@64@0:8@16@24Q32q40@48q56")) {
        WBAutoPlace=(__typeof__(WBAutoPlace))method_setImplementation(p,(IMP)WBPlaceForZoom);
    } else {
        SEL legacy=sel_registerName("_appLayoutByPerformingAutoLayoutIfNeededInAppLayout:containerOrientation:chamoisLayoutAttributes:floatingDockHeight:screenScale:draggingItem:overlappingModelBeforeDragging:bounds:prefersStripHidden:prefersDockHidden:");
        Method l=class_getInstanceMethod(calc,legacy);
        if (!l || !WBClassOwnsSelector(calc,legacy) || strcmp(method_getTypeEncoding(l),"@112@0:8@16q24@32d40d48@56@64{CGRect={CGPoint=dd}{CGSize=dd}}72B104B108")) return;
        WBInstallPosition16();
        WBAutoPlace16=(__typeof__(WBAutoPlace16))method_setImplementation(l,(IMP)WBPlaceForZoom16);
    }
    WBReplaceAttributes=(__typeof__(WBReplaceAttributes))method_setImplementation(m,(IMP)WBReplaceForZoom);
}
static const void *WBTileMark=&WBTileMark;
static BOOL WBStartPlacement(id vc,UIView *sender,WBPlace place) {
    if (!WBReplaceAttributes || !NSThread.isMainThread) return NO;
    UIView *container=WBContainer(sender);
    id layout=WBGetObject(container,"appLayout");
    id handle=WBGetObject(vc,"sceneHandle");
    id item=WBGetObject(handle,"displayItemRepresentation");
    id attrs=WBAttributes(layout,item);
    CGSize stage=container.superview.bounds.size, window=sender.superview.bounds.size;
    BOOL full=fabs(stage.width-window.width)<2 && fabs(stage.height-window.height)<2;
    const void *key=place==WBNormal?WBBookmarkKey:WBTileMark;
    WBWindowBookmark *mark=objc_getAssociatedObject(handle,key);
    id target=nil;
    if (place!=WBNormal) {
        if (!attrs || !handle || !item) return NO;
        target=place==WBUndo?(CGSizeEqualToSize(mark.stage,stage)?mark.attributes:nil):
            WBPlaced(attrs,container.superview.bounds,WBPlacementFrame(sender,place));
        if (!target) return NO;
    }
    if (attrs && handle && ((place==WBNormal && !full) || (place!=WBNormal && place!=WBUndo)) && window.width>=240 && window.height>=220 &&
        window.width<=stage.width && window.height<=stage.height) {
        mark=[WBWindowBookmark new];
        mark.attributes=attrs;
        mark.stage=stage;
        objc_setAssociatedObject(handle,key,mark,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    WBZoomTarget=place!=WBNormal ? target:full && attrs && CGSizeEqualToSize(mark.stage,stage) ? mark.attributes:nil;
    WBZoomItem=item;
    unsigned seq=++WBZoomSequence;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,350*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if (seq!=WBZoomSequence) return;
        WBZoomItem=nil;
        WBZoomTarget=nil;
    });
    if (place==WBUndo) objc_setAssociatedObject(handle,key,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}
#import "WBPin.h"
