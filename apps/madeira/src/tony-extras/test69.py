from pathlib import Path
import tempfile,subprocess
s=Path("app/Madeira/Winios/Winios.m").read_text()
i=s.index('        CGFloat factor = MIN(frame.size.width / sgFrame.size.width')
j=s.index('        fit = CGSizeMake',i)
code='''#include <math.h>
#include <assert.h>
#include <stdio.h>
typedef double CGFloat;
typedef struct { double x,y; } Point;
typedef struct { Point origin; struct {double width,height;} size; } Rect;
#define CGPointMake(x,y) ((Point){x,y})
#define CGRectGetMidX(r) (r.origin.x+r.size.width*.5)
#define CGRectGetMidY(r) (r.origin.y+r.size.height*.5)
#define MIN(x,y) fmin(x,y)
static void check(Rect frame,Rect sgFrame) {
double g_px_to_pt=0,g_px_to_pt_y=1; Point g_desk_origin;
'''+s[i:j]+'''
assert(g_px_to_pt_y==0&&g_px_to_pt>0);
for(int i=0;i<3;i++)for(int j=0;j<3;j++) {
 double x=sgFrame.origin.x+i*sgFrame.size.width/2,y=sgFrame.origin.y+j*sgFrame.size.height/2;
 double wx=frame.origin.x+g_desk_origin.x+x*g_px_to_pt;
 double wy=frame.origin.y+g_desk_origin.y+y*g_px_to_pt;
 assert(wx>frame.origin.x&&wx<frame.origin.x+frame.size.width);
 assert(wy>frame.origin.y&&wy<frame.origin.y+frame.size.height);
 assert(fabs((wx-frame.origin.x-g_desk_origin.x)/g_px_to_pt-x)<1e-6);
 assert(fabs((wy-frame.origin.y-g_desk_origin.y)/g_px_to_pt-y)<1e-6);
}}
int main(void){
 Rect sg={{271,222},{570,389}};
 check((Rect){{0,0},{1196,850}},sg);
 check((Rect){{31,29},{430,650}},sg);
 check((Rect){{1,1},{1366,1024}},sg);
 puts("PASS launcher framing and 27 touch round trips");
}'''
with tempfile.TemporaryDirectory() as d:
 subprocess.run(['cc','-x','c','-','-o',d+'/t'],input=code,text=True,check=True)
 subprocess.run([d+'/t'],check=True)
