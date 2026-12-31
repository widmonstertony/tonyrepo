from pathlib import Path
import subprocess,tempfile
src=Path("build/ntdll-unix/signal_arm64_ios.c").read_text()
a=src.index("static int ios_teb_zero_store(")
s=src[a:src.index("#endif",a)]
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'zero.c'
 p.write_text('''#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
'''+s+'''
int main(void) {
 unsigned char mem[0x2002],ref[0x2002];
 uintptr_t teb=(uintptr_t)&mem[1];
 memset(mem,0xa5,sizeof mem);
 memcpy(ref,mem,sizeof mem);
 assert(ios_teb_zero_store(0xf90a4e5fu,0x1498,teb));
 memset(ref+1+0x1498,0,8);
 assert(!memcmp(mem,ref,sizeof mem));
 for (unsigned w=0;w<4;++w) for (unsigned n=0;n<4096;++n) {
    unsigned width=1u<<w, off=n*width;
    uint32_t op=0x3900025fu|(w<<30)|(n<<10);
    memset(mem,0xa5,sizeof mem);memcpy(ref,mem,sizeof mem);
    assert(!ios_teb_zero_store(op^1,off,teb));
    assert(!ios_teb_zero_store(op^32,off,teb));
    assert(!ios_teb_zero_store(op^0x400000,off,teb));
    assert(!ios_teb_zero_store(op^0x4000000,off,teb));
    assert(!ios_teb_zero_store(op,off+1,teb));
    assert(!ios_teb_zero_store(op,off,0));
    assert(!memcmp(mem,ref,sizeof mem));
    int ok=off+width<=0x2000;
    assert(ios_teb_zero_store(op,off,teb)==ok);
    if(ok) memset(ref+1+off,0,width);
    assert(!memcmp(mem,ref,sizeof mem));
 }
 puts("PASS f90a4e5f at TEB+0x1498, 16384 width/offset pairs and six negative checks each");
}
''')
 subprocess.run(['cc','-fsanitize=address,undefined','-fno-sanitize-recover=all',str(p),'-o',d+'/check'],check=True)
 subprocess.run([d+'/check'],check=True)
