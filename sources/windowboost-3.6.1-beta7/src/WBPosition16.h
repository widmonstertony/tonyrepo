// iPadOS 16.1 centers even a single window before committing the stage.
// Keep its normal bounds constraints and leave groups to the system.
static void (*WBHorizontal16)(id,SEL,id,CGRect);
static void (*WBVertical16)(id,SEL,id,id,CGRect);
static void (*WBBounds16)(id,SEL,id,CGRect);
static void (*WBSnap16)(id,SEL,id,id);

static BOOL WBFreePosition16(id model) {
    if (!WBState.enabled || !WBState.free_resize_grid || !model) return NO;
    id items=WBGetObject(model,"items");
    return [items respondsToSelector:@selector(count)] && [items count]==1;
}
static void WBHorizontalPosition16(id ctrl,SEL cmd,id model,CGRect stage) {
    if (!WBFreePosition16(model)) WBHorizontal16(ctrl,cmd,model,stage);
}
static void WBVerticalPosition16(id ctrl,SEL cmd,id model,id columns,CGRect stage) {
    if (!WBFreePosition16(model)) WBVertical16(ctrl,cmd,model,columns,stage);
}
static void WBSnapPosition16(id ctrl,SEL cmd,id model,id drag) {
    if (!WBFreePosition16(model)) WBSnap16(ctrl,cmd,model,drag);
}
static id WBOnlyItem16(id model) {
    id items=WBGetObject(model,"items");
    if (![items respondsToSelector:@selector(count)] || [items count]!=1) return nil;
    return [items isKindOfClass:NSArray.class]?[items firstObject]:WBGetObject(items,"anyObject");
}
static CGPoint WBPoint16(id model,id item) {
    return ((CGPoint(*)(id,SEL,id))objc_msgSend)(model,sel_registerName("centerForItem:"),item);
}
static CGSize WBExtent16(id model,id item) {
    return ((CGSize(*)(id,SEL,id))objc_msgSend)(model,sel_registerName("sizeForItem:"),item);
}
static void WBBoundsPosition16(id ctrl,SEL cmd,id model,CGRect stage) {
    id item=WBFreePosition16(model)?WBOnlyItem16(model):nil;
    if (item) {
        CGPoint pt=WBPoint16(model,item);
        CGSize size=WBExtent16(model,item);
        if (size.height>=220 && pt.y-size.height/2>=CGRectGetMinY(stage) &&
            pt.y+size.height/2<=CGRectGetMaxY(stage)) return;
    }
    WBBounds16(ctrl,cmd,model,stage);
}
// 16.1 can also re-center inside its column optimizer. Carry the window's
// requested height coordinate through the final layout, using the new size.
static id WBKeepStageY16(id model,id result,CGRect screen,CGFloat dock) {
    if (!WBBounds16 || !WBFreePosition16(model) || !result || CGRectIsEmpty(screen)) return result;
    id item=WBOnlyItem16(model);
    if (!item || ![item isEqual:WBOnlyItem16(result)]) return result;
    CGPoint from=WBPoint16(model,item),to=WBPoint16(result,item);
    CGSize size=WBExtent16(result,item);
    CGFloat y=WBStageCenterY(from.y,size.height,CGRectGetMinY(screen)+24,
        CGRectGetMaxY(screen)-MAX(0,dock)-24,to.y);
    if (!isfinite(y) || !isfinite(to.y) || fabs(y-to.y)<.5) return result;
    NSDictionary *centers=WBGetObject(result,"centersForItems");
    if (![centers isKindOfClass:NSDictionary.class] || ![centers[item] isKindOfClass:NSValue.class] ||
        strcmp([centers[item] objCType],@encode(CGPoint))) return result;
    SEL change=sel_registerName("modelByModifyingModelWithBlock:");
    NSMutableDictionary *updated=[centers mutableCopy];
    updated[item]=[NSValue valueWithCGPoint:CGPointMake(to.x,y)];
    void (^edit)(id)=^(id next) {
        ((void(*)(id,SEL,id))objc_msgSend)(next,sel_registerName("setCentersForItems:"),updated);
        CGRect box=((CGRect(*)(id,SEL))objc_msgSend)(next,sel_registerName("boundingBox"));
        if (!CGRectIsEmpty(box)) {
            box.origin.y=y-size.height*.5;
            ((void(*)(id,SEL,CGRect))objc_msgSend)(next,sel_registerName("setBoundingBox:"),box);
        }
    };
    return ((id(*)(id,SEL,id))objc_msgSend)(result,change,edit) ?: result;
}
static void WBInstallPosition16(void) {
    Class cls=objc_getClass("SBChamoisOverlappingController");
    if (!cls || !orig_autoLayout) return;
    SEL x=sel_registerName("_horizontallyCenterModel:stageArea:");
    SEL y=sel_registerName("_verticallyCenterModel:withColumns:stageArea:");
    SEL snap=sel_registerName("_snapPositionToNearestEdgesIfNecessary:draggingItem:");
    if (!WBClassOwnsSelector(cls,x) || !WBClassOwnsSelector(cls,y)) return;
    Method mx=class_getInstanceMethod(cls,x),my=class_getInstanceMethod(cls,y);
    if (!mx || !my || strcmp(method_getTypeEncoding(mx),"v56@0:8@16{CGRect={CGPoint=dd}{CGSize=dd}}24") ||
        strcmp(method_getTypeEncoding(my),"v64@0:8@16@24{CGRect={CGPoint=dd}{CGSize=dd}}32")) return;
    WBHorizontal16=(__typeof__(WBHorizontal16))method_setImplementation(mx,(IMP)WBHorizontalPosition16);
    WBVertical16=(__typeof__(WBVertical16))method_setImplementation(my,(IMP)WBVerticalPosition16);
    SEL constraint=sel_registerName("_constrainModelVertically:toStageArea:");
    Method bound=class_getInstanceMethod(cls,constraint);
    Class model=objc_getClass("SBChamoisOverlappingModel");
    const char *names[]={"centerForItem:","sizeForItem:","modelByModifyingModelWithBlock:","setCentersForItems:","boundingBox","setBoundingBox:"};
    const char *types[]={"{CGPoint=dd}24@0:8@16","{CGSize=dd}24@0:8@16","@24@0:8@?16","v24@0:8@16","{CGRect={CGPoint=dd}{CGSize=dd}}16@0:8","v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"};
    BOOL valid=model!=Nil;
    for (int i=0;i<6 && valid;i++) {
        Method check=class_getInstanceMethod(model,sel_registerName(names[i]));
        valid=check && !strcmp(method_getTypeEncoding(check),types[i]);
    }
    if (valid && bound && WBClassOwnsSelector(cls,constraint) &&
        !strcmp(method_getTypeEncoding(bound),"v56@0:8@16{CGRect={CGPoint=dd}{CGSize=dd}}24"))
        WBBounds16=(__typeof__(WBBounds16))method_setImplementation(bound,(IMP)WBBoundsPosition16);
    Method m=class_getInstanceMethod(cls,snap);
    if (m && WBClassOwnsSelector(cls,snap) && !strcmp(method_getTypeEncoding(m),"v32@0:8@16@24"))
        WBSnap16=(__typeof__(WBSnap16))method_setImplementation(m,(IMP)WBSnapPosition16);
}
