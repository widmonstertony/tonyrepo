// Validate a static opener against the uploaded top mip once on the actual
// GPU. Texture sizes and an identity transform alone cannot prove the result:
// colour multipliers, sampling precision and alpha can all change the bytes.
// One 4-byte flag crosses back. No host wait and no full-image readback.
static id<MTLComputePipelineState> WMBaseVerifier(id<MTLDevice> device) {
    static id<MTLComputePipelineState> pipeline=nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString* source=@R"metal(
#include <metal_stdlib>
using namespace metal;
kernel void wm_equal(texture2d<float,access::read> a [[texture(0)]],
                     texture2d<float,access::read> b [[texture(1)]],
                     device atomic_uint* mismatch [[buffer(0)]],
                     uint2 p [[thread_position_in_grid]]) {
    if(p.x<a.get_width() && p.y<a.get_height() && any(a.read(p)!=b.read(p)))
        atomic_store_explicit(mismatch,1u,memory_order_relaxed);
}
)metal";
        auto lib=[device newLibraryWithSource:source options:nil error:nil];
        auto fn=[lib newFunctionWithName:@"wm_equal"];
        if(fn)pipeline=[device newComputePipelineStateWithFunction:fn error:nil];
    });
    return pipeline.device==device ? pipeline : nil;
}

static void WMCompareBase(WMMobilePlan& plan,id<MTLCommandBuffer> command,id<MTLTexture> drawn) {
    auto& b=plan.bases[plan.compareSlot];
    auto result=b.verdict;
    auto source=b.level;
    auto pipeline=WMBaseVerifier(command.device);
    if(!pipeline || !source || source.width!=drawn.width || source.height!=drawn.height) {
        result->store(-1);return;
    }
    uint32_t zero=0;
    auto flag=[command.device newBufferWithBytes:&zero length:sizeof(zero) options:MTLResourceStorageModeShared];
    if(!flag){result->store(-1);return;}
    auto encoder=[command computeCommandEncoder];
    if(!encoder){result->store(-1);return;}
    [encoder setComputePipelineState:pipeline];
    [encoder setTexture:source atIndex:0];
    [encoder setTexture:drawn atIndex:1];
    [encoder setBuffer:flag offset:0 atIndex:0];
    [encoder dispatchThreadgroups:MTLSizeMake((drawn.width+15)/16,(drawn.height+7)/8,1)
            threadsPerThreadgroup:MTLSizeMake(16,8,1)];
    [encoder endEncoding];
    [command addCompletedHandler:^(id<MTLCommandBuffer> cb) {
        bool equal=cb.status==MTLCommandBufferStatusCompleted &&
            *static_cast<const uint32_t*>(flag.contents)==0;
        result->store(equal?1:-1);
    }];
}
