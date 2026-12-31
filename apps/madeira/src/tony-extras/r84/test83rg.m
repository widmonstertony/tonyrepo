#import <Metal/Metal.h>
#import <Foundation/Foundation.h>
#include <assert.h>
int main(void) { @autoreleasepool {
    id<MTLDevice> d=MTLCreateSystemDefaultDevice(); assert(d);
    NSError *err=nil;
    NSString *src=@"#include <metal_stdlib>\nusing namespace metal;\n"
    "kernel void update(device uint *b [[buffer(0)]], uint2 p [[thread_position_in_grid]]) {"
    "if(p.x>=b[0] || p.y>=b[1]) return;"
    "uint i=(256+p.y*b[2]+p.x*b[3])/4;"
    "if(b[3]==8) {b[i]=as_type<uint>(as_type<float>(b[i])+1.f); b[i+1]=as_type<uint>(as_type<float>(b[i+1])-1.f);}"
    "else b[i]=as_type<uint>(as_type<half2>(b[i])+half2(1,-1));}";
    id<MTLLibrary> lib=[d newLibraryWithSource:src options:nil error:&err]; assert(lib);
    id<MTLComputePipelineState> pipeline=[d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"update"] error:&err]; assert(pipeline);
    id<MTLCommandQueue> q=[d newCommandQueue];
    for(unsigned step=4;step<=8;step+=4) for(unsigned level=2;level<=5;level++) {
        const unsigned w=640>>level,h=480>>level,pitch=(w*step+255u)&~255u;
        MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:step==4?MTLPixelFormatRG16Float:MTLPixelFormatRG32Float width:640 height:480 mipmapped:YES];
        td.textureType=MTLTextureType2DArray; td.arrayLength=1; td.storageMode=MTLStorageModePrivate;
        id<MTLTexture> t=[d newTextureWithDescriptor:td]; assert(t);
        id<MTLBuffer> b=[d newBufferWithLength:256+h*pitch options:MTLResourceStorageModeShared];
        id<MTLBuffer> x=[d newBufferWithLength:h*pitch options:MTLResourceStorageModeShared];
        unsigned header[]={w,h,pitch,step};
        memset(b.contents,0x55,b.length); memcpy(b.contents,header,sizeof header);
        memset(x.contents,0,x.length);
        MTLSize sz=MTLSizeMake(w,h,1); MTLOrigin z=MTLOriginMake(0,0,0);
        id<MTLCommandBuffer> cb=[q commandBuffer];
        id<MTLBlitCommandEncoder> bl=[cb blitCommandEncoder];
        [bl copyFromBuffer:x sourceOffset:0 sourceBytesPerRow:pitch sourceBytesPerImage:pitch*h sourceSize:sz toTexture:t destinationSlice:0 destinationLevel:level destinationOrigin:z];
        for(int run=0;run<2;run++) {
            [bl copyFromTexture:t sourceSlice:0 sourceLevel:level sourceOrigin:z sourceSize:sz toBuffer:b destinationOffset:256 destinationBytesPerRow:pitch destinationBytesPerImage:pitch*h];
            [bl endEncoding];
            id<MTLComputeCommandEncoder> e=[cb computeCommandEncoder];
            [e setComputePipelineState:pipeline];[e setBuffer:b offset:0 atIndex:0];
            [e dispatchThreads:MTLSizeMake(w+2,h+3,1) threadsPerThreadgroup:MTLSizeMake(8,8,1)];[e endEncoding];
            bl=[cb blitCommandEncoder];
            [bl copyFromBuffer:b sourceOffset:256 sourceBytesPerRow:pitch sourceBytesPerImage:pitch*h sourceSize:sz toTexture:t destinationSlice:0 destinationLevel:level destinationOrigin:z];
        }
        [bl copyFromTexture:t sourceSlice:0 sourceLevel:level sourceOrigin:z sourceSize:sz toBuffer:x destinationOffset:0 destinationBytesPerRow:pitch destinationBytesPerImage:pitch*h];
        [bl endEncoding];[cb commit];[cb waitUntilCompleted];assert(!cb.error);
        assert(!memcmp(b.contents,header,sizeof header));
        for(unsigned y=0;y<h;y++) for(unsigned i=0;i<w*2;i++) {
            void *row=(char*)x.contents+y*pitch;
            float f=step==4?((__fp16*)row)[i]:((float*)row)[i];
            assert(f==(i%2?-2.f:2.f));
        }
        printf("RG%u level %u %ux%u pitch=%u passed\n",step*4,level,w,h,pitch);
    }
}}
