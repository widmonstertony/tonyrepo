#import <Metal/Metal.h>
#import <Foundation/Foundation.h>
#include <assert.h>
int main(void) { @autoreleasepool {
 id<MTLDevice>d=MTLCreateSystemDefaultDevice();assert(d); NSError*err=nil;
 NSString*src=@"#include <metal_stdlib>\nusing namespace metal;\n"
 "kernel void upd(device uint *raw [[buffer(0)]], device uint *prev [[buffer(1)]], uint2 p [[thread_position_in_grid]]) {"
 "if(p.x>=raw[0]||p.y>=raw[1])return; uint offset=raw[3]+p.y*raw[2]+p.x*4;"
 "prev[p.y*raw[0]+p.x]=atomic_fetch_add_explicit((device atomic_uint*)(raw+offset/4),7u,memory_order_relaxed);}";
 id<MTLLibrary>lib=[d newLibraryWithSource:src options:nil error:&err];if(!lib)NSLog(@"%@",err);assert(lib);
 id<MTLComputePipelineState>p=[d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"upd"] error:&err];assert(p);
 id<MTLCommandQueue>q=[d newCommandQueue];
 unsigned widths[]={1,17,961,1440};
 for(int variant=0;variant<2;variant++)for(int k=0;k<4;k++){
  MTLPixelFormat fmt=variant?MTLPixelFormatR32Sint:MTLPixelFormatR32Uint;
  unsigned w=widths[k],h=k==2?721:5;
  unsigned align=(unsigned)[d minimumLinearTextureAlignmentForPixelFormat:fmt];
  unsigned pitch=(w*4+align-1)&~(align-1);assert(align&&256%align==0);
  id<MTLBuffer>b=[d newBufferWithLength:256+h*pitch options:MTLResourceStorageModeShared];
  id<MTLBuffer>v=[d newBufferWithLength:w*h*4 options:MTLResourceStorageModeShared];
  unsigned header[]={w,h,pitch,256};memset(b.contents,0x55,b.length);memcpy(b.contents,header,sizeof header);
  MTLTextureDescriptor*td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt width:w height:h mipmapped:NO];
  td.storageMode=MTLStorageModeShared;td.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite|MTLTextureUsagePixelFormatView;
  id<MTLTexture>t=[b newTextureWithDescriptor:td offset:256 bytesPerRow:pitch];assert(t);
  unsigned*pix=malloc(w*h*4);for(unsigned i=0;i<w*h;i++)pix[i]=i;
  [t replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:pix bytesPerRow:w*4];
  id<MTLCommandBuffer>cb=[q commandBuffer];id<MTLComputeCommandEncoder>e=[cb computeCommandEncoder];
  [e setComputePipelineState:p];[e setBuffer:b offset:0 atIndex:0];[e setBuffer:v offset:0 atIndex:1];
  [e dispatchThreads:MTLSizeMake(w+3,h+2,1) threadsPerThreadgroup:MTLSizeMake(8,8,1)];
  [e endEncoding];[cb commit];[cb waitUntilCompleted];assert(!cb.error);
  [t getBytes:pix bytesPerRow:w*4 fromRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0];
  assert(!memcmp(b.contents,header,sizeof header));
  for(unsigned i=0;i<w*h;i++){assert(pix[i]==i+7);assert(((unsigned*)v.contents)[i]==i);}
  for(unsigned y=0;y<h;y++)for(unsigned x=w*4;x<pitch;x++)assert(((unsigned char*)b.contents)[256+pitch*y+x]==0x55);
  printf("R32%s %ux%u pitch=%u shared texture, atomic readback and padding OK\n",variant?"Sint":"Uint",w,h,pitch);free(pix);
 }
} }
