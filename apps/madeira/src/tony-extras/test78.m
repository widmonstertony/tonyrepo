// Execute the actual indirect argument kernel against GPU-visible records.
#import <Metal/Metal.h>
#import <Foundation/Foundation.h>
#include <assert.h>
int main(int argc, const char **argv) { @autoreleasepool {
    assert(argc==2);
    NSError *err=nil;
    id<MTLDevice> d=MTLCreateSystemDefaultDevice();
    NSString *s=[NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:&err];
    s=[[s componentsSeparatedByString:@"// Diagnostics:"] firstObject];
    id<MTLLibrary> lib=[d newLibraryWithSource:s options:nil error:&err];
    if (!lib) NSLog(@"%@",err);
    id<MTLComputePipelineState> p=[d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"mad_tess_indirect_args"] error:&err];
    assert(p);
    id<MTLCommandQueue> q=[d newCommandQueue];
    const unsigned in[][6]={{31,7,13,2,4,99},{400,3,0,0xfffffffe,10,99},{0,0,4,1,0,99},{17,UINT32_MAX,1,2,3,99}};
    id<MTLBuffer> a=[d newBufferWithBytes:in length:sizeof in options:MTLResourceStorageModeShared];
    for(unsigned words=0;words<=5;words+=(words?1:4)){
        id<MTLBuffer> b=[d newBufferWithLength:256 options:MTLResourceStorageModeShared];
        memset(b.contents,0xde,256);
        id<MTLCommandBuffer> cb=[q commandBuffer];
        id<MTLComputeCommandEncoder> e=[cb computeCommandEncoder];
        [e setComputePipelineState:p];
        [e setBuffer:a offset:0 atIndex:0];[e setBuffer:b offset:0 atIndex:1];
        unsigned param[]={4,6,8,words};
        [e setBytes:param length:sizeof param atIndex:2];
        [e dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)];
        [e endEncoding];[cb commit];[cb waitUntilCompleted];assert(!cb.error);
        assert(!memcmp(a.contents,in,sizeof in));
        for(unsigned i=0;i<4;i++){
            unsigned *o=(unsigned *)b.contents+(words?8:4)*i;
            if(!words) { assert(o[0]==(in[i][0]+7)/8 && o[1]==in[i][1] && o[2]==1);continue; }
            unsigned base=in[i][words-1];
            int ok=base+(uint64_t)in[i][1]<=UINT32_MAX/6;
            assert(o[0]==in[i][0] && o[1]==(ok?in[i][1]*6:0) && o[2]==in[i][2]);
            if(words==5)assert(o[3]==in[i][3]);
            assert(o[words-1]==(ok?base*6:0) && o[words]==0xdededede);
        }
        printf("PASS indirect words=%u\n",words);
    }
}}
