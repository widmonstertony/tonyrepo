"""Exercise the live Metal clipping branch without Workshop assets or a phone."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess
h=(Path(__file__).resolve().parents[1]/'engine/WMEffectRegions.inc').read_text()
source = r'''
#import <Metal/Metal.h>
#include <vector>
#include <array>
#include <cmath>
#include <atomic>
#include <string>
#include <map>
#include <cassert>
#include <cstring>
static std::atomic<uint64_t> wmSkippedTexels;
''' + h[:h.index('// Identity')] + h[h.index('struct WMEffectChain'):h.index('template<class Pass>')] + h[h.index('template<class Impl>\nstatic void WMUpdateRegions'):] + r'''
struct Member { int offset; };
struct Reflection {
    Member amp={64}, mat={0};
    const Member *member(std::string k) const {return k=="g_Amp"?&amp:&mat;}
};
struct Pass { Reflection reflection; int uniform_size=68,uniform_offset=0; };
struct Desc { std::array<std::string,2> texture_keys={"src","mask"}; };
struct Fixture {
    std::vector<WMEffectChain> wmChains={{0,4,{.60,.12,.75,.20}}};
    std::array<MTLScissorRect,5> wmRects{};
    std::array<id<MTLTexture>,5> pass_targets{};
    std::map<std::string,std::vector<id<MTLTexture>>> images;
    std::array<Pass,5> prepared{};
    std::array<Desc,5> descriptions{};
    std::vector<int> execution_order,static_skip;
    bool passDraws(size_t){return true;}
    bool passOverwritesTarget(size_t,id<MTLTexture>,const uint8_t*){return true;}
};
int main() { @autoreleasepool {
    auto device=MTLCreateSystemDefaultDevice();
    auto desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:1415 height:2047 mipmapped:NO];
    Fixture m;
    auto tex=[device newTextureWithDescriptor:desc];assert(tex);
    m.pass_targets.fill(tex);m.images["mask"].push_back(tex);
    float u[17]={};u[0]=u[5]=u[10]=u[15]=1;u[16]=0.07f;
    auto run=[&](){WMUpdateRegions(m,(const uint8_t*)u);return wmSkippedTexels.load();};
    auto full=[&](){assert(!run());for(auto r:m.wmRects)assert(!r.width);};
    assert(run()>13000000);
    for(int j=1;j<5;++j){
        auto a=m.wmRects[j-1],b=m.wmRects[j];
        assert(a.x<b.x && a.y<b.y && a.x+a.width>b.x+b.width && a.y+a.height>b.y+b.height);
    }
    u[16]=.8; full();u[16]=NAN; full();u[16]=.07;assert(run());
    m.static_skip={0,0,1};full();m.static_skip.clear();
    m.execution_order={4,3,2,1,0};full();m.execution_order.clear();
    u[12]=.2;full();u[12]=0;assert(run());
    m.images.clear();full();
    puts("PASS live displacement, expansion, nonfinite values, reuse, reordering, transform and missing sampler");
}}
'''
with TemporaryDirectory() as d:
    path=Path(d)/'check.mm';path.write_text(source)
    binary=path.with_suffix('')
    subprocess.run(['clang++','-std=c++20','-fobjc-arc',path,'-framework','Metal','-framework','Foundation','-o',binary],check=True)
    subprocess.run([binary],check=True)
