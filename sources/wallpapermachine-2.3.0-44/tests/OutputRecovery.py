"""Exercise SpringBoard's periodic recovery with a replaced, non-nil host."""
from pathlib import Path
import subprocess, tempfile
text = (Path(__file__).resolve().parents[1]/'tweak/WallpaperMachine.m').read_text()
start = text.index('    WMLiveSurfaceView *active = locked && gPrefs.showLock',text.index('static void WMReconcilePlayback(void) {'))
end = text.index('    if (!gLockContextId) WMCheckSurfaceOutput',start)
src = r'''
#import <Foundation/Foundation.h>
static uint32_t gLockContextId, gRemoteContextId;
static int gLastDaemonPaused=1, wmLimit=15, probes, gRemoteFramesPresented;
static BOOL gScreenOn=YES,wmBlank;
static struct { BOOL enabled,showLock; } gPrefs={YES,YES};
typedef double CFTimeInterval;
static double now=10;
static double CACurrentMediaTime(void){return now;}
static void WMReadRemoteState(void){++probes;}
@interface WMLiveSurfaceView : NSObject
@property(nonatomic, strong) WMLiveSurfaceView *canvas,*remoteHostLayer;
@property(nonatomic) BOOL isLockScreen,hidden,player,webView,galleryPaths,nativeAuroraView,window;
@property(nonatomic) uint32_t contextId, updates;
@end
@implementation WMLiveSurfaceView
- (void)attachRemoteContextIfMatching {
 self.updates++;
 self.remoteHostLayer=[WMLiveSurfaceView new];
 self.remoteHostLayer.contextId=self.isLockScreen?gLockContextId:gRemoteContextId;
}
@end
static WMLiveSurfaceView *gHomeSurface,*gLockSurface;
static void poll(BOOL locked) {
''' + text[start:end] + r'''
}
int main(void) {
 @autoreleasepool {
 gHomeSurface=[WMLiveSurfaceView new];gLockSurface=[WMLiveSurfaceView new];
 gLockSurface.isLockScreen=YES;
 gLockSurface.canvas=[WMLiveSurfaceView new];gLockSurface.canvas.window=YES;
 gRemoteContextId=11;gLockContextId=12;
 poll(YES); assert(!gLockSurface.updates);
 gRemoteFramesPresented=3;
 poll(YES); assert(gLockSurface.updates==1 && gHomeSurface.updates==1);
 assert(gLastDaemonPaused==-1 && !wmLimit);
 gRemoteContextId=21;gLockContextId=22;
 poll(NO); assert(probes==2);
 now+=3;poll(NO);assert(gHomeSurface.remoteHostLayer.contextId==21 && gLockSurface.remoteHostLayer.contextId==22);
 now+=3;poll(YES);assert(gLockSurface.updates==2);
 gRemoteContextId=31;gLockContextId=32;
 now+=3;wmBlank=YES;poll(NO);wmBlank=NO;gLockSurface.webView=YES;poll(YES);
 assert(gLockSurface.updates==2 && probes==4);
 gLockSurface.webView=NO;poll(YES);assert(gLockSurface.remoteHostLayer.contextId==32 && gHomeSurface.remoteHostLayer.contextId==31);
 puts("PASS no first frame, stale home and lock hosts, blank and web screens, probe interval");
 }
}
'''
with tempfile.TemporaryDirectory() as d:
    test = Path(d)/'test.m'
    test.write_text(src)
    exe = Path(d)/'test'
    subprocess.run(['clang','-fobjc-arc','-Wall','-Werror','-framework','Foundation',test,'-o',exe],check=True)
    subprocess.run([exe],check=True)
