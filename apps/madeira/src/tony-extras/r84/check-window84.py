"""Run in the patched source root. Test the size calculation without UIKit."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess
s = Path('app/Madeira/Winios/Winios.m').read_text().split('static void wpScheduleResize(',1)[1]
calc = s[s.index('        CGFloat scale ='):s.index('        if (w < 320')]
program = '''
#include <math.h>
#include <assert.h>
typedef double CGFloat;
typedef int BOOL;
typedef struct { double width,height; } CGSize;
#define MIN(a,b) ((a)<(b)?(a):(b))
#define MAX(a,b) ((a)>(b)?(a):(b))
static void check(CGSize panel, CGSize frame, int baseW, int baseH) {
''' + calc + '''
    if (full) {assert(w==baseW && h==baseH);return;}
    assert(w>=320 && h>=200 && !(w%2) && !(h%2));
    assert(fabs(w/frame.width-h/frame.height)<=1/frame.width+1/frame.height+1e-6);
}
int main(void) {
    CGSize panel={1366,1024};
    check(panel,panel,1920,1440);
    check(panel,(CGSize){1208,812},1920,1440);
    check(panel,(CGSize){640,900},1920,1440);
    check(panel,(CGSize){320,200},1280,720);
    for(int i=0;i<256;i++)check(panel,(CGSize){330+i*4,280+i*2},1920,1440);
    check(panel,panel,1920,1440);
}
'''
with TemporaryDirectory() as td:
 p=Path(td)/'geometry'
 subprocess.run(['cc','-x','c','-','-lm','-o',p],input=program,text=True,check=True)
 subprocess.run([p],check=True)
 print('261 layouts passed')
