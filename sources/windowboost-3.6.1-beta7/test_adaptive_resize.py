"""Compile the actual SpringBoard callbacks against a small macOS window fixture."""
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

src = Path(__file__).resolve().parent / "src"
logic=(src/'WindowBoost.m').read_text()
body=logic[logic.index('static WBConfig WBState;'):logic.index('static BOOL WBLiquidGlassControlsEnabled')]
prefix='''
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import "WBGeometry.h"
#import "WindowBoostPolicy.h"
@interface UIScreen : NSObject
+ (instancetype)mainScreen;
- (CGFloat)scale;
- (CGRect)bounds;
@end
@implementation UIScreen
+ (instancetype)mainScreen { static UIScreen *s; if (!s) s=[self new];return s; }
- (CGFloat)scale {return 2;}
- (CGRect)bounds {return CGRectMake(0,0,1366,1024);}
@end
@interface Window : NSObject
@property(nonatomic,copy) NSString *bundleIdentifier;
@property(nonatomic) CGRect frame;
@property(nonatomic) long long interfaceOrientation, deviceOrientation;
- (id)application;
- (id)handleForItem:(id)item;
@end
@implementation Window
- (id)application{return self;}
- (id)handleForItem:(id)item{return item;}
@end
'''
test='''
static unsigned scheduled;
static void schedule(WBWindowHistory *h) { assert(WBPendingHost(h)); scheduled++; }
static BOOL fixed(id app,SEL cmd){return NO;}
static BOOL supported(id app,SEL cmd){return YES;}
static BOOL mixed(id app,SEL cmd,NSUInteger style,id display){return NO;}
static void modify(id h,SEL cmd,id s,id c,id e){}
static id restrictions(id o,SEL cmd,id item){return [NSObject new];}
int main(void) {
 @autoreleasepool {
  WBState.enabled=YES;WBState.free_resize_grid=YES;WBAdaptiveResize=YES;
  orig_sceneResize=fixed;orig_viewResize=fixed;orig_mixed=mixed;orig_modify=modify;
  orig_layoutRestriction=restrictions; WBHandleForItem=@selector(handleForItem:);
  Window *a=[Window new], *b=[Window new], *c=[Window new], *s=[Window new];
  a.bundleIdentifier=@"org.example.reader";
  b.bundleIdentifier=@"org.example.player";
  c.bundleIdentifier=a.bundleIdentifier;
  s.bundleIdentifier=@"com.apple.springboard";
  for(Window *w in @[a,b,c]) {
   assert(hook_sceneResize(w,NULL) && hook_viewResize(w,NULL) && hook_mixed(w,NULL,1,nil));
   w.deviceOrientation=3; w.interfaceOrientation=1;
   w.frame=CGRectMake(5,10,800,w==a?330:w==b?370:410);
   hook_modify(w,NULL,w,nil,nil);
   assert(w.frame.size.height==800 && w.frame.origin.x==5 && w.frame.origin.y==10);
  }
  for(int i=0;i<3000;i++) {
   Window *w=@[a,b,c][i%3];
   id r=hook_layoutRestriction(w,NULL,w);
   WBWindowHistory *memory=objc_getAssociatedObject(r,kWBHistory);
   assert(memory && memory->committed.width==330+40*(i%3));
   assert(memory->committed.height==800);
  }
  b.interfaceOrientation=3;b.deviceOrientation=3;b.frame=CGRectMake(0,0,450,900);
  hook_modify(b,NULL,b,nil,nil);
  assert(b.frame.size.width==450 && b.frame.size.height==900);
  assert(!hook_sceneResize(s,NULL) && !hook_viewResize(s,NULL) && !hook_mixed(s,NULL,1,nil));
  Window *system=[Window new];
  for (NSString *bid in @[@"com.apple.Preferences", @"com.apple.DocumentsApp",
         @"com.apple.mobilesafari", @"com.apple.mobiletimer", @"com.apple.mobileslideshow"]) {
   system.bundleIdentifier=bid;
   assert(hook_sceneResize(system,NULL) && hook_viewResize(system,NULL));
   assert(hook_mixed(system,NULL,1,nil) && !WBAdaptive(system,NO));
   system.interfaceOrientation=3;system.deviceOrientation=3;
   WBHistoryForHandle(system)->window=(WBSize){1199,651};
   system.frame=CGRectMake(10,20,768,1024);
   hook_modify(system,NULL,system,nil,nil);
   assert(CGRectEqualToRect(system.frame,CGRectMake(10,20,651,1199)));
   system.frame=CGRectMake(1,2,550,800);
   hook_modify(system,NULL,system,nil,nil);
   assert(CGRectEqualToRect(system.frame,CGRectMake(1,2,550,800)));
   WBAdaptiveResize=NO;assert(!hook_sceneResize(system,NULL));WBAdaptiveResize=YES;
  }
  for (NSString *bid in @[@"com.apple.springboard",@"com.apple.Preferences.XPC",
         @"com.apple.mobiletimer.WorldClockWidget",@"com.apple.InputUI",
         @"com.apple.SafariViewService",@"com.apple.AuthKitUIService",@""]) {
   system.bundleIdentifier=bid;
   assert(!hook_sceneResize(system,NULL) && !hook_viewResize(system,NULL));
   assert(!hook_mixed(system,NULL,1,nil));
  }
  assert(WBAdaptive(a,NO));
  WBRefreshHost=schedule;
  WBHistoryForHandle(b)->window=(WBSize){848,687.5};
  b.frame=CGRectMake(2,4,768,1024);
  hook_modify(b,NULL,b,nil,nil);
  assert(b.frame.size.width==687.5 && b.frame.size.height==848);
  assert(b.frame.origin.x==2 && b.frame.origin.y==4);
  WBWindowHistory *h=WBHistoryForHandle(b);
  assert(scheduled==1 && WBPendingHost(h) && !WBPendingHost(WBHistoryForHandle(a)));
  h->window.width++;
  assert(!WBPendingHost(h));
  h->window.width--;
  WBAdaptiveResize=NO;
  assert(!WBPendingHost(h));
  assert(!hook_sceneResize(a,NULL) && !hook_viewResize(b,NULL));
  WBAdaptiveResize=YES;WBState.free_resize_grid=NO;
  assert(!hook_sceneResize(a,NULL));
  WBState.free_resize_grid=YES;WBState.enabled=NO;
  assert(!hook_mixed(a,NULL,1,nil));
  orig_sceneResize=supported;
  assert(hook_sceneResize(a,NULL));
  WBHistoryGeneration++;
  assert(!WBPendingHost(h));
  assert(WBHistoryForHandle(a)->committed.width==0);
  puts("PASS: 2 originally fixed third-party apps, 3 separate windows, 3000 lookups, mixed and unchanged orientation, feature controls, standalone Apple apps, keyboard and service exclusion.");
 }
}
'''
with TemporaryDirectory(prefix="windowboost-tests-") as work:
    fixture = Path(work) / "adaptive_test.m"
    exe = Path(work) / "adaptive_test"
    fixture.write_text(prefix + body + test)
    subprocess.run([
        "xcrun", "--sdk", "macosx", "clang", "-fobjc-arc", "-I", src,
        "-framework", "Foundation", "-framework", "CoreGraphics",
        "-fsanitize=address,undefined", "-Wall", "-Werror", fixture, "-o", exe,
    ], check=True)
    subprocess.run([exe], check=True)
