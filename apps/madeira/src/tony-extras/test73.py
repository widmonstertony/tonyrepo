from pathlib import Path
import subprocess,tempfile
s=Path("madeira-d3d12/src/pe/madeira_d3d12.c").read_text()
start=s.index('static void mad_vis_retire_ex(struct mad_device *d, obj_handle_t cb, int wait_cb) {')
end=s.index('static void mad_vis_retire(struct mad_device *d, obj_handle_t cb) {',start)
code=r"""
#include <assert.h>
#include <string.h>
#include <stdio.h>
typedef unsigned obj_handle_t;
struct mad_vis_batch {obj_handle_t cb;};
struct mad_device {int vis_lock,vis_pub_lock; struct mad_vis_batch **vis_pending;unsigned nvis_pending;};
static struct mad_vis_batch pool[260];static struct mad_vis_batch *ptr[260];
static unsigned next,target,wait;
static void EnterCriticalSection(int *p){assert(!*p);*p=1;}
static void LeaveCriticalSection(int *p){assert(*p);*p=0;}
static void mad_vis_complete(struct mad_device *d,struct mad_vis_batch *batch,int w){
 assert(d->vis_pub_lock&&!d->vis_lock);
 assert(batch->cb==++next);
 assert(w==(wait||target!=batch->cb));
 if(next==1) {
  EnterCriticalSection(&d->vis_lock);
  pool[259].cb=999;d->vis_pending[d->nvis_pending++]=pool+259;
  LeaveCriticalSection(&d->vis_lock);
 }
}
"""+s[start:end]+r"""
int main(void){
 for(unsigned n=0;n<=257;n++) for(unsigned i=0;i<=n+1;i++) for(wait=0;wait<=1;wait++){
   for(unsigned j=0;j<n;j++){pool[j].cb=j+1;ptr[j]=pool+j;}
   struct mad_device d={0,0,ptr,n}; next=0;target=i;
   mad_vis_retire_ex(&d,target,wait);
   unsigned expect=i<=n?i:0;
   assert(!d.vis_lock&&!d.vis_pub_lock&&next==expect);
   assert(d.nvis_pending==n-expect+(expect!=0));
   for(unsigned j=0;j<n-expect;j++) assert(ptr[j]->cb==expect+j+1);
   if(expect)assert(ptr[n-expect]->cb==999);
 }
 puts("PASS ordered visibility publication, empty, unknown, 1..257 batches, concurrent append, both wait modes");
}
"""
with tempfile.TemporaryDirectory() as tmp:
 subprocess.run(['cc','-O1','-fsanitize=address,undefined','-x','c','-','-o',tmp+'/test'],input=code,text=True,check=True)
 subprocess.run([tmp+'/test'],check=True)
