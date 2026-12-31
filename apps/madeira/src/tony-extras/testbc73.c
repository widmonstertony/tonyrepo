#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <assert.h>
#define WINE_UNUSED
#define BCDEC_IMPLEMENTATION
#include "bcdec.h"
extern void mad_bcn_decode_image(const uint8_t*,size_t,uint8_t*,size_t,uint32_t,uint32_t,int);
extern uint32_t mad_bcn_texel_size(int);
typedef void (*decode)(const void*,void*,int);
int main(void) {
 decode ref[]={0,bcdec_bc1,bcdec_bc2,bcdec_bc3,bcdec_bc4,bcdec_bc5,0,bcdec_bc7};
 unsigned r=7613;
 for(int k=1;k<=7;k++) if(ref[k]){
  int peak=0,large=0,seen=0,delta=0;
  int bytes=(k==1||k==4)?8:16, bpp=mad_bcn_texel_size(k);
  for(int it=0;it<1024;it++){
   uint64_t src[96],expected[8]; unsigned char got[12*48];
   for(unsigned i=0;i<sizeof src;i++) ((uint8_t*)src)[i]=(r=r*1664525+1013904223)>>24;
   memset(got,0xa6,sizeof got);
   int w=1+it%12,h=1+(it/12)%12;
   mad_bcn_decode_image((const uint8_t*)src,256,got,48,w,h,k);
   for(int y=0;y<12;y++)for(int x=0;x<48;x++){
    if(y>=h||x>=w*bpp){assert(got[48*y+x]==0xa6);continue;}
    int col=x/bpp;
    ref[k]((uint8_t*)src+(y/4)*256+bytes*(col/4),expected,bpp*4);
    int e=abs((int)got[y*48+x]-((unsigned char*)expected)[y%4*bpp*4+x%(4*bpp)]);
    if(k==7 && !((uint8_t*)src)[(y/4)*256+bytes*(col/4)]) { assert(e==0||(x%4==3 && e==255));continue; }
    assert(e<=(k==7?0:1));
    if(e>peak)peak=e;
    large+=e>2;delta+=e!=0;seen++;
   }
  }
  printf("BC%d channels %d delta %d peak %d >2 %d\n",k,seen,delta,peak,large);
 }
}
