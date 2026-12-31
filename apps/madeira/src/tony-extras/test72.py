from pathlib import Path
import tempfile,subprocess
s=Path("app/Madeira/Winios/Winios.m").read_text()
start=s.index("        CGFloat fitK = MIN(bounds.size.width / c.size.width")
end=s.index("        if (!sgMatte)",start)
src="""
#include <math.h>
#include <assert.h>
#include <stdio.h>
typedef double CGFloat;
typedef struct { struct {double x,y;} origin; struct {double width,height;} size; } Rect;
#define CGRectMake(x,y,w,h) ((Rect){{x,y},{w,h}})
#define MIN(x,y) fmin(x,y)
static void test(Rect bounds, Rect c) {
 Rect view;
"""+s[start:end]+"""
 assert(view.origin.x>=-1e-8 && view.origin.y>=-1e-8);
 assert(view.size.width<=bounds.size.width+1e-8&&view.size.height<=bounds.size.height+1e-8);
 assert(fabs(view.origin.x)<1e-8||fabs(view.origin.y)<1e-8);
 double k=c.size.width/view.size.width;
 for(int i=0;i<5;i++)for(int j=0;j<5;j++){
  double u=i*.2499,v=j*.2499;
  double x=view.origin.x+view.size.width*u,y=view.origin.y+view.size.height*v;
  assert(fabs((x-view.origin.x)*k-u*c.size.width)<1e-7);
  assert(fabs((y-view.origin.y)*k-v*c.size.height)<1e-7);
 }
}
int main(void) {
 Rect client=CGRectMake(3,29,1280,720);
 test(CGRectMake(0,0,1196,850),client);
 test(CGRectMake(0,0,844,390),client);
 test(CGRectMake(0,0,390,844),client);
 test(CGRectMake(0,0,1280,720),client);
 puts("PASS fitted 16:9 Metal client and 100 input points");
}
"""
with tempfile.TemporaryDirectory() as d:
 subprocess.run(['cc','-x','c','-','-o',d+'/test'],input=src,text=True,check=True)
 subprocess.run([d+'/test'],check=True)
