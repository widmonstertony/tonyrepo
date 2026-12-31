#include "src/WBTiles.h"
#include <assert.h>
#include <stdio.h>
int main(void){
    int n=0;
    WBBox left,right;
    for(int w=504;w<=1640;w+=8)for(int x=-32;x<=w+52;x+=3){
        assert(WBSplitFrames((WBBox){19,36,w,836},x,&left,&right));
        assert(left.w>=244 && right.w>=244 && left.w+16+right.w==w);
        assert(left.x==19 && left.x+left.w+16==right.x && right.x+right.w==19+w);
        assert(left.h==right.h && right.y==left.y);
        for(int i=0;i<2;i++){
            WBBox b=i?left:right;
            double k=WBLayoutScale(b.w,b.h,1);
            assert(k>=1 && k*b.h<=2400.01 && k*b.w<=2400.01);
            assert(WBLayoutScale(b.w,b.h,0)==1);
            ++n;
        }
    }
    assert(!WBSplitFrames((WBBox){0,0,503,600},123,&left,&right));
    assert(!WBSplitFrames((WBBox){0,0,800,600},NAN,&left,&right));
    assert(WBLayoutScale(421,488,1)*421>=767.99);
    assert(WBLayoutScale(768,610,1)==1);
    for(int i=244;i<=1070;i++) {
        double k=WBSplitScale(i,836,1024,true);
        assert(k>=1 && round(836*k)<=2400 && round(i*k)<=2400);
        if (i>=512) assert(round(836*k)==1254);
        if (i>=268) assert(round(i*k)>=768);
        assert(WBSplitScale(i,836,1024,false)==1);
    }
    assert(WBSplitScale(440,836,NAN,true)==1);
    printf("PASS %d divider, scale and bounds checks\n",n);
}
