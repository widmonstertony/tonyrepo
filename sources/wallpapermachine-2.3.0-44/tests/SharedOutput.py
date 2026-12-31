"""Exercise the actual phone and tablet output pool on a Mac GPU, without touching SpringBoard."""
from pathlib import Path
import subprocess,tempfile
text=(Path(__file__).resolve().parents[1]/'daemon/WMTransitionLayer.inc').read_text()
impl=text[:text.index('- (void)cacheTexture:(id<MTLTexture>)t {')]
source=r'''
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreVideo/CoreVideo.h>
''' + impl + r'''
- (void)cacheTexture:(id<MTLTexture>)t { abort(); }
@end

int main(void) {
 @autoreleasepool {
  id<MTLDevice> gpu=MTLCreateSystemDefaultDevice();
  if (!gpu) { puts("no GPU"); return 2; }
  id<MTLCommandQueue> queue=[gpu newCommandQueue];
  WMTransitionLayer *out=[WMTransitionLayer layer];
  out.device=gpu;
  out.pixelFormat=MTLPixelFormatBGRA8Unorm;
  assert(!out.wmUsesSharedOutput);
  out.homeOutput=[CALayer layer];
  out.lockOutput=[CALayer layer];
  assert(out.wmUsesSharedOutput);
  __block unsigned checks=0;
  out.pressureCheck=^(WMTransitionLayer *layer) {
    assert([NSThread isMainThread] && layer.sharedFrames>0);
    assert(layer.homeOutput.contents==layer.lockOutput.contents);
    ++checks;
  };
  for(int f=0;f<96;++f) @autoreleasepool {
    CGSize sizes[]={CGSizeMake(2732,2048),CGSizeMake(2048,2732),CGSizeMake(1125,2436),CGSizeMake(2436,1125)};
    CGSize size=sizes[(f/12)%4];
    out.drawableSize=size;
    // Trigger one check and one recovery, leaving enough time before
    // recovery to exercise the throttle independently of GPU speed.
    if(f==0) out.averageGPUms=200;
    if(f==1) {
      assert(checks==1);
      out.averageGPUms=1;
      [NSThread sleepForTimeInterval:0.56];
    }
    id<MTLCommandBuffer> cmd=[queue commandBuffer];
    id<MTLTexture> t=[out wmAcquireOutput:cmd];
    assert(t && t.width==size.width && t.height==size.height);
    assert((__bridge id)t.iosurface!=out.homeOutput.contents);
    MTLRenderPassDescriptor *desc=[MTLRenderPassDescriptor renderPassDescriptor];
    desc.colorAttachments[0].texture=t;
    desc.colorAttachments[0].loadAction=MTLLoadActionClear;
    desc.colorAttachments[0].storeAction=MTLStoreActionStore;
    desc.colorAttachments[0].clearColor=MTLClearColorMake(f/255.,(f%2),0.,1.);
    [[cmd renderCommandEncoderWithDescriptor:desc] endEncoding];
    if ((f%12)==1) [out observePoint:CGPointMake(.5,.5) lock:(f/12)%2];
    [cmd commit];
    [cmd waitUntilCompleted];
    assert(cmd.status==MTLCommandBufferStatusCompleted);
    for(int k=0;k<100 && out.sharedFrames<=f;++k)
      [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.001]];
    assert(out.sharedFrames==f+1 && !out.sharedDrops);
    if(f==1) assert(checks==2);
    assert(out.homeOutput.contents && out.homeOutput.contents==out.lockOutput.contents);
    IOSurfaceRef surface=(__bridge IOSurfaceRef)out.lockOutput.contents;
    assert(surface==t.iosurface);
    if ((f%12)==10) {
        NSArray *metrics=out.responseMetrics[(f/12)%2?@"lock":@"home"];
        assert([metrics[1] intValue]==8 && [metrics[2] intValue]==1024);
    }
    assert(IOSurfaceGetWidth(surface)==size.width && IOSurfaceGetHeight(surface)==size.height);
    assert(IOSurfaceLock(surface,kIOSurfaceLockReadOnly,NULL)==0);
    uint8_t *p=IOSurfaceGetBaseAddress(surface);
    assert(p[2]==f && p[3]==255);
    IOSurfaceUnlock(surface,kIOSurfaceLockReadOnly,NULL);
  }
  printf("PASS 96 GPU frames, two hosts, resize, actual BGRA values, %lu slots\n",(unsigned long)out.slots.count);
 }
}
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'test.m'
    p.write_text(source)
    exe=Path(d)/'test'
    subprocess.run(['clang','-fobjc-arc','-framework','Foundation','-framework','QuartzCore','-framework','Metal','-framework','IOSurface',str(p),'-o',str(exe)],check=True)
    subprocess.run([exe],check=True)
