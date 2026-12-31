"""Verify swapping both endpoints keeps the same rendered surface and scene."""
from pathlib import Path
import subprocess,tempfile
src=(Path(__file__).resolve().parents[1]/'daemon/wallpapermachined.m').read_text()
f=src[src.index('- (BOOL)reconnectOutputs {'):src.index('- (void)targetScreenSize:(CGSize *)outSize scale:(CGFloat *)outScale {')]
source=r'''
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
static int count,invalidated,published,secure;
static dispatch_block_t retire;
#define dispatch_after(t,q,b) (retire=[b copy])
@interface CAContext:NSObject
@property uint32_t contextId;
@property (nonatomic,strong) CALayer *layer;
@end
@implementation CAContext
+(CAContext *)remoteContextWithOptions:(id)options {
 if ([options[@"Secure"] boolValue]) secure++;
 CAContext *a=[CAContext new];a.contextId=++count;return a;
}
-(void)invalidate{invalidated++;}
@end
static NSString *const kCAContextSecure=@"Secure";
'''+src[src.index('static CAContext *WMLockContext'):src.index('#import "WMTransitionLayer.inc"')]+r'''
@interface WMTransitionLayer:CALayer
@property (nonatomic,strong) id currentSurface;
@property (nonatomic,strong) CALayer *homeOutput,*lockOutput;
@property BOOL wmUsesSharedOutput;
@end
@implementation WMTransitionLayer
@end
@interface Controller:NSObject
@property (nonatomic,strong) CAContext *remoteContext,*lockContext;
@property (nonatomic,strong) WMTransitionLayer *metalLayer;
@property (nonatomic,copy) NSString *activePath;
@property unsigned displayRebinds;
@end
@implementation Controller
-(void)writeStateContextId:(uint32_t)ctx width:(uint32_t)w height:(uint32_t)h scale:(CGFloat)scale path:(NSString *)path {
 assert(ctx==self.remoteContext.contextId && ctx!=self.lockContext.contextId && w==1366 && h==1024 && scale==2);
 published++;
}
'''+f.replace('CAContext','WMTestContext')+r'''
@end
int main(){
 @autoreleasepool {
  Controller *c=[Controller new];
  c.remoteContext=[CAContext remoteContextWithOptions:nil];
  c.lockContext=[CAContext remoteContextWithOptions:nil];
  WMTransitionLayer *l=[WMTransitionLayer layer]; c.metalLayer=l;
  l.wmUsesSharedOutput=YES; l.bounds=CGRectMake(0,0,1366,1024);l.contentsScale=2;
  assert(![c reconnectOutputs] && !invalidated && !published);
  CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
  CGContextRef ctx=CGBitmapContextCreate(NULL,4,4,8,16,cs,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  l.currentSurface=CFBridgingRelease(CGBitmapContextCreateImage(ctx));CGContextRelease(ctx);CGColorSpaceRelease(cs);
  assert([c reconnectOutputs] && secure==1 && c.displayRebinds==1 && published==1 && !invalidated);
  assert(l==c.metalLayer && c.remoteContext.contextId==3 && c.lockContext.contextId==4);
  assert(l.homeOutput!=l.lockOutput && l.homeOutput.contents==l.currentSurface && l.lockOutput.contents==l.currentSurface);
  retire();assert(invalidated==2);
  puts("PASS simultaneous display reconnection with live frame and delayed retirement");
 }
}
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'test.m';p.write_text(source.replace('CAContext','WMTestContext'))
    exe=Path(d)/'test'
    subprocess.run(['clang','-fobjc-arc','-framework','Foundation','-framework','QuartzCore','-framework','CoreGraphics',p,'-o',exe],check=True)
    subprocess.run([exe],check=True)
