// Standalone Metal pixel test using the shader source extracted from WineMetal.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <assert.h>
enum { W=384,H=240 };
static uint32_t pixels[W*H], output[W*H];
static id<MTLDevice> dev;
static id<MTLTexture> tex(MTLPixelFormat f,int scale){
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:W/scale height:H/scale mipmapped:NO];
    d.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite;
    d.storageMode=MTLStorageModeShared;
    return [dev newTextureWithDescriptor:d];
}
static void pass(id<MTLCommandBuffer> cb,id<MTLLibrary> lib, NSString *name, NSArray *args, int divisor){
    NSError *err=nil;
    id<MTLComputePipelineState> pipeline=[dev newComputePipelineStateWithFunction:[lib newFunctionWithName:name] error:&err];
    assert(pipeline);
    id<MTLComputeCommandEncoder> enc=[cb computeCommandEncoder];
    [enc setComputePipelineState:pipeline];
    for(NSUInteger i=0;i<args.count;++i)[enc setTexture:args[i] atIndex:i];
    int radius=3;
    if([name isEqualToString:@"fg_flow16"])[enc setBytes:&radius length:sizeof radius atIndex:0];
    [enc dispatchThreads:MTLSizeMake(W/divisor,H/divisor,1) threadsPerThreadgroup:MTLSizeMake(8,8,1)];
    [enc endEncoding];
}
int main(int argc,const char **argv){@autoreleasepool{
    NSError *err=nil;
    dev=MTLCreateSystemDefaultDevice();
    assert(dev && argc==2);
    NSString *source=[NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:&err];
    id<MTLLibrary> lib=[dev newLibraryWithSource:source options:nil error:&err];
    assert(lib);
    id<MTLCommandQueue> queue=[dev newCommandQueue];
    for(int dx=-24;dx<=24;dx+=12){
        id<MTLCommandBuffer> cb=[queue commandBuffer];
        id<MTLTexture> a[2],l[2],v[2],out=tex(MTLPixelFormatRGBA8Unorm,1);
        for(int i=0;i<2;++i){
            a[i]=tex(MTLPixelFormatRGBA8Unorm,1);
            l[i]=tex(MTLPixelFormatR16Float,12);
            v[i]=tex(MTLPixelFormatRG16Float,12);
            for(int y=0;y<H;y++)for(int x=0;x<W;x++){
                int u=x-i*dx;
                pixels[y*W+x]=(u>=120&&u<216&&y>=60&&y<180)?0xffffffff:0xff000000;
            }
            [a[i] replaceRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0 withBytes:pixels bytesPerRow:W*4];
            pass(cb,lib,@"fg_luma",@[a[i],l[i]],12);
        }
        for(int i=0;i<2;++i)pass(cb,lib,@"fg_flow16",@[l[1-i],l[i],v[i]],12);
        pass(cb,lib,@"fg_mid16",@[a[0],a[1],v[0],v[1],out],1);
        [cb commit];[cb waitUntilCompleted];assert(!cb.error);
        [out getBytes:output bytesPerRow:W*4 fromRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0];
        double sum=0,moment=0;
        for(int x=0;x<W;x++){
           int value=output[W*120+x]&255;
           sum+=value;moment+=x*value;
        }
        printf("move %d expected %.1f measured %.2f width %.2f\n",dx,167.5+dx*.5,moment/sum,sum/255.);
        fflush(stdout);
        assert(fabs(moment/sum-(167.5+dx*.5))<=2.0 && fabs(sum/255.-96.)<=3);
    }
}}
