from pathlib import Path
import tempfile, subprocess
f=Path('madeira-d3d12/src/pe/madeira_d3d12.c')
s=(f if f.exists() else Path('Madeira')/f).read_text()
def part(x,y):
 a=s.index(x)
 return s[a:s.index(y,a)]
src='''#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <assert.h>
typedef uint32_t UINT32;
typedef uint64_t UINT64;
typedef size_t SIZE_T;
typedef struct {const void *pShaderBytecode;SIZE_T BytecodeLength;} D3D12_SHADER_BYTECODE;
enum {MADEIRA_IR_RANGE_SRV,MADEIRA_IR_RANGE_UAV,MADEIRA_IR_RANGE_CBV};
'''+part('struct mad_psv_use {','static int mad_psv_needs')+part('static UINT32 rs_rd','static void rs_wr')+part('static const unsigned char *mad_dxbc_part','/* The visibility the shader needs')+part('/* winpad-psv:begin */','/* winpad-psv:end */')+'''
int main(int argc, char **argv){
 if (argc==6) {
   unsigned char data[65536]; FILE *f=fopen(argv[1],"rb");assert(f);
   size_t n=fread(data,1,sizeof data,f);assert(feof(f));fclose(f);
   struct mad_psv_use parsed={0};D3D12_SHADER_BYTECODE bc={data,n};
   parsed.valid=mad_psv_stage(&parsed,&bc,atoi(argv[2]));assert(parsed.valid);
   for (int k=0;k<3;k++) for(int reg=0;reg<256;reg++){
     int want=reg<16 && (atoi(argv[3+k]) & (1<<reg));
     assert(mad_psv_needs(&parsed,k,0,reg)==want);
   }
   return 0;
 }

 UINT32 b[45]={0};
 memcpy(b,"DXBC",4); b[7]=2;b[8]=40;b[9]=72;
 memcpy(b+10,"DXIL",4);b[11]=24;b[12]=1<<16;memcpy(b+14,"DXIL",4);
 memcpy(b+18,"PSV0",4);b[19]=100;b[20]=24;b[27]=4;b[28]=16;
 UINT32 rows[]={3,0,62,66,9,0,255,255,2,0,0,1,4,2,76,77};
 memcpy(b+29,rows,sizeof rows);
 D3D12_SHADER_BYTECODE bc={b,sizeof b};
 struct mad_psv_use u={0};
 assert(mad_psv_needs(&u,2,0,55));
 assert(mad_psv_stage(&u,&bc,1));
 b[12]=0;b[31]=80;b[32]=81;
 u.valid=mad_psv_stage(&u,&bc,0);assert(u.valid);
 for(int j=0;j<256;j++){
   assert(mad_psv_needs(&u,0,0,j)==((j>=62&&j<=66)||j==80||j==81));
   assert(mad_psv_needs(&u,1,0,j)==(j==255));
   assert(mad_psv_needs(&u,2,0,j)==(j<2));
   assert(mad_psv_needs(&u,0,2,j));
 }
 assert(mad_psv_needs(&u,0,0,256));assert(mad_psv_needs(&u,3,0,45));
 assert(!mad_psv_stage(&u,&bc,5));b[12]=5<<16;assert(mad_psv_stage(&u,&bc,5));
 for(int i=0;i<sizeof b;i++){bc.BytecodeLength=i;assert(!mad_psv_stage(&u,&bc,5));}
 bc.BytecodeLength=sizeof b;
 UINT32 invalid[][2]={{29,0},{29,10},{32,~0u},{32,79},{32,256},{28,15},{28,~0u},{27,~0u},{20,~0u},{19,12},{9,~0u},{7,65},{0,0}};
 for(int j=0;j<sizeof invalid/sizeof invalid[0];j++){
  UINT32 *p=b+invalid[j][0], old=*p; *p=invalid[j][1];assert(!mad_psv_stage(&u,&bc,5)); *p=old;
 }
 b[27]=1;b[28]=24;
 for(int j=1;j<=9;j++){
  b[29]=j;memset(&u,0,sizeof u);u.valid=mad_psv_stage(&u,&bc,5);assert(u.valid);
  for(int k=0;k<3;k++) assert(mad_psv_needs(&u,k,0,80)==(j>1&&k==(j==2?2:j<=5?0:1)));
 }
 puts("PSV ok: graphics union, compute, 9 resource kinds, 256 registers, 180 truncated inputs, 13 invalid fields, both strides");
}
'''
with tempfile.TemporaryDirectory() as t:
 p=Path(t)/'psv.c';p.write_text(src)
 subprocess.run(['cc','-std=c11','-O2','-fsanitize=address,undefined',str(p),'-o',t+'/test'],check=True)
 subprocess.run([t+'/test'],check=True)

 # HLSL fixture masks in SRV, UAV and CBV order.
 cases={'canary_ps':(0,0,1),'canary_vs':(0,0,0),'canary_layout_vs':(0,0,0),'canary_layout_ps':(0,0,3),
 'tex_vs':(0,0,0),'tex_ps':(1,0,1),'texcube_ps':(1,0,0),'texcube_vs':(0,0,1),'cube_vs':(0,0,1),'cube_ps':(0,0,0),
 'vfetch_vs_fetch':(3,0,1),'vfetch_vs_inst':(0,0,1),'vfetch_vs_stream':(0,0,1),'vfetch_ps':(0,0,0),
 'vfetch_cs':(3,1,1),'vfetch_cs_root':(1,2,1),'vfetch_cs_write':(0,1,0)}
 fixtures=(f if f.exists() else Path("Madeira")/f).parents[2]/"shaders"
 for key,masks in cases.items():
  stage=5 if '_cs' in key else 1 if '_vs' in key else 0
  subprocess.run([t+'/test',str(fixtures/(key+'.dxil')),str(stage),*map(str,masks)],check=True)
 print(len(cases),'compiled DXIL fixtures OK')
