from pathlib import Path
import subprocess,tempfile
root=Path('.') if Path('app/Madeira').is_dir() else Path('Madeira')
c=(root/'build/win32u-unix/driver_ios.c').read_text()
m=(root/'app/Madeira/Winios/Winios.m').read_text()
s=(root/'app/Madeira/ContentView.swift').read_text()
assert 'winios_drv_sky_touch(e.x, e.y, e.flags, e.data, e.sky_fx, e.sky_fy)' in m
assert 'skyContacts[key] = (id,x,y,fx,fy)' in s
assert 'winios_post_sky_touch(x, y, 2, id, fx, fy)' in s
assert c.index('ios_mpay_window(hwnd)') < c.index('if (fx >= 0 && fy >= 0)')
src='#include <assert.h>\n#include <math.h>\ntypedef long long LONGLONG;typedef int LONG;\n'+c[c.index('static unsigned int encode_touch_axis'):c.index('void winios_drv_post_mouse(int,int')]+c[c.index('static int ios_sky_axis('):c.index('static int tony_class_is(')]+'''
int main(void) {
 int widths[]={1440,900,1280,720,1152,710,1920,1080};
 for(int i=0;i<8;i++) {
  int w=widths[i];
  for(int n=0;n<w;n++){
   int f=lround((n+0.5)*16777216/w);
   int px=ios_sky_axis(f,0,w);
   assert(px==n && ios_sky_axis(f,37,37+w)==37+n);
   assert(encode_touch_axis(px,0,w)*w/65535==n);
  }
  assert(ios_sky_axis(16777216,0,w)==w-1 && ios_sky_axis(0,0,w)==0);
 }
 assert(ios_sky_axis(8388608,0,1440)==720 && ios_sky_axis(8388608,0,900)==450);
}
'''
with tempfile.TemporaryDirectory()as tmp:
 p=Path(tmp)/'coord.c'; p.write_text(src)
 subprocess.run(['cc',str(p),'-fsanitize=address,undefined','-o',tmp+'/coord'],check=True)
 subprocess.run([tmp+'/coord'],check=True)
print('PASS 8 axis sizes, offset, center, edges, Wine 16-bit roundtrip, routing and releases')
