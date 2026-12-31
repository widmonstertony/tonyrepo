from pathlib import Path
import subprocess, tempfile
s=Path("Madeira/wine/dlls/ntdll/unix/system.c").read_text()
b=s[s.index("    case SystemInterruptInformation: /* 23 */"):s.index("    case SystemTimeAdjustmentInformation:",s.index("    case SystemInterruptInformation: /* 23 */"))]
c='''#include <stdlib.h>
#include <stdio.h>
#include <assert.h>
#include <string.h>
#define SystemInterruptInformation 23
#define STATUS_ACCESS_VIOLATION 1
#define STATUS_INFO_LENGTH_MISMATCH 2
typedef struct {unsigned fields[6];} SYSTEM_INTERRUPT_INFORMATION;
static void get_random(void *dest, unsigned n){memset(dest, 0x55, n);}
static unsigned len;
static int query(unsigned cpu_count, unsigned madeira_peb_cpu_count, void *info, unsigned size) {
 int ret=0;
 switch(23) {
'''+b+'''
 }
 return ret;
}
int main(int argc,char **argv) {
 unsigned host=8,cap=atoi(argv[1]),expected=atoi(argv[2])*24;
 unsigned char out[193]={0};
 assert(query(host,cap,out,expected-1)==2 && len==expected && out[0]==0);
 assert(query(host,cap,NULL,expected)==1);
 assert(!query(host,cap,out,expected) && out[expected-1]==0x55 && out[expected]==0);
 return 0;
}'''
with tempfile.TemporaryDirectory() as t:
 f=Path(t)/'query.c'
 f.write_text(c)
 exe=Path(t)/'query'
 subprocess.run(['clang','-D__APPLE__=1','-o',exe,f],check=True)
 for cap,mode,cnt in [(3,None,3),(3,'0',8),(3,'1',3),(0,None,8),(8,None,8),(1,None,1),(6,None,6)]:
  subprocess.run([exe,str(cap),str(cnt)],env={} if mode is None else {'MADEIRA_CPU_COUNT_RANDOM':mode},check=True)
 print("7 CPU-count cases passed")
