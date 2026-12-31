from pathlib import Path
import tempfile,subprocess
s=Path("build/ntdll-unix/virtual_ios.c").read_text()
a=s.index('static int ios_wow_seventh_candidate(')
b=s.index('static void ios_wow_band(',a)
c=s.index('if (ios_wow_seventh_candidate(')
d=s.index('for (cand = (ios_layerkit_hi',c)
assert 'VM_FLAGS_FIXED' in s[c:d] and 'OVERWRITE' not in s[c:d]
src='''#include <assert.h>
#include <stdint.h>
#include <stdio.h>
'''+s[a:b]+'''
int main(void){
const uint64_t g=1ULL<<30,hi=0xaf8000000ULL;
assert(ios_wow_seventh_candidate(7,hi,63*g,8*g));
assert(!ios_wow_seventh_candidate(6,hi,63*g,8*g));
assert(!ios_wow_seventh_candidate(7,hi,63*g,20*g));
assert(ios_wow_seventh_candidate(7,hi,63*g,19*g));
assert(!ios_wow_seventh_candidate(7,hi,512*g,8*g));
assert(!ios_wow_seventh_candidate(7,44*g,63*g,8*g));
assert(!ios_wow_seventh_candidate(7,40*g,63*g,8*g));
assert(!ios_wow_seventh_candidate(7,hi,40*g,8*g));
assert(!ios_wow_seventh_candidate(7,hi,63*g,0));
puts("PASS FEX arena / slot seven, M2 and 8 boundary cases");
}
'''
with tempfile.TemporaryDirectory() as d:
 subprocess.run(['cc','-Wall','-Werror','-x','c','-','-o',d+'/t'],input=src,text=True,check=True)
 subprocess.run([d+'/t'],check=True)
