#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <assert.h>
#define WINE_UNUSED
#define BCDEC_IMPLEMENTATION
#include "bcdec.h"
extern void mad_bcn_decode_image(const uint8_t*,size_t,uint8_t*,size_t,uint32_t,uint32_t,int);
extern uint32_t mad_bcn_texel_size(int);
int main(void){
 unsigned seed=439, mismatch=0, tested=0;
 for(int sig=0;sig<2;sig++)for(unsigned k=0;k<1024;k++){
 uint64_t src[64];uint16_t dst[12*9*4],ref[48]; unsigned w=1+(k%9),h=1+((k/9)%9);
 for(unsigned i=0;i<sizeof src;i++) ((uint8_t*)src)[i]=(seed=seed*1664525+1013904223)>>24;
 memset(dst,0x67,sizeof dst);
 assert(mad_bcn_texel_size(sig?16:6)==8);
 mad_bcn_decode_image((const uint8_t*)src,128,(uint8_t*)dst,96,w,h,sig?16:6);
 for(unsigned y=0;y<9;y++)for(unsigned x=0;x<12;x++){
 uint16_t* p=dst+4*(y*12+x);
 if(x>=w||y>=h){for(int j=0;j<4;j++)assert(p[j]==0x6767);continue;}
 bcdec_bc6h_half(src+16*(y/4)+2*(x/4),ref,12,sig);
 assert(p[3]==0x3c00); tested++;
 if(memcmp(p,ref+12*(y%4)+3*(x%4),6))mismatch++;
 }}
 printf("%u pixels %u mismatches\n",tested,mismatch);return !!mismatch;
}
