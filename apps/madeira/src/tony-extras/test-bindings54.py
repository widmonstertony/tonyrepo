from pathlib import Path
import subprocess,tempfile
root=Path('madeira-d3d12/src')
if not root.exists():root=Path('Madeira')/root
s=(root/'pe/madeira_d3d12.c').read_text()
def part(a,b):
 i=s.index(a)
 return s[i:s.index(b,i)]
src='''#include <assert.h>
#include <stdio.h>
#include <stdint.h>
#include "madeira_ir_abi.h"
typedef uint64_t UINT64;
typedef uint32_t UINT32;
#define WMTResourceUsageRead 1
#define WMTResourceUsageWrite 2
#define MAD_ROOT_PARAM_MAX 4
typedef int LONG;
#define InterlockedIncrement(p) (++*(p))
#define d3d12_log(...) ((void)0)
struct mad_descriptor { UINT64 texture_view_id,gpu_va,padding; };
struct mad_heap { UINT64 gpu_address,count;struct mad_descriptor *cpu; };
struct mad_device {int unused;};
struct mad_queue {struct mad_device *device;};
struct mad_bound {UINT64 h;unsigned usage;};
struct mad_rootsig { UINT32 root_flags,nparams,nranges;struct madeira_ir_root_param params[4];struct madeira_ir_root_range ranges[4];};
''' + part('struct mad_psv_use {','static int mad_psv_needs')+part('static int mad_psv_needs(const struct mad_psv_use *u,','/* winpad-psv:end */')+'''
struct mad_pso {struct mad_psv_use psv,psv_vs,psv_ps,psv_gs,psv_hs,psv_ds;};
struct mad_exec {struct mad_rootsig *rs,*crs;UINT64 root[4],croot[4];struct mad_heap *srv;struct mad_queue *q;struct mad_pso *pso,*cpso;};
static UINT64 mad_uavctr_get(UINT64 h){return h+1000;}
static int mad_bound_id(struct mad_device *d, UINT64 h, UINT32 usage, struct mad_bound *out, unsigned *n){
 if(h==~0ull)return 0;
 if(h)out[(*n)++]=(struct mad_bound){h,usage};
 return 1;
}
#define mad_bound_buf mad_bound_id
''' + part('static int mad_bound_collect(', 'static int mad_bound_walk(')+'''
int main(void){
 struct mad_descriptor de[256]={0};
 for(int i=0;i<256;i++)de[i].texture_view_id=i+1;
 struct mad_heap h={4096,256,de};
 struct mad_device d={0};struct mad_queue q={&d};
 struct mad_rootsig rs={.nparams=2,.nranges=2};
 rs.params[0].type=MADEIRA_IR_PARAM_TABLE;
 rs.params[0].num_ranges=2;
 rs.params[1].type=MADEIRA_IR_PARAM_CBV;
 rs.ranges[0]=(struct madeira_ir_root_range){.table_offset=1,.base_register=60,.num_descriptors=64,.range_type=MADEIRA_IR_RANGE_SRV};
 rs.ranges[1]=(struct madeira_ir_root_range){.table_offset=~0u,.base_register=1,.num_descriptors=64,.range_type=MADEIRA_IR_RANGE_UAV};
 struct mad_pso ps={0},cs={0};
 struct mad_exec e={&rs,&rs,{4096,300},{4096,400},&h,&q,&ps,&cs};
 struct mad_bound out[768]={0};
 unsigned n=0;
 assert(mad_bound_collect(&e,0,out,&n)&&n==129&&out[128].h==300);
 ps.psv.valid=1; ps.psv.regs[2][0]=1;
 ps.psv.regs[0][1]=1; // t64, index 1+(64-60)
 ps.psv.regs[1][0]=4; // u2, index 65+(2-1)
 de[66].gpu_va=77;
 n=0;
 assert(mad_bound_collect(&e,0,out,&n)&&n==5);
 assert(out[0].h==6&&out[0].usage==1&&out[1].h==67&&out[1].usage==3);
 assert(out[2].h==77&&out[3].h==1077&&out[3].usage==3&&out[4].h==300);
 n=0;assert(mad_bound_collect(&e,1,out,&n)&&n==131&&out[130].h==400);
 cs.psv.valid=1; cs.psv.regs[2][0]=1;
 n=0;assert(mad_bound_collect(&e,1,out,&n)&&n==1&&out[0].h==400);
 rs.ranges[0].register_space=1;
 n=0;assert(mad_bound_collect(&e,1,out,&n)&&n==65);
 rs.ranges[0].register_space=0;
 de[5].texture_view_id=~0ull;
 n=0;assert(!mad_bound_collect(&e,0,out,&n));
 de[5].texture_view_id=6;
 h.count=128;
 n=0;assert(mad_bound_collect(&e,0,out,&n)&&n==5);
 ps.psv.regs[2][0]=0;
 n=0;assert(mad_bound_collect(&e,0,out,&n)&&n==4);
 h.count=67;
 n=0;assert(mad_bound_collect(&e,0,out,&n)&&n==4);
 h.count=66;
 n=0;assert(!mad_bound_collect(&e,0,out,&n));
 h.count=128;ps.psv.valid=0;
 n=0;assert(!mad_bound_collect(&e,0,out,&n));
 h.count=256;ps.psv.valid=1;
 rs.ranges[1].num_descriptors=512;
 n=0;assert(mad_bound_collect(&e,0,out,&n)&&n==4);
 rs.ranges[1].num_descriptors=~0u;
 n=0;assert(!mad_bound_collect(&e,0,out,&n));
 rs.ranges[1].num_descriptors=64;
 ps.psv_vs.valid=1;
 ps.psv_vs.regs[0][1]=1;
 ps.psv_ps.valid=1;
 ps.psv_ps.regs[1][0]=4;
 rs.params[0].visibility=MADEIRA_IR_VIS_VERTEX;
 n=0;assert(mad_bound_collect(&e,0,out,&n)&&n==1&&out[0].h==6);
 rs.params[0].visibility=MADEIRA_IR_VIS_PIXEL;
 n=0;assert(mad_bound_collect(&e,0,out,&n)&&n==3&&out[0].h==67);
 ps.psv_ps.valid=0;
 n=0;assert(mad_bound_collect(&e,0,out,&n)&&n==4);
 rs.params[0].visibility=MADEIRA_IR_VIS_ALL;
 n=0;assert(mad_bound_collect(&e,0,out,&n)&&n==4);
 n=0;assert(mad_bound_collect(&e,1,out,&n)&&n==1&&out[0].h==400);
 ps.psv_gs.valid=1;
 rs.params[0].visibility=MADEIRA_IR_VIS_GEOMETRY;
 n=0;assert(mad_bound_collect(&e,0,out,&n)&&n==0);
 ps.psv_gs.regs[1][0]=4;
 n=0;assert(mad_bound_collect(&e,0,out,&n)&&n==3&&out[0].h==67);
 ps.psv_hs.valid=1; ps.psv_hs.regs[0][1]=1;
 rs.params[0].visibility=MADEIRA_IR_VIS_HULL;
 n=0;assert(mad_bound_collect(&e,0,out,&n)&&n==1&&out[0].h==6);
 rs.params[0].visibility=MADEIRA_IR_VIS_DOMAIN;
 n=0;assert(mad_bound_collect(&e,0,out,&n)&&n==4);
 ps.psv_ds.valid=1;
 n=0;assert(mad_bound_collect(&e,0,out,&n)&&n==0);
 n=0;assert(mad_bound_collect(&e,1,out,&n)&&n==1);
 rs.root_flags=0x400;
 n=0;assert(!mad_bound_collect(&e,0,out,&n));
 puts("PASS: descriptor tables, appended offset, t64, UAV counter, direct roots, stage masks, unknown space, invalid handles, bounds, bindless");
}
'''
with tempfile.TemporaryDirectory()as t:
 p=Path(t)/'test.c';p.write_text(src)
 subprocess.run(['cc','-std=c11','-fsanitize=address,undefined','-I',str(root),str(p),'-o',t+'/test'],check=True)
 subprocess.run([t+'/test'],check=True)
