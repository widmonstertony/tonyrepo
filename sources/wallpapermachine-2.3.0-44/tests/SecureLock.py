"""Compile the real state reader and host selection, including old or partial state."""
from pathlib import Path
import tempfile,subprocess
t=(Path(__file__).resolve().parents[1]/'tweak/WallpaperMachine.m').read_text()
reader=t[t.index('static void WMReadRemoteState(void) {'):t.index('// Read the window in screen coordinates')]
select=t[t.index('    uint32_t context=self.isLockScreen'):t.index('        [self.remoteHostLayer removeFromSuperlayer];',t.index('    uint32_t context=self.isLockScreen'))]
source=r'''
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
static NSString *kWMStatePath, *gRemoteWallpaperPath, *gActivePath=@"scene";
static uint32_t gLockContextId,gRemoteContextId;
static BOOL gProtectedLock;
static uint64_t gRemoteFramesPresented;
static CGSize gRemoteSize;
static void WMObserveRenderer(int pid) {}
''' + reader + r'''
@interface Host:NSObject
@property BOOL isLockScreen;
@end
@implementation Host
-(uint32_t)output:(BOOL)onLock {
''' + select + r'''
  return 0;
 }
 return context;
}
@end
int main(int argc,char**argv){
 @autoreleasepool {
   kWMStatePath=@(argv[1]);
   Host *lock=[Host new], *home=[Host new];
   lock.isLockScreen=YES;
   NSMutableDictionary *s=[@{@"wallpaperPath":@"scene", @"framesPresented":@8, @"sharedFrames":@4,
      @"contextId":@71,@"lockContextId":@72,@"protectedLock":@YES} mutableCopy];
   for (int cycle=0;cycle<2;cycle++) {
     if (cycle) [s removeObjectForKey:@"protectedLock"];
     assert([s writeToFile:kWMStatePath atomically:YES]);
     WMReadRemoteState();
     assert([lock output:YES]==(cycle?0:72) && [home output:NO]==71);
   }
   s[@"protectedLock"]=@YES;
   for (NSDictionary *change in @[@{@"lockContextId":@71},@{@"lockContextId":@0},
      @{@"sharedFrames":@0},@{@"stopReason":@1},@{@"wallpaperPath":@"previous"}]) {
      NSMutableDictionary *state=[s mutableCopy];
      [state addEntriesFromDictionary:change];
      assert([state writeToFile:kWMStatePath atomically:YES]);
      WMReadRemoteState();
      assert(![lock output:YES] && ![lock output:NO]);
   }
   assert([s writeToFile:kWMStatePath atomically:YES]);
   WMReadRemoteState();
   assert([lock output:YES]==72);
   kWMStatePath=[kWMStatePath stringByAppendingString:@".missing"];
   WMReadRemoteState();
   assert(![lock output:YES] && ![home output:NO]);
   puts("PASS secure lock selection, old state, missing, aliased, stopped, stale and recovered output");
 }
}
'''
with tempfile.TemporaryDirectory() as tmp:
    d=Path(tmp)
    (d/'main.m').write_text(source)
    subprocess.run(['clang','-fobjc-arc','-framework','Foundation','-framework','CoreGraphics',d/'main.m','-o',d/'check'],check=True)
    subprocess.run([d/'check',d/'state.plist'],check=True)
