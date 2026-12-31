#import "WBTiles.h"

static UIView *WBContainer(UIView *v) {
    Class c=NSClassFromString(@"SBFluidSwitcherItemContainer");
    while (v && ![v isKindOfClass:c]) v=v.superview;
    return v;
}
static BOOL WBSignature(id obj,SEL sel,const char *encoding) {
    Method m=obj?class_getInstanceMethod(object_getClass(obj),sel):NULL;
    return m && !strcmp(method_getTypeEncoding(m),encoding);
}
static CGRect WBPlacementFrame(UIView *sender,WBPlace place) {
    UIView *parent=WBContainer(sender).superview;
    CGSize size=parent.bounds.size,win=sender.superview.bounds.size;
    if (size.width<500 || size.height<500) return CGRectZero;
    CGFloat left=WBKeepLeftStripEnabled?MIN(172,round(size.width*.17)):24;
    CGFloat top=MAX(28,parent.safeAreaInsets.top+4);
    CGFloat bottom=MAX(164,parent.safeAreaInsets.bottom+132);
    WBBox box;
    if (!WBTile((WBBox){left,top,floor(size.width-left-24),floor(size.height-top-bottom)},
                win.width,win.height,place,240,220,&box)) return CGRectZero;
    return CGRectMake(box.x,box.y,box.w,box.h);
}
typedef struct { CGSize size; CGRect stage; NSInteger reason; } WBAttributedExtent;
static id WBPlaced(id attrs,CGRect bounds,CGRect rect) {
    if (!attrs || CGRectIsEmpty(rect) || !CGRectContainsRect(bounds,rect)) return nil;
    SEL policy=sel_registerName("attributesByModifyingSizingPolicy:");
    if (!WBSignature(attrs,policy,"@24@0:8q16")) return nil;
    attrs=((id(*)(id,SEL,NSInteger))objc_msgSend)(attrs,policy,0);
    CGPoint p=CGPointMake(CGRectGetMidX(rect),CGRectGetMidY(rect));
    CGPoint n=CGPointMake(p.x/bounds.size.width,p.y/bounds.size.height);
    SEL size=sel_registerName("attributesByModifyingAttributedSize:");
    SEL center=sel_registerName("attributesByModifyingNormalizedCenter:");
    SEL autoPos=sel_registerName("attributesByModifyingPositionIsSystemManaged:");
    if (WBSignature(attrs,size,"@72@0:8{SBDisplayItemAttributedSize={CGSize=dd}{CGRect={CGPoint=dd}{CGSize=dd}}q}16") &&
        WBSignature(attrs,center,"@32@0:8{CGPoint=dd}16")) {
        if (WBSignature(attrs,autoPos,"@20@0:8B16"))
            attrs=((id(*)(id,SEL,BOOL))objc_msgSend)(attrs,autoPos,NO);
        attrs=((id(*)(id,SEL,WBAttributedExtent))objc_msgSend)(attrs,size,(WBAttributedExtent){rect.size,bounds,0});
        return ((id(*)(id,SEL,CGPoint))objc_msgSend)(attrs,center,n);
    }
    // Older releases use CGSize and CGPoint. Check the actual resulting
    // geometry, since the units differ between layout attribute revisions.
    SEL pair=sel_registerName("attributesByModifyingSize:center:");
    SEL getSize=sel_registerName("sizeInBounds:"),getPos=sel_registerName("centerInBounds:");
    if (!WBSignature(attrs,pair,"@48@0:8{CGSize=dd}16{CGPoint=dd}32") ||
        !WBSignature(attrs,getSize,"{CGSize=dd}48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16") ||
        !WBSignature(attrs,getPos,"{CGPoint=dd}48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16")) return nil;
    CGSize normalized=CGSizeMake(rect.size.width/bounds.size.width,rect.size.height/bounds.size.height);
    for (int i=0;i<4;i++) {
        id candidate=((id(*)(id,SEL,CGSize,CGPoint))objc_msgSend)(attrs,pair,(i&1)?rect.size:normalized,(i&2)?p:n);
        if (!candidate) continue;
        CGSize s=((CGSize(*)(id,SEL,CGRect))objc_msgSend)(candidate,getSize,bounds);
        CGPoint q=((CGPoint(*)(id,SEL,CGRect))objc_msgSend)(candidate,getPos,bounds);
        if (fabs(s.width-rect.size.width)<1 && fabs(s.height-rect.size.height)<1 &&
            fabs(q.x-p.x)<1 && fabs(q.y-p.y)<1) return candidate;
    }
    return nil;
}
