"""Exercise the same damage planner used by Metal, including command completion."""
from pathlib import Path
import subprocess
import tempfile

header = (Path(__file__).resolve().parents[1] / "engine/WMMobilePasses.inc").read_text()
def part(a,b):
    return header[header.index(a):header.index(b,header.index(a)+len(a))]

src = r"""
#import <Metal/Metal.h>
#include <algorithm>
#include <array>
#include <atomic>
#include <cassert>
#include <cmath>
#include <cstring>
#include <map>
#include <memory>
#include <string>
#include <vector>
struct MetalQuad { std::array<std::array<float,3>,4> corners; };
enum class MetalLoadAction { Load,Clear };
""" + header[:header.index('template<class Impl>')] + part('static bool WMVisibleAxis','template<class Impl>') + part('struct WMBaseImage','template<class Impl>') + part('template<class Impl>\nstatic WMPixelBox WMDrawExtent','// Route a static') + part('template<class Impl>\nstatic uint64_t WMUpdateDamage','template<class Impl>') + r"""
struct Proof { bool wmQuad=true; int matrix_offset=0; MetalQuad quad; };
struct Pass { Proof overwrite; bool dynamic_mesh=false,fetch_active=false; size_t uniform_size=64,uniform_offset=0; };
struct Desc {
    MetalLoadAction load_action=MetalLoadAction::Load;
    std::array<float,4> viewport={0,0,1,1};
    size_t target_width=1024,target_height=512,samples=1;
    std::array<std::string,1> texture_keys={"img"};
};
struct Fixture {
    WMMobilePlan wmMobile;
    id<MTLTexture> scene_output_target;
    std::array<id<MTLTexture>,2> pass_targets{};
    std::map<std::string,std::vector<id<MTLTexture>>> images;
    std::vector<int> video_plane_active,static_skip,pending_target_clears;
    std::array<Pass,2> prepared{};
    std::array<Desc,2> descriptions{};
    bool visible=true;
    bool passClears(size_t idx){return idx==0;}
    bool passDraws(size_t idx){return idx==0 || visible;}
    bool passOverwritesTarget(size_t idx,id<MTLTexture>,const uint8_t*){return idx==0;}
};
int main(){ @autoreleasepool {
    auto dev=MTLCreateSystemDefaultDevice();
    auto queue=[dev newCommandQueue];assert(queue);
    auto desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:1024 height:512 mipmapped:NO];
    Fixture m;
    m.scene_output_target=[dev newTextureWithDescriptor:desc];
    m.pass_targets.fill(m.scene_output_target);
    m.images["img"].push_back([dev newTextureWithDescriptor:desc]);
    m.prepared[1].uniform_offset=64;
    auto &quad=m.prepared[1].overwrite.quad;
    quad.corners={{{-.1f,-.1f,0},{-.1f,.1f,0},{.1f,-.1f,0},{.1f,.1f,0}}};
    auto& plan=m.wmMobile;
    plan.outputs={0,1};plan.culled.resize(2);plan.staticOpening=true;
    float values[32]={};float* a=values+16;
    a[0]=a[5]=a[10]=a[15]=1;
    auto full=WMPixelBox{0,0,1024,512};
    auto box=[&]{return WMProjectQuad(quad,a,1024,512);};
    for(int slot:{12,13})for(float x:{-2.f,2.f}){a[slot]=x;assert(box().empty());a[slot]=0;}
    a[15]=0;assert(box()==full);a[15]=1;
    a[0]=NAN;assert(box()==full);a[0]=1;
    assert(WMPulse(0x4f9c582efe053047ULL) && WMPulse(0x840c731de0a26930ULL));
    assert(WMShake(0x519a728277c0b216ULL) && !WMPulse(0x519a728277c0b216ULL));
    assert(!WMPulse(0) && !WMShake(0) && !WMPulse(wmWater));
    double l,r;
    assert(!WMVisibleAxis(1,-2,0,l,r));
    assert(WMVisibleAxis(1,3,0,l,r) && l<1./3 && r>2./3 && l>.32 && r<.68);
    auto frame=[&]{
        plan.culled[1]=0;
        auto cmd=[queue commandBuffer];
        auto saved=WMUpdateDamage(m,(const uint8_t*)values,cmd);
        [cmd commit];[cmd waitUntilCompleted];assert(cmd.status==MTLCommandBufferStatusCompleted);
        return saved;
    };
    a[12]=-.5;assert(!frame());
    auto old=box();a[12]=.5;auto now=box();old.include(now);
    assert(frame()>0 && plan.damage.x==old.x && plan.damage.width==old.r-old.x);
    m.visible=false;assert(frame()>0 && plan.damage.x==now.x && plan.damage.width==now.r-now.x);
    m.visible=true;a[12]=2;frame();assert(plan.culled[1] && owe_ios_pass_metric(2)==1);
    a[12]=0;assert(frame()>0 && !plan.culled[1]);
    values[5]=1;assert(!frame() && !plan.damage.width);
    assert(frame()>0);
    m.images["img"][0]=[dev newTextureWithDescriptor:desc];assert(!frame());
    m.static_skip={0,1};assert(!frame());m.static_skip.clear();
    assert(!frame());assert(frame()>0);
    m.prepared[1].dynamic_mesh=true;assert(!frame());m.prepared[1].dynamic_mesh=false;
    assert(!frame());assert(frame()>0);
    plan.presented->store(false);assert(!frame());
    m.descriptions[1].samples=2;assert(!frame());
    puts("PASS projection, crop safety, moved/hidden footprints, culling, changed input, failed completion, MSAA");
}}
"""
with tempfile.TemporaryDirectory() as folder:
    path=Path(folder)/'check.mm'
    path.write_text(src)
    subprocess.run(['clang++','-std=c++20','-fobjc-arc',path,'-framework','Metal','-framework','Foundation','-o',path.with_suffix('')],check=True)
    subprocess.run([path.with_suffix('')],check=True)
