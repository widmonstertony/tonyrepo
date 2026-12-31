"""Exercise the actual GPU comparison including a one-bit change and odd edges."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess
root=Path(__file__).resolve().parents[1]
check=(root/'engine/WMVerifyBase.inc').read_text()
code=r'''
#import <Metal/Metal.h>
#include <atomic>
#include <memory>
#include <vector>
#include <cassert>
struct Image { id<MTLTexture> level; std::shared_ptr<std::atomic<int>> verdict; };
struct WMMobilePlan { size_t compareSlot=0; Image bases[1]; };
''' + check + r'''
int main(){ @autoreleasepool {
    auto device=MTLCreateSystemDefaultDevice();
    auto queue=[device newCommandQueue];
    assert(queue && WMBaseVerifier(device));
    const NSUInteger w=259,h=129;
    auto desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:w height:h mipmapped:YES];
    desc.storageMode=MTLStorageModeShared;
    desc.usage=MTLTextureUsageShaderRead;
    auto data=[device newTextureWithDescriptor:desc];
    desc.mipmapLevelCount=1;
    auto drawn=[device newTextureWithDescriptor:desc];
    WMMobilePlan plan;
    auto& b=plan.bases[0];
    b.level=[data newTextureViewWithPixelFormat:data.pixelFormat textureType:MTLTextureType2D levels:NSMakeRange(0,1) slices:NSMakeRange(0,1)];
    assert(b.level && b.level.mipmapLevelCount==1);
    std::vector<uint8_t> image(w*h*4);
    for(size_t i=0;i<image.size();++i)image[i]=uint8_t(i*37u);
    [data replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:image.data() bytesPerRow:w*4];
    for(int k=-1;k<5;++k) {
        auto bytes=image;
        if(k>=0 && k<4)bytes[bytes.size()-4+k]^=1;
        if(k==4)bytes[0]^=1;
        [drawn replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:bytes.data() bytesPerRow:w*4];
        auto expected=b.verdict=std::make_shared<std::atomic<int>>(0);
        auto cmd=[queue commandBuffer];
        WMCompareBase(plan,cmd,drawn);
        assert(!expected->load());
        b.verdict=std::make_shared<std::atomic<int>>(0);
        [cmd commit]; [cmd waitUntilCompleted];
        assert(cmd.status==MTLCommandBufferStatusCompleted);
        assert(expected->load()==(k<0?1:-1) && b.verdict->load()==0);
    }
    puts("PASS top mip, exact RGBA, single-bit differences, partial thread groups and stale callbacks");
}}
'''
with TemporaryDirectory() as td:
    d=Path(td)
    (d/'test.mm').write_text(code)
    (d/'base.metal').write_text(check.split('@R"metal(')[1].split(')metal"')[0])
    subprocess.run(['xcrun','--sdk','iphoneos','metal','-std=ios-metal2.4','-c',d/'base.metal','-o',d/'base.air'],check=True)
    subprocess.run(['clang++','-std=c++20','-fobjc-arc','-framework','Metal','-framework','Foundation',d/'test.mm','-o',d/'test'],check=True)
    subprocess.run([d/'test'],check=True)
