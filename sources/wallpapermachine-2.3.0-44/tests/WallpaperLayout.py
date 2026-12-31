"""Exercise native layout under Core Animation, without opening a window."""
from pathlib import Path
import subprocess, tempfile
s=(Path(__file__).resolve().parents[1]/'tweak/WallpaperMachine.m').read_text()
layout=s[s.index('- (void)layoutSubviews {'):s.index('\n}',s.index('- (void)layoutSubviews {'))+2]
src=r'''
#import <QuartzCore/QuartzCore.h>
#import <Foundation/Foundation.h>
#import <assert.h>
@interface Box : NSObject
@property CGRect frame,bounds;
@property CALayer *layer;
@property Box *superview,*scrollView;
@property NSInteger contentInset;
- (void)layoutSubviews;
@end
@implementation Box
- (void)layoutSubviews {}
@end
#define UIEdgeInsetsZero 0
@interface View:Box
@property Box *webView,*nativeAuroraView,*posterImageView;
@property CALayer *playerLayer;
@end
@implementation View
-(void)layoutRemoteHostLayer {}
'''+layout+r'''
@end
int main() {@autoreleasepool {
    View *v=[View new]; Box *b=[Box new]; b.layer=CALayer.layer;
    v.nativeAuroraView=b;v.playerLayer=CALayer.layer;
    CAGradientLayer *g=CAGradientLayer.layer;CAEmitterLayer *e=CAEmitterLayer.layer;
    CAShapeLayer *r=CAShapeLayer.layer;CGRect initial=CGRectMake(5,6,87,87);
    r.frame=initial;
    [b.layer addSublayer:g];[b.layer addSublayer:e];[b.layer addSublayer:r];
    for(int i=0;i<12;i++) {
        v.bounds=b.bounds=(i/3)%2 ? CGRectMake(0,0,2732,2048) : CGRectMake(0,0,1125,2436);
        [v layoutSubviews];
        assert(CGRectEqualToRect(g.frame,v.bounds) && CGRectEqualToRect(v.playerLayer.frame,v.bounds));
        assert(CGRectEqualToRect(r.frame,initial) && CGSizeEqualToSize(e.emitterSize,v.bounds.size));
        assert(e.emitterPosition.x==CGRectGetMidX(v.bounds) && e.emitterPosition.y==CGRectGetMidY(v.bounds));
    }
    puts("PASS Aurora gradient and emitter, touch ring geometry, native video relayout");
}}
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'layout.m'
    p.write_text(src)
    subprocess.run(['clang','-fobjc-arc','-framework','Foundation','-framework','QuartzCore','-framework','CoreGraphics',p,'-o',p.with_suffix('')],check=True)
    subprocess.run([p.with_suffix('')],check=True)
