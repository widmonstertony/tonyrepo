from pathlib import Path
import tempfile,subprocess
p=Path("build/ntdll-unix/virtual_ios.c")
if not p.exists(): p=Path("Madeira")/p
s=p.read_text()
a=s.index('    const char *fresh_setting =')
b=s.index('    if (fresh_child)',a)
assert 'if (!fresh_child && tag && off ==' in s[b:] and 'while (!fresh_child && off ==' in s[b:]
src='''#include <assert.h>
#include <stdlib.h>
#include <string.h>
static int choose(int ios_pool_child_boot, int bump_ok, int ios_pool_free_count) {
'''+s[a:b]+'''
return fresh_child;
}
int main(void) {
const char *cases[] = {NULL,"0","1","11","yes",""};
for(int i=0; i<6; ++i) {
 if(cases[i]) setenv("MADEIRA_CHILD_NTDLL_FRESH", cases[i], 1);
 else unsetenv("MADEIRA_CHILD_NTDLL_FRESH");
 for (int m=0; m<8; ++m)
  assert(choose(m&1, m&2, m&4)==(i==2 && m==7));
}
}
'''
with tempfile.TemporaryDirectory() as tmp:
 exe=Path(tmp)/'check'
 subprocess.run(['cc','-Wall','-Werror','-x','c','-','-o',str(exe)],input=src,text=True,check=True)
 subprocess.run([str(exe)],check=True)
print('PASS 48 child-boot, free-space and option combinations')
