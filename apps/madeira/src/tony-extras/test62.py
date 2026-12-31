from pathlib import Path
import subprocess,tempfile
src=Path("build/ntdll-unix/virtual_ios.c").read_text()
s=src[src.index('static int ios_x18_indexed_ldr_scratch'):src.index('/* Patch all x18 references in a PE .text section.')]
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'scratch.c'
 p.write_text('''#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#define X18_ROLE_RN 1
#define X18_ROLE_RM 2
#define X18_ROLE_RT2 3
#define X18_ROLE_RT 4
'''+s+'''
int main(void) {
 const uint32_t op=0xb87c6a4c;
 assert(ios_x18_indexed_ldr_scratch(op));
 assert(ios_insn_replace_x18(op,1,12)==0xb87c698c);
 unsigned count=0;
 for (int width=0;width<2;++width)
 for (int rd=0;rd<32;++rd)
 for (int rm=0;rm<32;++rm)
 for (int ext=0;ext<8;++ext)
 for (int scale=0;scale<2;++scale) {
    uint32_t w=0xb8600a40u | width<<30 | rm<<16 | ext<<13 | scale<<12 | rd;
    int yes = (ext==2||ext==3||ext==6||ext==7) && rd!=18 && rd!=31 && rm!=18 && rd!=rm;
    assert(!!ios_x18_indexed_ldr_scratch(w)==yes);
    if(yes) assert(ios_insn_replace_x18(w,1,rd)==((w&~0x3e0u)|(rd<<5)));
    assert(!ios_x18_indexed_ldr_scratch(w ^ (1u<<22)));
    assert(!ios_x18_indexed_ldr_scratch(w ^ (1u<<26)));
    assert(!ios_x18_indexed_ldr_scratch(w ^ (1u<<10)));
    assert(!ios_x18_indexed_ldr_scratch(w ^ (1u<<5)));
    assert(!ios_x18_indexed_ldr_scratch(w ^ (1u<<31)));
    ++count;
 }
 printf("PASS %u indexed loads and five negative classes, b87c6a4c -> b87c698c\\n",count);
}
''')
 subprocess.run(['cc','-fsanitize=undefined','-fno-sanitize-recover=all',str(p),'-o',d+'/check'],check=True)
 subprocess.run([d+'/check'],check=True)
