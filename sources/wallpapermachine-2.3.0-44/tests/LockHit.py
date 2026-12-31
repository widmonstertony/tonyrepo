"""Run the shipping lock-background filter against UIKit-shaped stand-ins."""
from pathlib import Path
import subprocess, tempfile
src=Path(__file__).resolve().parents[1]/'tweak/WallpaperMachine.m'
text=src.read_text()
f=text[text.rindex('static BOOL WMBackgroundHit('):text.index('static BOOL WMTouchPoint(')]
code=r"""
#import <Foundation/Foundation.h>
@interface UIView:NSObject
@property(nonatomic) UIView *superview;
@property(nonatomic) UIView *window;
-(BOOL)isDescendantOfView:(UIView *)ancestor;
@end
@implementation UIView
-(BOOL)isDescendantOfView:(UIView *)ancestor {
 for(UIView *v=self; v; v=v.superview) if(v==ancestor)return YES;
 return NO;
}
@end
#define VIEW(name,base) @interface name:base @end @implementation name @end
VIEW(UIControl,UIView)
VIEW(UITextView,UIView)
VIEW(UIInputView,UIView)
VIEW(WKWebView,UIView)
VIEW(UIScrollView,UIView)
VIEW(UICollectionViewCell,UIView)
VIEW(UITableViewCell,UIView)
VIEW(NCNotificationListCollectionView,UIScrollView)
VIEW(NCNotificationListCell,UICollectionViewCell)
VIEW(NCNotificationRequestView,UIView)
VIEW(CSQuickActionView,UIView)
VIEW(CSMainPageView,UIView)
VIEW(CSCoverSheetView,UIView)
VIEW(SBUIPasscodeLockView,UIView)
VIEW(SBIconView,UIView)
VIEW(SBWidgetView,UIView)
VIEW(SBKeyboardView,UIView)
@interface WMLiveSurfaceView:UIView
@property UIView *canvas;
@property BOOL isLockScreen;
@end
@implementation WMLiveSurfaceView @end
static UIView *attach(Class c,UIView *p){
 UIView *v=[c new];v.superview=p;v.window=p.window;return v;
}
"""+f+r"""
int main(void) {
 @autoreleasepool {
 UIView *w=[UIView new],*canvas=[CSCoverSheetView new];canvas.window=w;
 WMLiveSurfaceView *s=[WMLiveSurfaceView new];s.canvas=canvas;s.isLockScreen=YES;
 UIView *page=attach(CSMainPageView.class,canvas);
 UIView *list=attach(NCNotificationListCollectionView.class,page);
 assert(WMBackgroundHit(list,s));
 assert(WMBackgroundHit(page,s));
 assert(WMBackgroundHit(attach(UIView.class,list),s));
 assert(!WMBackgroundHit(nil,s));
 assert(!WMBackgroundHit(attach(UIView.class,w),s));
 UIView *elsewhere=[UIView new];elsewhere.window=w;
 assert(!WMBackgroundHit(elsewhere,s));
 for(Class c in @[NCNotificationListCell.class,NCNotificationRequestView.class,
   CSQuickActionView.class,SBUIPasscodeLockView.class,SBIconView.class,
   SBWidgetView.class,SBKeyboardView.class,UIInputView.class,UITextView.class,
   WKWebView.class,UIControl.class,UITableViewCell.class]){
   UIView *hit=attach(c,list);
   assert(!WMBackgroundHit(hit,s));
   assert(!WMBackgroundHit(attach(UIView.class,hit),s));
 }
 s.isLockScreen=NO;
 assert(!WMBackgroundHit(list,s));
 assert(!WMBackgroundHit(attach(SBIconView.class,page),s));
 puts("PASS empty Cover Sheet, inactive window, notification cards, controls, widgets, passcode, keyboard and icons");
 }
}
"""
with tempfile.TemporaryDirectory() as tmp:
 test=Path(tmp)/'test.m'
 test.write_text(code)
 exe=Path(tmp)/'test'
 subprocess.run(['clang','-Wall','-Werror','-fobjc-arc','-framework','Foundation',test,'-o',exe],check=True)
 subprocess.run([exe],check=True)
