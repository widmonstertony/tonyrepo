"""Drive the actual SpringBoard handoff with a deterministic dispatch queue."""
from pathlib import Path
import subprocess, tempfile

src=(Path(__file__).resolve().parents[1]/'tweak/WallpaperMachine.m').read_text()
func=src[src.index('static BOOL WMNeedsOutputChange('):src.index('static void WMRefreshLockSurface(void) {')]
preamble=r'''
#import <Foundation/Foundation.h>
@interface WMLiveSurfaceView : NSObject
@property(nonatomic,strong) WMLiveSurfaceView *canvas;
@property(nonatomic) BOOL remoteHostLayer,hidden,window,player,webView,nativeAuroraView,galleryPaths;
@end
@implementation WMLiveSurfaceView
@end
static NSInteger systemMajor=16;
static BOOL tablet=NO;
#define UIUserInterfaceIdiomPad 1
@interface UIDevice : NSObject
+(instancetype)currentDevice;
-(int)userInterfaceIdiom;
@end
@implementation UIDevice
+(instancetype)currentDevice { return [UIDevice new]; }
-(int)userInterfaceIdiom { return tablet; }
@end
static BOOL wmBlank=NO,gScreenOn=YES,lockedNow=YES;
static int gRemoteContextId=1,updates=0;
static NSString *gActivePath=@"original", *gRemoteWallpaperPath=@"original";
static WMLiveSurfaceView *gLockSurface,*gHomeSurface;
static struct { BOOL enabled,showHome,showLock; } gPrefs={YES,YES,YES};
static BOOL WMIsDeviceLocked(void) { return lockedNow; }
static dispatch_block_t calls[16];
static int indexNext;
#define NOTIFY_STATUS_OK 0
#define notify_post(name) (updates++,0)
#define dispatch_after(t,q,cb) (calls[indexNext++]=[cb copy])
'''
cases=r'''
int main(void) {
 @autoreleasepool {
 gLockSurface=[WMLiveSurfaceView new]; gHomeSurface=[WMLiveSurfaceView new];
 WMCheckSurfaceOutput(YES); assert(indexNext==0);
 gHomeSurface.canvas=[WMLiveSurfaceView new];
 gLockSurface.canvas=[WMLiveSurfaceView new];
 gLockSurface.window=gLockSurface.canvas.window=gHomeSurface.canvas.window=YES;
 assert(!gHomeSurface.window);
 WMCheckSurfaceOutput(YES); assert(indexNext==0);
 gHomeSurface.remoteHostLayer=gLockSurface.remoteHostLayer=YES;
 WMCheckSurfaceOutput(YES); WMCheckSurfaceOutput(YES); assert(indexNext==1);
 calls[0](); assert(updates==1);
 WMCheckSurfaceOutput(YES); assert(indexNext==1);
 lockedNow=NO;
 WMCheckSurfaceOutput(NO); calls[1](); assert(updates==2);
 lockedNow=YES; WMCheckSurfaceOutput(YES);
 lockedNow=NO; WMCheckSurfaceOutput(NO);
 calls[2](); assert(updates==2); calls[3](); assert(updates==3);
 lockedNow=YES; WMCheckSurfaceOutput(YES);
 gScreenOn=NO; WMCheckSurfaceOutput(YES); calls[4](); assert(updates==3);
 gScreenOn=YES; gLockSurface.hidden=YES; WMCheckSurfaceOutput(YES); assert(indexNext==5);
 gLockSurface.hidden=NO; WMCheckSurfaceOutput(YES); calls[5](); assert(updates==4);
 lockedNow=NO; gHomeSurface.webView=YES; WMCheckSurfaceOutput(NO); assert(indexNext==6);
 gHomeSurface.webView=NO; gRemoteWallpaperPath=@"old"; WMCheckSurfaceOutput(NO); assert(indexNext==6);
 gRemoteWallpaperPath=gActivePath; WMCheckSurfaceOutput(NO); calls[6](); assert(updates==5);
 wmBlank=YES; WMCheckSurfaceOutput(NO); assert(indexNext==7);
 lockedNow=YES; WMCheckSurfaceOutput(YES); assert(indexNext==7);
 wmBlank=NO; WMCheckSurfaceOutput(YES); calls[7](); assert(updates==6);
 assert(WMNeedsOutputChange(YES,NO,16) && WMNeedsOutputChange(NO,NO,17));
 assert(!WMNeedsOutputChange(YES,YES,16) && WMNeedsOutputChange(NO,YES,16));
 assert(!WMNeedsOutputChange(YES,YES,17) && !WMNeedsOutputChange(NO,YES,17));
 tablet=YES;
 WMCheckSurfaceOutput(YES); assert(indexNext==8);
 lockedNow=NO; WMCheckSurfaceOutput(NO); assert(indexNext==9);
 lockedNow=YES; WMCheckSurfaceOutput(YES); calls[8](); assert(updates==6);
 lockedNow=NO; WMCheckSurfaceOutput(NO); calls[9](); assert(updates==7);
 WMCheckSurfaceOutput(NO); assert(indexNext==10);
 lockedNow=YES; WMCheckSurfaceOutput(YES); assert(indexNext==10);
 lockedNow=NO; WMCheckSurfaceOutput(NO); calls[10](); assert(updates==8);
 // Repeated resume must never request a new context for Cover Sheet.
 for (int cycle=0;cycle<100;++cycle) {
   indexNext=0;
   wmBlank=YES; WMCheckSurfaceOutput(NO);
   lockedNow=YES; WMCheckSurfaceOutput(YES);
   wmBlank=NO; WMCheckSurfaceOutput(YES);
   assert(indexNext==0);
   lockedNow=NO;
   WMCheckSurfaceOutput(NO); WMCheckSurfaceOutput(NO); assert(indexNext==1);
   calls[0](); WMCheckSurfaceOutput(NO); assert(indexNext==1 && updates==9+cycle);
 }
 systemMajor=17; indexNext=0;
 for (int cycle=0;cycle<100;++cycle) {
   lockedNow=YES; WMCheckSurfaceOutput(YES);
   lockedNow=NO; WMCheckSurfaceOutput(NO);
   assert(indexNext==0 && updates==108);
 }
 puts("PASS iPadOS 16/17, phone, active host, lock and unlock, stale callbacks, screen off, late window, Web and wrong scene");
 }
}
'''
with tempfile.TemporaryDirectory() as tmp:
    test=Path(tmp)/'test.m'
    test.write_text(preamble+func.replace('NSProcessInfo.processInfo.operatingSystemVersion.majorVersion','systemMajor')+cases)
    exe=Path(tmp)/'test'
    subprocess.run(['clang','-Wall','-Werror','-fobjc-arc','-framework','Foundation',test,'-o',exe],check=True)
    subprocess.run([exe],check=True)
