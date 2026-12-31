from pathlib import Path
import subprocess,tempfile
p=Path('wine/dlls/ntdll/sync.c')
if not p.exists():p=Path('Madeira')/p
s=p.read_text()
src='''#include <assert.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <pthread.h>
#include <stdio.h>
#define __arm64ec__ 1
typedef int32_t LONG;
typedef uint32_t ULONG;
typedef uintptr_t ULONG_PTR;
typedef struct {void *p;LONG LockCount;} RTL_CRITICAL_SECTION;
#define InterlockedExchange(a,b) __atomic_exchange_n(a,b,__ATOMIC_SEQ_CST)
#define InterlockedCompareExchange(a,b,c) __sync_val_compare_and_swap(a,c,b)
#define InterlockedIncrement(a) __sync_add_and_fetch(a,1)
#define InterlockedDecrement(a) __sync_sub_and_fetch(a,1)
#define YieldProcessor() ((void)0)
'''+s[s.index('#ifdef __arm64ec__',s.index('/* winpad-packed:begin')):s.index('/* winpad-packed:end')]+'''
static unsigned char bytes[64] __attribute__((aligned(16)));
static void *run(void *q){
 for(int i=0;i<20000;i++)winpad_cs_add(q,1);
 return 0;
}
int main(){
 for (unsigned n=0;n<8;n++){
  memset(bytes,0x55,sizeof(bytes)); LONG v=-1;
  memcpy(bytes+n+8,&v,4);
  RTL_CRITICAL_SECTION *q=(void *)(bytes+n);
  assert(winpad_cs_try(q)==-1 && winpad_cs_try(q)==0);
  assert(winpad_cs_add(q,1)==1 && winpad_cs_add(q,-1)==0);
  pthread_t th[4];
  for(int i=0;i<4;i++)assert(!pthread_create(th+i,0,run,q));
  for(int i=0;i<4;i++)pthread_join(th[i],0);
  assert(winpad_cs_try(q)==80000);
  assert(bytes[n+7]==0x55&&bytes[n+12]==0x55);
 }
 puts("PASS critical section packed and aligned counts, 640000 concurrent increments");
}'''
with tempfile.TemporaryDirectory() as d:
 f=Path(d)/'c.c';f.write_text(src)
 subprocess.run(['cc','-O2','-fsanitize=address,undefined','-pthread',str(f),'-o',d+'/t'],check=True)
 subprocess.run([d+'/t'],check=True)
