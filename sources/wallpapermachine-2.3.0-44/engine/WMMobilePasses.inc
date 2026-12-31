// Mobile-only encoding plan. All simulation, scripts, uniform generation
// and dynamic mesh uploads have already run before we change encoder order.
static std::atomic<uint64_t> wmPassMetrics[6]{};
static std::atomic<bool> wmDropCache{false};
extern "C" __attribute__((visibility("default"))) uint64_t owe_ios_pass_metric(unsigned field) {
    return field<6 ? wmPassMetrics[field].load(std::memory_order_relaxed) : 0;
}
extern "C" __attribute__((visibility("default"))) void owe_ios_trim_cache() {
    wmDropCache.store(true);
}

struct WMPixelBox {
    size_t x=0,y=0,r=0,b=0;
    bool empty() const { return x>=r || y>=b; }
    void include(WMPixelBox q) {
        if (q.empty()) return;
        if (empty()) { *this=q; return; }
        x=std::min(x,q.x); y=std::min(y,q.y);
        r=std::max(r,q.r); b=std::max(b,q.b);
    }
    bool operator==(const WMPixelBox&) const = default;
};

// Only geometry proved by the shader compiler to be position = MVP * xyz1.
// Keep near-plane crossings, poorly conditioned transforms and unknown
// geometry on the full draw path. Guard includes raster rounding and MSAA.
static WMPixelBox WMProjectQuad(const MetalQuad& quad,const float* matrix,size_t w,size_t h) {
    const WMPixelBox full{0,0,w,h};
    if (!w || !h || w>32768 || h>32768) return full;
    double l=INFINITY,t=INFINITY,r=-INFINITY,b=-INFINITY;
    for(const auto& v:quad.corners) {
        double clip[4]={}, magnitude[4]={};
        for(int j=0;j<4;++j) for(int i=0;i<4;++i) {
            double term=double(matrix[4*j+i])*(j==3 ? 1.0 : v[j]);
            if(!std::isfinite(term) || std::abs(term)>1e30) return full;
            clip[i]+=term;
            magnitude[i]+=std::abs(term);
        }
        if(clip[3]<1e-5 || std::max({magnitude[0],magnitude[1],magnitude[3]})>32*clip[3]) return full;
        const double x=clip[0]/clip[3],y=-clip[1]/clip[3];
        l=std::min(l,x);r=std::max(r,x);t=std::min(t,y);b=std::max(b,y);
    }
    auto edge=[](double v,size_t n,bool hi){
        double f=(v+1.0)*0.5*n;
        return size_t(std::clamp(hi?std::ceil(f)+4:std::floor(f)-4,0.,double(n)));
    };
    return {edge(l,w,false),edge(t,h,false),edge(r,w,true),edge(b,h,true)};
}

// The final consumer maps a rectangular subrange of the effect into the
// display. Propagate that range back across known bounded displacements.
// Keep cacheable bases complete, clip uncached heads as well.
struct WMCrop {
    size_t first,last,consumer;
    double halfWidth,halfHeight;
    std::vector<uint64_t> programs;
};
constexpr uint64_t wmWater=0xc88863928b9fdc68ULL, wmFoliage=0x16653c1393c50257ULL;

// Stock fragment programs only. Pulse changes colour but always reads
// input zero at the interpolated XY. Shake clamps its oscillator to [-1,1]
// then multiplies by amplitude squared and 2 * (mask.rg - .498).
static bool WMPulse(uint64_t sig) {
    return sig==0x4f9c582efe053047ULL || sig==0xd452e331c56e35beULL ||
           sig==0x840c731de0a26930ULL || sig==0x5ed60a7d16fd10adULL;
}
static bool WMShake(uint64_t sig) {
    return sig==0x519a728277c0b216ULL || sig==0x71d6293f37bcf53eULL;
}
constexpr uint64_t wmBaseBudget=28ULL*1024*1024;

template<class Impl>
static std::optional<WMCrop> WMPlanCrop(Impl& m,size_t first,size_t last) {
    const auto& ds=m.descriptions;
    const auto& key=ds[last].target_key;
    // A pinned image may be reused on a later frame with a changed
    // consumer transform, so keep the full surface for those targets.
    if(m.pinned_target_keys.contains(key) ||
       (last>first+1 && m.pinned_target_keys.contains(ds[last-1].target_key)))return {};
    WMCrop crop{first,last,ds.size()};
    for(size_t i=last+1;i<ds.size();++i) {
        for(size_t k=0;k<ds[i].texture_keys.size();++k) {
            if(ds[i].texture_keys[k]!=key) continue;
            if(k || crop.consumer!=ds.size())return {};
            crop.consumer=i;
        }
        for(const auto& cover:ds[i].cover_keys) if(cover==key)return {};
    }
    if(crop.consumer==ds.size() || m.pass_targets[crop.consumer]!=m.scene_output_target)return {};
    const auto& draw=m.prepared[crop.consumer];
    size_t stride=0;
    if(!draw.program || !draw.overwrite.wmQuad || ds[crop.consumer].samples!=1 ||
       ds[crop.consumer].target_width!=m.scene_output_target.width ||
       ds[crop.consumer].target_height!=m.scene_output_target.height)return {};
    auto v=WMStaticVertices(draw,stride);
    if(!v || draw.vertex_count!=4 || draw.vertex_descriptor.attributes[1].offset!=16 ||
       ds[crop.consumer].viewport!=std::array<float,4>{0,0,1,1})return {};
    for(size_t k=0;k<4;k++) {
        float a[6];std::memcpy(a,v+k*stride,sizeof a);
        if(k==0){crop.halfWidth=std::abs(a[0]);crop.halfHeight=std::abs(a[1]);}
        if(!(crop.halfWidth>0 && crop.halfHeight>0) ||
           std::abs(a[0])!=crop.halfWidth || std::abs(a[1])!=crop.halfHeight || a[2]!=0 ||
           a[4]!=float(a[0]>0) || a[5]!=float(a[1]<0))return {};
    }
    for(size_t j=first+1;j<=last+1;++j) {
        const auto i=j>last?crop.consumer:j;
        auto& p=m.prepared[i];
        if(!p.program || (i<=last && !WMUnitQuad(p)) || ds[i].texture_keys.size()<2 ||
           !p.sprites.empty() || p.fetch_reader || p.fetch_pipeline)return {};
        auto sig=WMProgramSignature(p.program->stages);
        if(sig!=wmWater && sig!=0xea37b6b59af05883ULL && sig!=wmFoliage &&
           !WMPulse(sig) && !WMShake(sig))return {};
        crop.programs.push_back(sig);
        if(WMPulse(sig))continue;
        const auto& mask=ds[i].texture_keys[1];
        const auto it=m.images.find(mask);
        if(it==m.images.end() || it->second.size()!=1 || m.targets.contains(mask) ||
           m.video.owns(mask) || m.runtime_image_rings.contains(mask))return {};
        const auto fmt=it->second[0].pixelFormat;
        if(fmt!=MTLPixelFormatRGBA8Unorm && fmt!=MTLPixelFormatBGRA8Unorm &&
           fmt!=MTLPixelFormatRG8Unorm && fmt!=MTLPixelFormatR8Unorm)return {};
    }
    return crop;
}

// Avoid wrap seams. If distortion could sample past either end we must
// preserve that entire axis, but can still clip the other one.
static bool WMVisibleAxis(double halfExtent,double scale,double bias,double& lo,double& hi) {
    double r=halfExtent*scale;
    if(!std::isfinite(r) || !std::isfinite(bias) || r<1e-4 || r>32 || std::abs(bias)>32)return false;
    lo=0.5+(-1.001-bias)/(2*r);
    hi=0.5+( 1.001-bias)/(2*r);
    return lo<hi && hi>0 && lo<1;
}

template<class Impl>
static void WMApplyCrop(Impl& m,const WMCrop& c,const uint8_t* uniforms) {
    if(!uniforms)return;
    WMReadBox box;
    auto tex=m.pass_targets[c.last];
    const size_t w=tex.width,h=tex.height;
    if(w<16 || h<16 || !m.passDraws(c.consumer) ||
       (c.consumer<m.static_skip.size() && m.static_skip[c.consumer]))return;
    // The budget only describes a possible allocation. A skipped cache
    // fill, pressure trim or changing source still draws into scratch.
    // Never scissor a real fill or a graph-pinned image, even on frame 1.
    const auto& plan=m.wmMobile;
    const bool cached=plan.compareIndex==c.first || plan.skip[c.first] || plan.write[c.first] ||
        m.pinned_target_keys.contains(m.descriptions[c.first].target_key);
    const auto stop=c.first+size_t(cached);
    for(size_t j=c.last+1;j-- > stop;) {
        const size_t i=j==c.last?c.consumer:j+1;
        const auto& p=m.prepared[i];
        auto t=m.pass_targets[j];
        if(t.width!=w || t.height!=h || t.pixelFormat!=MTLPixelFormatRGBA8Unorm ||
           !m.passDraws(j) || (j<m.static_skip.size() && m.static_skip[j]) ||
           !m.passOverwritesTarget(j,t,uniforms))return;
        auto get=[&](const char* name,float* out,size_t count=1) {
            auto member=p.reflection.member(name);
            if(!member || member->size<count*4 || member->offset+count*4>p.uniform_size)return false;
            std::memcpy(out,uniforms+p.uniform_offset+member->offset,count*4);
            for(size_t k=0;k<count;++k)if(!std::isfinite(out[k]))return false;
            return true;
        };
        float strength=0,a[16];
        const auto sig=c.programs[j-c.first];
        if((!WMPulse(sig) && !get(WMShake(sig)?"g_Amp":"g_Strength",&strength)) ||
           !get("g_ModelViewProjectionMatrix",a,16) ||
           a[1]!=0 || a[4]!=0 || a[3]!=0 || a[7]!=0 || a[15]!=1)return;
        if(i==c.consumer) {
            if(!WMVisibleAxis(c.halfWidth,a[0],a[12],box.l,box.r) ||
               !WMVisibleAxis(c.halfHeight,a[5],-a[13],box.t,box.b))return;
        } else if(a[0]!=1 || a[5]!=1 || a[12]!=0 || a[13]!=0)return;
        // Water uses the components of a unit normal. Foliage sums
        // four bounded sines times .005 and an aspect-scaled rotation.
        double delta=1.01*strength*strength;
        if(c.programs[j-c.first]==wmFoliage) {
            float ratio,res[4],power;
            if(!get("g_Power",&power) || power<=0 || power>32 ||
               !get("g_Ratio",&ratio) || !get("g_Texture0Resolution",res,4) || res[3]<=0)return;
            double aspect=double(res[2])/res[3]*ratio;
            if(aspect<0.001 || aspect>1000)return;
            delta=.021*strength*strength*(aspect+1/aspect);
        }
        box.grow(delta+4.0/w,delta+4.0/h);
        if(box.l<=0 || box.r>=1){box.l=0;box.r=1;}
        if(box.t<=0 || box.b>=1){box.t=0;box.b=1;}
        auto x=size_t(std::floor(w*box.l)),y=size_t(std::floor(h*box.t));
        auto width=size_t(std::ceil(w*box.r))-x,height=size_t(std::ceil(h*box.b))-y;
        if(width*height*10>=w*h*9)return;
        m.wmRects[j]={x,y,width,height};
        wmSkippedTexels.fetch_add(w*h-width*height,std::memory_order_relaxed);
    }
}

struct WMBaseImage {
    size_t first=0;
    std::vector<uint8_t> bytes;
    id<MTLTexture> source=nil, cached=nil;
    std::shared_ptr<std::atomic<bool>> complete;
    unsigned matches=0;
    id<MTLTexture> level=nil;
    std::shared_ptr<std::atomic<int>> verdict;
    unsigned attempts=0;
};
struct WMMobilePlan {
    std::vector<size_t> order, outputs;
    std::vector<uint8_t> culled, skip, moved;
    std::vector<id<MTLTexture>> write, read;
    std::vector<WMBaseImage> bases;
    std::vector<WMCrop> crops;
    WMPixelBox previous{};
    std::vector<uint8_t> background;
    id<MTLTexture> backgroundSource=nil;
    std::shared_ptr<std::atomic<bool>> presented;
    MTLScissorRect damage{};
    size_t compareIndex=SIZE_MAX, compareSlot=0;
    uint64_t bytes=0;
    bool cacheDisabled=false, planned=false, simple=false, flat=false, staticOpening=false;
};

template<class Impl>
static bool WMFileImage(Impl& m,size_t i) {
    const auto& d=m.descriptions[i];
    const auto& p=m.prepared[i];
    if(!p.program || p.dynamic_mesh || !p.sprites.empty() || d.texture_keys.empty() ||
       d.light_cookie_slots || p.fetch_reader || p.fetch_pipeline || p.uniform_size>4096) return false;
    const auto sig=WMProgramSignature(p.program->stages);
    if(sig!=0xc1c38c33f73cf185ULL && sig!=0xd376e128f43c1da7ULL &&
       sig!=0xc8ba3225ba82a164ULL && sig!=0x6af7d932ffe15008ULL)return false;
    const auto& k=d.texture_keys.front();
    for(size_t t=1;t<d.texture_keys.size();++t) if(!d.texture_keys[t].empty())return false;
    for(const auto& cover:d.cover_keys) if(!cover.empty()) return false;
    auto image=m.images.find(k);
    return image!=m.images.end() && image->second.size()==1 && image->second.front()!=nil &&
           !m.video.owns(k) && !m.runtime_image_rings.contains(k) && !m.targets.contains(k);
}

// Group final colour draws without moving any draw across a consumer or
// writer of its input. Compare actual textures: two keys can share storage.
template<class Impl>
static void WMPlanMobilePasses(Impl& m,const Scene& scene) {
    auto& plan=m.wmMobile;
    plan={};plan.planned=true;
    const auto& ds=m.descriptions;
    const size_t n=ds.size();
    if(!n || !m.scene_output_target || !m.execution_order.empty() || !m.target_aliases.empty() ||
       n!=m.pass_targets.size() || n!=m.prepared.size() || n!=m.pass_depths.size() ||
       n!=m.pass_reads_own_target.size() || n!=m.wmRects.size()) return;
    auto plain=[&](size_t i) {
        const auto& d=ds[i];
        return d.enabled && d.kind==MetalPassKind::CustomShader && m.pass_targets[i] &&
            !d.depth_only && !d.depth_test && !d.depth_write && !d.scene_depth_attachment &&
            !d.reads_scene_depth && !m.pass_depths[i] && !d.generate_mipmaps &&
            d.source_key.empty() && !m.prepared[i].fetch_reader &&
            !m.prepared[i].fetch_pipeline && !m.pass_reads_own_target[i] && d.samples==1;
    };
    plan.flat=m.pooled_trades.empty() && m.copy_restores.empty();
    size_t opening=n;
    for(size_t i=0;i<n;++i) {
        const auto& d=ds[i];
        if(!d.enabled || d.kind==MetalPassKind::Virtual)continue;
        const bool output=m.pass_targets[i]==m.scene_output_target;
        if(output) opening=std::min(opening,i);
        if(!plain(i) || output!=(d.target_key==m.scene_output_key)) {plan.flat=false;continue;}
        if(output) plan.outputs.push_back(i);
        for(const auto& k:d.texture_keys) if(k==m.scene_output_key)plan.flat=false;
    }
    plan.culled.resize(n);plan.skip.resize(n);plan.moved.resize(n);
    plan.write.resize(n);plan.read.resize(n);
    std::vector<size_t> early;
    auto local=[&](size_t i) {
        auto rt=scene.FindRenderTarget(ds[i].target_key);
        return plain(i) && rt && !rt->carriesPreviousFrame && !rt->has_mipmap &&
            m.pass_targets[i]!=m.scene_output_target && !ds[i].light_cookie_slots;
    };
    // A -> B -> display has no A reuse and is deliberately absent from
    // PrivateEffectChains. Only clip when both intermediates are private.
    // Never move or cache either pass on this path.
    for(size_t i=0;i+2<n;++i) {
        if(!local(i) || !local(i+1) || !WMFileImage(m,i))continue;
        const auto& a=ds[i].target_key;
        const auto& b=ds[i+1].target_key;
        if(a.empty() || b.empty() || a==b || ds[i+1].texture_keys.empty() ||
           ds[i+1].texture_keys[0]!=a || m.pass_targets[i]==m.pass_targets[i+1])continue;
        auto crop=WMPlanCrop(m,i,i+1);
        if(!crop || !plain(crop->consumer))continue;
        bool closed=true;
        for(size_t j=0;j<n && closed;++j) {
            const auto& d=ds[j];
            if((j!=i && d.target_key==a) || (j!=i+1 && d.target_key==b) ||
               d.source_key==a || d.source_key==b)closed=false;
            for(const auto& key:d.cover_keys)if(key==a || key==b)closed=false;
            for(size_t k=0;k<d.texture_keys.size();++k) {
                if(d.texture_keys[k]==a && (k || j!=i+1))closed=false;
                if(d.texture_keys[k]==b && (k || j!=crop->consumer))closed=false;
            }
        }
        if(closed)plan.crops.push_back(std::move(*crop));
    }
    for(auto [i,end]:PrivateEffectChains(ds,local)) {
        if(end<i+2 || !WMFileImage(m,i))continue;
        const auto& a=ds[i].target_key;
        const auto& b=ds[i+1].target_key;
        bool independent=true;
        for(size_t j=i+1;j<=end;++j) {
            const auto& d=ds[j];
            if(d.texture_keys.empty() || d.texture_keys[0]!=ds[j-1].target_key)independent=false;
            for(size_t k=1;k<d.texture_keys.size();++k)
                if(m.targets.contains(d.texture_keys[k]) || scene.FindRenderTarget(d.texture_keys[k])) independent=false;
            for(const auto& cover:d.cover_keys)if(!cover.empty())independent=false;
        }
        for(const auto& d:ds) if(d.source_key==a || d.source_key==b)independent=false;
        if(!independent)continue;
        plan.bases.push_back(WMBaseImage{i});
        if(auto crop=WMPlanCrop(m,i,end))plan.crops.push_back(std::move(*crop));
        if(i<=opening)continue;
        // Each scratch allocation may have several names. Do not cross a
        // non-promoted pass that reads or writes either physical texture.
        auto overlaps=[&](id<MTLTexture> tex) {
            return tex && (tex==m.pass_targets[i] || tex==m.pass_targets[i+1]);
        };
        for(size_t j=0;j<i && independent;++j) {
            if(plan.moved[j])continue;
            auto uses=[&](const auto& k){auto it=m.targets.find(k);return it!=m.targets.end() && overlaps(it->second);};
            if((j>=opening && (overlaps(m.pass_targets[j]) || uses(ds[j].source_key) ||
                std::any_of(ds[j].texture_keys.begin(),ds[j].texture_keys.end(),uses))) ||
                (ds[j].kind==MetalPassKind::Copy && (overlaps(m.pass_targets[j]) || uses(ds[j].source_key))))
                independent=false;
        }
        if(!independent)continue;
        for(size_t j=i;j<=end;++j){early.push_back(n+j);plan.moved[j]=1;}
    }
    if(!early.empty()) {
        // Tags >= n encode independent work early. Keep the original
        // position for release, snapshot trade and restore bookkeeping.
        for(size_t i=0;i<n;++i) {
            if(i==opening) plan.order.insert(plan.order.end(),early.begin(),early.end());
            plan.order.push_back(i);
        }
    }
    plan.staticOpening=plan.flat && !plan.outputs.empty() && WMFileImage(m,plan.outputs.front());
    plan.simple=true;
}

template<class Impl>
static WMPixelBox WMDrawExtent(Impl& m,size_t i,const uint8_t* uniforms) {
    const auto& d=m.descriptions[i];
    const auto& p=m.prepared[i];
    const auto& proof=p.overwrite;
    const size_t w=m.pass_targets[i].width,h=m.pass_targets[i].height;
    const WMPixelBox full{0,0,w,h};
    if(!proof.wmQuad || !uniforms || p.dynamic_mesh || d.viewport!=std::array<float,4>{0,0,1,1} ||
       d.target_width!=w || d.target_height!=h || p.fetch_active ||
       (i<m.video_plane_active.size() && m.video_plane_active[i])) return full;
    float matrix[16]={1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1};
    if(proof.matrix_offset>=0) {
        if(size_t(proof.matrix_offset)+sizeof matrix>p.uniform_size)return full;
        std::memcpy(matrix,uniforms+p.uniform_offset+proof.matrix_offset,sizeof matrix);
    }
    return WMProjectQuad(proof.quad,matrix,w,h);
}

static auto WMCompletedImage(id<MTLCommandBuffer> command) {
    auto ready=std::make_shared<std::atomic<bool>>(false);
    [command addCompletedHandler:^(id<MTLCommandBuffer> result){
        ready->store(result.status==MTLCommandBufferStatusCompleted);
    }];
    return ready;
}

// Route a static chain opener directly into private storage. Only its
// immediate reader is redirected. The next writer must replace every
// texel of the original texture. Cache misses do not add a blit.
template<class Impl>
static uint64_t WMReuseBases(Impl& m,const uint8_t* uniforms,id<MTLCommandBuffer> command) {
    auto& plan=m.wmMobile;
    uint64_t saved=0;
    bool trim=wmDropCache.exchange(false);
#if TARGET_OS_IOS
    if(plan.bytes && os_proc_available_memory()<64ULL*1024*1024)trim=true;
#endif
    plan.compareIndex=SIZE_MAX;
    if(trim) {
        for(auto& b:plan.bases) {b.cached=nil;b.complete.reset();}
        plan.bytes=0;
        plan.cacheDisabled=true;
    }
    for(auto& b:plan.bases) {
        const auto i=b.first;
        const auto& p=m.prepared[i];
        auto dest=m.pass_targets[i];
        if(!uniforms || !dest || !m.passDraws(i) || dest.mipmapLevelCount!=1 ||
           dest.pixelFormat!=MTLPixelFormatRGBA8Unorm ||
           // Keep small promoted draws on their existing scratch targets.
           // A separate cache allocation here can cost more than the draw.
           dest.width*dest.height<(plan.moved[i] ? 1024u*1024u : 512u*512u) ||

           m.pass_targets[i+2]!=dest || dest==m.pass_targets[i+1] ||
           !m.passOverwritesTarget(i,dest,uniforms) || !m.passOverwritesTarget(i+2,dest,uniforms) ||
           !m.passDraws(i+1) || m.prepared[i+1].fetch_active ||
           (i+2<m.static_skip.size() && (m.static_skip[i]||m.static_skip[i+1]||m.static_skip[i+2]))) continue;
        auto image=m.images.find(m.descriptions[i].texture_keys[0]);
        if(image==m.images.end() || image->second.size()!=1 || !image->second.front())continue;
        auto src=image->second.front();
        const auto* data=uniforms+p.uniform_offset;
        if(src!=b.source || b.bytes.size()!=p.uniform_size ||
           (p.uniform_size && std::memcmp(b.bytes.data(),data,p.uniform_size))) {
            b.source=src;b.matches=0;b.complete.reset();
            b.level=nil;b.verdict.reset();
            b.bytes.assign(data,data+p.uniform_size);
            continue;
        }
        if(b.matches<4) {++b.matches;continue;}
        // Only an immutable, single-image source with an isolated first
        // reader can reuse its top level. Match the scratch texture's single
        // mip even when the original has lower mips. A replaced source or
        // changed uniform bytes invalidate the result before encoding.
        if(!b.cached && src.width==dest.width && src.height==dest.height &&
           src.pixelFormat==dest.pixelFormat && src.textureType==MTLTextureType2D &&
           src.sampleCount==1 && !src.framebufferOnly && !dest.framebufferOnly &&
           (src.usage==MTLTextureUsageUnknown || (src.usage&MTLTextureUsageShaderRead)) &&
           (dest.usage==MTLTextureUsageUnknown || (dest.usage&MTLTextureUsageShaderRead)) &&
           !m.pinned_target_keys.contains(m.descriptions[i].target_key)) {
            if(!b.verdict && b.attempts<2) {
                // Stagger startup work, and bound retries on animated uniforms.
                if(plan.compareIndex!=SIZE_MAX)continue;
                ++b.attempts;
                b.level=src.mipmapLevelCount==1 ? src :
                    [src newTextureViewWithPixelFormat:src.pixelFormat textureType:MTLTextureType2D
                     levels:NSMakeRange(0,1) slices:NSMakeRange(0,1)];
                if(b.level) {
                    b.verdict=std::make_shared<std::atomic<int>>(0);
                    plan.compareSlot=size_t(&b-plan.bases.data());
                    plan.compareIndex=i;
                    m.wmRects[i]={}; // verify a full draw, never a cropped one
                    continue;
                }
            }
            if(b.verdict) {
                const auto state=b.verdict->load();
                if(state==0)continue;
                if(state>0) {
                    const auto region=m.wmRects[i];
                    saved+=region.width ? region.width*region.height : dest.width*dest.height;
                    plan.read[i+1]=b.level;
                    plan.skip[i]=1;
                    wmPassMetrics[5].fetch_add(1,std::memory_order_relaxed);
                    continue;
                }
                b.level=nil;
            }
        }
        if(plan.cacheDisabled || m.wmRects[i].width)continue;
        if(!b.cached) {
            constexpr uint64_t budget=wmBaseBudget;
            uint64_t need=dest.width*dest.height*4;
            if(plan.bytes+need>budget)continue;
#if TARGET_OS_IOS
            if(os_proc_available_memory()<need+96ULL*1024*1024)continue;
#endif
            auto desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:dest.pixelFormat
                width:dest.width height:dest.height mipmapped:NO];
            desc.storageMode=MTLStorageModePrivate;
            desc.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
            auto texture=[m.device newTextureWithDescriptor:desc];
            if(!texture || plan.bytes+texture.allocatedSize>budget) {b.matches=0;continue;}
            b.cached=texture;plan.bytes+=texture.allocatedSize;
        }
        if(b.cached.width!=dest.width || b.cached.height!=dest.height)continue;
        if(b.complete && b.complete->load()) {
            plan.skip[i]=1;
            saved+=dest.width*dest.height;
        } else {
            plan.write[i]=b.cached;
            b.complete=WMCompletedImage(command);
        }
        plan.read[i+1]=b.cached;
    }
    return saved;
}

// The opening layer is opaque and unchanged. Replay it and all subsequent
// draws inside the union of *both* old and new footprints. This also erases
// a hidden/moved object. Every unknown extent expands to a full refresh.
template<class Impl>
static uint64_t WMUpdateDamage(Impl& m,const uint8_t* uniforms,id<MTLCommandBuffer> command) {
    auto& plan=m.wmMobile;
    if(plan.outputs.empty())return 0;
    size_t first=plan.outputs.front(),w=m.scene_output_target.width,h=m.scene_output_target.height;
    bool eligible=plan.staticOpening && uniforms && m.pending_target_clears.empty() && plan.outputs.size()>1 &&
        m.scene_output_target.pixelFormat==MTLPixelFormatRGBA8Unorm &&
        m.passClears(first) && m.passOverwritesTarget(first,m.scene_output_target,uniforms);
    WMPixelBox now{};
    uint64_t culled=0;
    for(auto i:plan.outputs) {
        if(m.descriptions[i].samples!=1 || (i!=first &&
           m.descriptions[i].load_action!=MetalLoadAction::Load) ||
           (i<m.static_skip.size() && m.static_skip[i]))eligible=false;
        if(i==first && eligible)continue;
        if(!m.passDraws(i))continue;
        auto box=WMDrawExtent(m,i,uniforms);
        if(box.empty() && m.descriptions[i].load_action==MetalLoadAction::Load) {plan.culled[i]=1;++culled;}
        now.include(box);
    }
    wmPassMetrics[2].store(culled);
    plan.damage={};
    auto area=now;
    area.include(plan.previous);
    plan.previous=now;
    if(!eligible || (!now.empty() && now.r==w && now.b==h && !now.x && !now.y)) {
        plan.presented.reset();return 0;
    }
    const auto& p=m.prepared[first];
    auto image=m.images.find(m.descriptions[first].texture_keys[0]);
    if(image==m.images.end() || image->second.size()!=1 || !image->second.front()) {
        plan.presented.reset();return 0;
    }
    auto src=image->second.front();
    const auto* data=uniforms+p.uniform_offset;
    bool retained=plan.presented && plan.presented->load() && src==plan.backgroundSource &&
        plan.background.size()==p.uniform_size && (!p.uniform_size || !std::memcmp(plan.background.data(),data,p.uniform_size));
    plan.backgroundSource=src;
    plan.background.assign(data,data+p.uniform_size);
    plan.presented=WMCompletedImage(command);
    if(!retained || area.empty() || (area.r-area.x)*(area.b-area.y)*4>=w*h*3)return 0;
    plan.damage={area.x,area.y,area.r-area.x,area.b-area.y};
    return w*h-plan.damage.width*plan.damage.height;
}

template<class Impl>
static void WMPrepareMobileFrame(Impl& m,const Scene& scene,const uint8_t* uniforms,id<MTLCommandBuffer> command) {
    for(auto& value:wmPassMetrics)value.store(0,std::memory_order_relaxed);
    auto& p=m.wmMobile;
    if(!p.planned)WMPlanMobilePasses(m,scene);
    if(!p.simple)return;
    std::fill(p.skip.begin(),p.skip.end(),0);
    std::fill(p.culled.begin(),p.culled.end(),0);
    std::fill(p.read.begin(),p.read.end(),nil);
    std::fill(p.write.begin(),p.write.end(),nil);
    wmPassMetrics[0].store(WMReuseBases(m,uniforms,command));
    for(const auto& c:p.crops)WMApplyCrop(m,c,uniforms);
    wmPassMetrics[1].store(WMUpdateDamage(m,uniforms,command));
    wmPassMetrics[3].store(p.bytes);
}
