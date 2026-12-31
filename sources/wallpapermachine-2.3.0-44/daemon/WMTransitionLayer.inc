#import <IOSurface/IOSurfaceRef.h>

@interface WMOutputSlot : NSObject
@property(nonatomic,strong) id surface;
@property(nonatomic,strong) id<MTLTexture> texture;
@property(atomic,weak) NSObject *lease;
@end
@implementation WMOutputSlot
@end
// Save only a frame produced by our own Metal renderer, never screen pixels.
// All GPU readback and image compression are asynchronous. One cache entry
// covers the next lock/home handoff and subsequent cold starts.
// Measure only the wallpaper's own output, before SpringBoard compositing.
// A fixed sample grid lives for at most one gesture. The persistent counters
// contain no pixels, coordinates or gesture history.
typedef struct {
    int cx, cy, radius;
    NSUInteger width, height;
    unsigned pending, channel;
    uint8_t baseline[32*32];
} WMProbe;
@interface WMTransitionLayer : CAMetalLayer {
    WMProbe _probe;
    CFTimeInterval _nextPressureCheck;
    unsigned _samples[2], _peak[2], _checks[2];
}
@property(nonatomic,strong) CALayer *homeOutput, *lockOutput;
@property(nonatomic,strong) NSMutableArray *slots;
@property(nonatomic,strong) id currentSurface;
@property(atomic) uint64_t sharedFrames, sharedDrops;
- (BOOL)wmUsesSharedOutput;
- (id<MTLTexture>)wmAcquireOutput:(id<MTLCommandBuffer>)command;
- (void)cacheTexture:(id<MTLTexture>)t;
@property(atomic) BOOL wmDisplayAsleep, wmPaceOutput;
@property(atomic) double lastGPUms, averageGPUms;
@property(nonatomic,copy) void (^pressureCheck)(WMTransitionLayer *);
@property(atomic) uint64_t gpuFailures;
@property(atomic,copy) NSString *pendingPath;
@property(atomic) NSUInteger generation;
- (void)prepareFrame:(NSString *)path;
- (void)observePoint:(CGPoint)point lock:(BOOL)lock;
- (NSDictionary *)responseMetrics;
@end
@implementation WMTransitionLayer
- (NSDictionary *)responseMetrics {
    return @{@"home":@[@(_checks[0]),@(_samples[0]),@(_peak[0])],
             @"lock":@[@(_checks[1]),@(_samples[1]),@(_peak[1])]};
}
- (void)measureSurface:(id)surface initial:(BOOL)initial {
    WMProbe *q=&_probe;
    if (!q->pending || !surface) return;
    IOSurfaceRef raw=(__bridge IOSurfaceRef)surface;
    if (q->width!=IOSurfaceGetWidth(raw) || q->height!=IOSurfaceGetHeight(raw) ||
        IOSurfaceGetBytesPerElement(raw)!=4 ||
        IOSurfaceLock(raw,kIOSurfaceLockReadOnly,NULL)!=0) {
        memset(q,0,sizeof(*q)); return;
    }
    const uint8_t *p=IOSurfaceGetBaseAddress(raw);
    size_t stride=IOSurfaceGetBytesPerRow(raw);
    unsigned changed=0;
    if (p) for (int j=0;j<32;j++) {
        int y=MIN((int)q->height-1,MAX(0,q->cy+(2*j-31)*q->radius/32));
        for (int i=0;i<32;i++) {
            int x=MIN((int)q->width-1,MAX(0,q->cx+(2*i-31)*q->radius/32));
            int v=p[stride*y+4*x+1];
            if (initial) q->baseline[j*32+i]=v;
            else changed+=abs(v-(int)q->baseline[j*32+i])>28;
        }
    }
    IOSurfaceUnlock(raw,kIOSurfaceLockReadOnly,NULL);
    if (initial) return;
    unsigned k=q->channel;
    _peak[k]=MAX(_peak[k],changed);
    _samples[k]++;
    if (!--q->pending) memset(q,0,sizeof(*q));
}
- (void)observePoint:(CGPoint)point lock:(BOOL)lock {
    id surface=self.currentSurface;
    if (!surface || self.wmDisplayAsleep) return;
    IOSurfaceRef raw=(__bridge IOSurfaceRef)surface;
    int w=(int)IOSurfaceGetWidth(raw),h=(int)IOSurfaceGetHeight(raw);
    unsigned k=lock?1:0;
    _probe=(WMProbe){.cx=point.x*w,.cy=point.y*h,.width=w,.height=h,
                     .radius=w/9,.channel=k,.pending=8};
    _samples[k]=_peak[k]=0; _checks[k]++;
    [self measureSurface:surface initial:YES];
}
- (void)setFramebufferOnly:(BOOL)value {
    (void)value;
    [super setFramebufferOnly:NO];
}
- (void)prepareFrame:(NSString *)path {
    self.generation++;
    self.pendingPath=path;
}
// The iPadOS 16 compositor can keep either hosted CAMetalLayer on a
// stale drawable. Render once into a private, GPU-backed surface and
// commit it to both ordinary layer trees in one transaction. Neither
// host ever has to take ownership from the other.
- (BOOL)wmUsesSharedOutput { return self.homeOutput!=nil; }
- (id<MTLTexture>)wmAcquireOutput:(id<MTLCommandBuffer>)command {
    CGSize size=self.drawableSize;
    NSUInteger w=size.width,h=size.height;
    if (!w || !h || w*h>9000000) return nil;
    // Only the render thread edits this pool. A lease lives until the
    // command and pending main-queue transaction both release it, even
    // for commands abandoned before commit.
    if (!self.slots) self.slots=[NSMutableArray array];
    WMOutputSlot *slot=nil;
    for (WMOutputSlot *entry in self.slots) {
        if (entry.lease || (entry.surface && IOSurfaceIsInUse((__bridge IOSurfaceRef)entry.surface))) continue;
        @synchronized(self) { if (entry.surface==self.currentSurface) continue; }
        slot=entry;
        break;
    }
    if (!slot) {
        if (self.slots.count>=4) { self.sharedDrops++; return nil; }
        slot=[WMOutputSlot new];
        [self.slots addObject:slot];
    }
    if (slot.texture.width!=w || slot.texture.height!=h) {
        NSDictionary *props=@{(__bridge NSString *)kIOSurfaceWidth:@(w),
            (__bridge NSString *)kIOSurfaceHeight:@(h),
            (__bridge NSString *)kIOSurfaceBytesPerElement:@4,
            (__bridge NSString *)kIOSurfaceBytesPerRow:@((w*4+255)&~(NSUInteger)255),
            (__bridge NSString *)kIOSurfacePixelFormat:@(kCVPixelFormatType_32BGRA)};
        IOSurfaceRef raw=IOSurfaceCreate((__bridge CFDictionaryRef)props);
        if (!raw) { self.sharedDrops++; return nil; }
        slot.surface=CFBridgingRelease(raw);
        MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:self.pixelFormat width:w height:h mipmapped:NO];
        desc.usage=MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsagePixelFormatView;
        desc.storageMode=MTLStorageModeShared;
        slot.texture=[self.device newTextureWithDescriptor:desc iosurface:raw plane:0];
        if (!slot.texture) { self.sharedDrops++; return nil; }
    }
    NSObject *lease=[NSObject new];
    slot.lease=lease;
    __weak WMTransitionLayer *weak=self;
    [command addCompletedHandler:^(id<MTLCommandBuffer> result) {
        if (result.status!=MTLCommandBufferStatusCompleted) { weak.gpuFailures++; return; }
        double ms=1000*(result.GPUEndTime-result.GPUStartTime);
        weak.lastGPUms=ms;
        if (ms>0) {
            double avg=weak.averageGPUms;
            ms=MIN(ms,250.0);
            // Adapt in a handful of frames under overload. Keep normal
            // weather and animation variation smoothed as before.
            double weight = avg>85 || ms>100 ? 0.30 : 0.125;
            weak.averageGPUms=avg>0 ? avg+weight*(ms-avg) : ms;
        }
        dispatch_async(dispatch_get_main_queue(),^{
            WMTransitionLayer *owner=weak;
            if (!owner || owner.wmDisplayAsleep || slot.lease!=lease || !CGSizeEqualToSize(owner.drawableSize,size)) return;
            @synchronized(owner) { owner.currentSurface=slot.surface; }
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            owner.homeOutput.contents=slot.surface;
            owner.lockOutput.contents=slot.surface;
            [CATransaction commit];
            [CATransaction flush];
            ++owner.sharedFrames;
            // Already on the main queue. No new timer, polling or disk I/O.
            if (owner.pressureCheck && (owner.averageGPUms>75 || owner->_nextPressureCheck>0)) {
                CFTimeInterval now=CACurrentMediaTime();
                if (now>=owner->_nextPressureCheck) {
                    owner->_nextPressureCheck=owner.averageGPUms>75 ? now+0.55 : 0;
                    owner.pressureCheck(owner);
                }
            }
            if (owner->_probe.pending) [owner measureSurface:slot.surface initial:NO];
            if (owner.pendingPath.length) [owner cacheTexture:slot.texture];
        });
    }];
    return slot.texture;
}
- (id<CAMetalDrawable>)nextDrawable {
    id<CAMetalDrawable> draw=[super nextDrawable];
    if (!draw || !self.pendingPath.length) return draw;
    __weak WMTransitionLayer *weak=self;
    id<MTLTexture> t=draw.texture;
    [draw addPresentedHandler:^(id<MTLDrawable> presented){
        (void)presented;
        [weak cacheTexture:t];
    }];
    return draw;
}
- (void)cacheTexture:(id<MTLTexture>)t {
    NSString *path=self.pendingPath;
    if (!path.length || self.wmDisplayAsleep) return;
    self.pendingPath=nil;
    NSUInteger ticket=self.generation;
    __weak WMTransitionLayer *weak=self;
    @autoreleasepool {
            NSUInteger w=t.width,h=t.height,row=(w*4+255)&~(NSUInteger)255;
            if (!w || !h || w>4096 || h>4096 || w*h>9000000 || t.framebufferOnly ||
                (t.pixelFormat!=MTLPixelFormatBGRA8Unorm && t.pixelFormat!=MTLPixelFormatBGRA8Unorm_sRGB)) return;
            id<MTLBuffer> bytes=[t.device newBufferWithLength:row*h options:MTLResourceStorageModeShared];
            id<MTLCommandQueue> queue=[t.device newCommandQueue];
            id<MTLCommandBuffer> cmd=[queue commandBuffer];
            if (!bytes || !cmd) return;
            id<MTLBlitCommandEncoder> blit=[cmd blitCommandEncoder];
            if (!blit) return;
            [blit copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                       sourceSize:MTLSizeMake(w,h,1) toBuffer:bytes destinationOffset:0
                         destinationBytesPerRow:row destinationBytesPerImage:row*h];
            [blit endEncoding];
            IOSurfaceRef pinned=t.iosurface;
            if (pinned) { CFRetain(pinned); IOSurfaceIncrementUseCount(pinned); }
            [cmd addCompletedHandler:^(id<MTLCommandBuffer> cb){
                if (pinned) { IOSurfaceDecrementUseCount(pinned); CFRelease(pinned); }
                if (cb.status!=MTLCommandBufferStatusCompleted) return;
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
                    @autoreleasepool {
                        if (!weak || weak.generation!=ticket) return;
                        CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
                        CGDataProviderRef dp=CGDataProviderCreateWithData(NULL,bytes.contents,row*h,NULL);
                        CGImageRef image=CGImageCreate(w,h,8,32,row,cs,kCGBitmapByteOrder32Little|kCGImageAlphaNoneSkipFirst,dp,NULL,false,kCGRenderingIntentDefault);
                        CGDataProviderRelease(dp);
                        CGColorSpaceRelease(cs);
                        if (!image) return;
                        NSData *jpeg=UIImageJPEGRepresentation([UIImage imageWithCGImage:image],0.94);
                        CGImageRelease(image);
                        if (!jpeg.length || !weak || weak.generation!=ticket) return;
                        NSDictionary *frame=@{@"path":path,@"jpeg":jpeg,@"width":@(w),@"height":@(h)};
                        NSData *encoded=[NSPropertyListSerialization dataWithPropertyList:frame format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
                        NSString *file=[kWMLibraryDir stringByAppendingPathComponent:@"_scene_frame.plist"];
                        if ([encoded writeToFile:file atomically:YES]) notify_post("com.tony.wallpapermachine/frame.ready");
                    }
                });
            }];
            [cmd commit];
    }
}
@end
