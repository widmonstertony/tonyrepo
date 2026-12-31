from pathlib import Path
import tempfile,subprocess
s=Path("build/ntdll-unix/signal_arm64_ios.c").read_text()
a=s.index("/* 4. Emulate stores to JIT-pool RX")
b=s.index("if (!handled",a)
gate=s[b:s.index("{",b)].strip()
assert 'if (!is_exec_fault && ((rx && ios_jit_rx_in_pool' in s
assert 'if (!is_exec_fault && rx && rw && ios_jit_rx_in_pool' in s
src='''#include <stdint.h>
#include <assert.h>
#include <stdio.h>
#define EXC_BAD_ACCESS 1
#define __darwin_arm_thread_state64_get_pc(x) (x)
struct msg {int exception;};
static int emulates(int handled,struct msg*req,uintptr_t state,uintptr_t fault_addr){
'''+gate+''' return 1;
return 0;}
int main(void){
 struct msg m={1};
 uintptr_t pc=0x2ddb24cb4ULL;
 uint64_t code=0xf00000a8f81f0ffeULL;
 if(emulates(0,&m,pc,pc)) code=0x2e3df6e48ULL;
 assert(code==0xf00000a8f81f0ffeULL);
 for(int e=1;e<=6;e++)for(int h=0;h<2;h++)for(int d=-3;d<=3;d++) {
 m.exception=e;
 assert(emulates(h,&m,pc,pc+d*4)==(e==1&&!h&&d!=0));
 }
 puts("PASS Mach fault dispatch 84 cases and WOW entry fetch, signal gates present");
}'''
with tempfile.TemporaryDirectory()as d:
 subprocess.run(['cc','-Wall','-Werror','-x','c','-','-o',d+'/t'],input=src,text=True,check=True)
 subprocess.run([d+'/t'],check=True)
