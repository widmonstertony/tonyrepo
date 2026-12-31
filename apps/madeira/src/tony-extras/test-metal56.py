"""Check the actual bounded signature in winemetal_unix.c against PE resources."""
import re,struct,subprocess,tempfile
from pathlib import Path
root=Path('.') if Path('dxmt').is_dir() else Path('Madeira')
source=(root/'dxmt/src/winemetal/unix/winemetal_unix.c').read_text()
start=source.index('size_t names_len = raw_len')
end=source.index('NSError *err2',start)
check=source[start:end].strip()
assert check.endswith('{')
code='''#include <string.h>
#include <stdio.h>
int main(int argc,char**argv){
unsigned char rawdata[8192];const void *raw=rawdata;
size_t raw_len=fread(rawdata,1,sizeof rawdata,stdin);
'''+check+'''return 0; }
return 1; }'''
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp)/'sig.c'
 p.write_text(code)
 subprocess.run(['cc','-D_GNU_SOURCE','-O2','-fsanitize=address,undefined',str(p),'-o',tmp+'/sig'],check=True)
 def matches(x):
  code=subprocess.run([tmp+'/sig'],input=x).returncode
  assert code in (0,1)
  return code==0
 for b in (b'',b'MTLB'+b'X'*9000,b'MTLBclear_texture_1d_uint\0'+b'x'*160,b'MTLB'+b'x'*8192+b'clear_texture_1d_uint\0clear_texture_3d_uint\0clear_buffer_uint\0'):
  assert not matches(b)
 count=0
 for dll in (root/'app/Madeira').glob('*windows/d3d*.dll'):
  data=dll.read_bytes()
  for m in re.finditer(b'MTLB',data):
   i=m.start()
   if len(data)-i<24:continue
   size=struct.unpack_from('<Q',data,i+16)[0]
   if size>len(data)-i:continue
   frag=data[i:i+size]
   if matches(frag):
    assert b'clear_texture_1d_uint' in frag and 'd3d' in dll.name
    assert not matches(frag.replace(b'clear_texture_1d_uint',b'x'*21))
    count+=1
 if (root/'app/Madeira/i386-windows/d3d11.dll').exists():assert count>=2
 print('PASS signature guard, negative controls, PE libraries:',count)
