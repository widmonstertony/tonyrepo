from pathlib import Path
import tempfile, subprocess
s=Path('Madeira/madeira-d3d12/src/pe/madeira_d3d12.c').read_text()
def chunk(x,y):return s[s.index(x):s.index(y,s.index(x))]
src='''#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "winemetal.h"
typedef int LONG;
typedef unsigned UINT;
typedef uint8_t UINT8;
typedef uint64_t UINT64;
''' +chunk('#define MAD_EB_BYTES','static int g_eb_on')+chunk('static size_t mad_eb_size','/* Send what is queued')+'''
static int runs;
static struct mad_eb old, fast;
static void mad_eb_flush(struct mad_eb *b,int why) {
 if (!b->head) return;
 if (b==&old) {
    assert(b->used==fast.used && b->enc==fast.enc && b->kind==fast.kind);
    struct wmtcmd_base *p=b->head,*q=fast.head;
    while(p) {
       assert(q && q->type==p->type);
       struct wmtcmd_render_useresource *x=(void*)p,*y=(void*)q;
       assert(x->resource==y->resource && x->usage==y->usage);
       if (b->kind==MAD_EB_RENDER) assert(x->stages==y->stages);
       p=p->next.ptr; q=q->next.ptr; ++runs;
    }
    assert(!q);
 }
 b->head=b->tail=NULL; b->used=0;b->enc=0;b->calls++;b->why[why]++;
}
''' + chunk('static int mad_eb_push(', 'static void mad_es_rce(')+'''
int main(void) {
 assert(!mad_eb_resource(NULL,3,0,7,1,1));
 assert(!mad_eb_resource(&fast,0,0,7,1,1));
 for(unsigned i=0;i<1000000;i++) {
    unsigned enc=1+(i/6137)%5, kind=(i/10007)%2, u=1+2*(i%2), stage=(i%7)+1;
    if (kind==MAD_EB_RENDER) {
        old.dd.enc=fast.dd.enc=enc;
        struct wmtcmd_render_useresource r={.type=WMTRenderCommandUseResource,.resource=i+1,.usage=u,.stages=stage};
        old.dd.enc=0;
        assert(mad_eb_push(&old,enc,kind,(void *)&r));
    } else {
        struct wmtcmd_compute_useresource c={.type=WMTComputeCommandUseResource,.resource=i+1,.usage=u};
        assert(mad_eb_push(&old,enc,kind,(void *)&c));
    }
    assert(mad_eb_resource(&fast,enc,kind,i+1,u,stage));
    assert(old.dd.enc==fast.dd.enc && old.used==fast.used);
 }
 mad_eb_flush(&old,EBF_END);mad_eb_flush(&fast,EBF_END);
 assert(runs==1000000 && !memcmp(old.why,fast.why,sizeof fast.why) && old.chains==fast.chains);
 printf("verified %d resources in %d batches\\n",runs,fast.calls);
}
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'test.c';p.write_text(src)
 exe=Path(d)/'test'
 subprocess.run(['clang','-O2','-std=gnu11','-IMadeira/dxmt/src/winemetal',str(p),'-o',str(exe)],check=True)
 subprocess.run([exe],check=True)
