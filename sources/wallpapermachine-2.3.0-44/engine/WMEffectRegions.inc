// A static mesh only reads UVs inside the hull of its vertices, even when
// bone transforms change every frame. Walk backwards through private
// distortion passes. Keep the original raster, UVs, samplers and shaders.
struct WMReadBox {
    double l=1,t=1,r=0,b=0;
    void grow(double x,double y) { l-=x; t-=y; r+=x; b+=y; }
    bool interior() const { return l>0 && t>0 && r<1 && b<1 && l<r && t<b; }
};

// Identity of the translated Metal programs, not of a scene or texture.
// Ignore ONLY the length of the bone array declarations. Unknown programs,
// a different shader compiler or an author-edited shader take the full path.
static uint64_t WMProgramSignature(const std::vector<SceneMetalStage>& stages) {
    uint64_t h=0xcbf29ce484222325ULL;
    for(const auto& stage:stages) {
        const auto& s=stage.source;
        for(size_t i=0;i<s.size();++i) {
            if (s[i]=='[' && i>=5 && s.compare(i-5,5,"inner")==0) {
                size_t j=i+1;
                while(j<s.size() && s[j]>='0' && s[j]<='9') ++j;
                if(j<s.size() && s[j]==']' && j>i+1 && j+1<s.size() && s[j+1]==';') {
                    h=(h^uint64_t('['))*1099511628211ULL;
                    i=j;
                }
            }
            h=(h^uint8_t(s[i]))*1099511628211ULL;
        }
    }
    return h;
}

struct WMEffectChain { size_t first,last; WMReadBox area; };

template<class Pass>
static const uint8_t* WMStaticVertices(const Pass& p, size_t& stride) {
    if (p.dynamic_mesh || p.vertex_buffers.size()!=1 || !p.vertex_count ||
        !p.vertex_descriptor || !p.vertex_buffers[0]) return nullptr;
    auto uv=p.vertex_descriptor.attributes[1], pos=p.vertex_descriptor.attributes[0];
    if (uv.format!=MTLVertexFormatFloat2 || pos.format!=MTLVertexFormatFloat3 ||
        uv.offset>128 || pos.offset || pos.bufferIndex!=uv.bufferIndex ||
        uv.bufferIndex!=p.vertex_buffer_slots[0]) return nullptr;
    stride=p.vertex_descriptor.layouts[uv.bufferIndex].stride;
    if(stride<24 || uv.offset+8>stride || p.vertex_count>p.vertex_buffers[0].length/stride) return nullptr;
    return static_cast<const uint8_t*>(p.vertex_buffers[0].contents);
}

template<class Pass>
static bool WMCollectUV(const Pass& p,WMReadBox& box) {
    if(!p.program) return false;
    const auto id=WMProgramSignature(p.program->stages);
    // Stock genericimage2 skinned mesh, with and without bone alpha.
    if(id!=0x1478d0f1a84c2d2ULL && id!=0x9386573af4ab1f85ULL) return false;
    size_t stride=0;
    const auto* v=WMStaticVertices(p,stride);
    if(!v) return false;
    for(size_t i=0;i<p.vertex_count;++i) {
        float uv[2]; std::memcpy(uv,v+i*stride+p.vertex_descriptor.attributes[1].offset,sizeof uv);
        if (!std::isfinite(uv[0]) || !std::isfinite(uv[1])) return false;
        box.l=std::min(box.l,double(uv[0])); box.t=std::min(box.t,double(uv[1]));
        box.r=std::max(box.r,double(uv[0])); box.b=std::max(box.b,double(uv[1]));
    }
    return box.interior();
}

template<class Pass>
static bool WMUnitQuad(const Pass& p) {
    if(!p.program || !p.overwrite.candidate || !p.vertex_descriptor || p.vertex_descriptor.attributes[1].offset!=16 || p.vertex_count!=4) return false;
    size_t stride=0;
    const auto* v=WMStaticVertices(p,stride);
    if(!v) return false;
    for(size_t i=0;i<4;++i) {
        float a[6];std::memcpy(a,v+i*stride,sizeof a);
        if(std::abs(a[0])!=1 || std::abs(a[1])!=1 || a[2]!=0 ||
           a[4]!=(1+a[0])*0.5f || a[5]!=(1-a[1])*0.5f) return false;
    }
    return true;
}

template<class Pass>
static bool WMFlowQuad(const Pass& p) {
    return WMUnitQuad(p) && WMProgramSignature(p.program->stages)==0x90ed824104228731ULL;
}

template<class Impl>
static void WMPlanRegions(Impl& m,const Scene& scene) {
    m.wmChains.clear();
    m.wmRects.assign(m.prepared.size(),MTLScissorRect{});
    const auto& ds=m.descriptions;
    const auto allowed=[&](size_t i) {
        const auto& d=ds[i];
        auto rt=scene.FindRenderTarget(d.target_key);
        return rt && !rt->carriesPreviousFrame && !rt->has_mipmap &&
            d.target_key!=m.scene_output_key && d.samples==1 && !d.depth_only &&
            !d.generate_mipmaps && !d.scene_depth_attachment && !d.depth_write &&
            !d.depth_test && !d.reads_scene_depth && !m.prepared[i].fetch_reader;
    };
    for(auto [start,end]:PrivateEffectChains(ds,allowed)) {
        const auto& key=ds[end].target_key;
        bool ok=true;
        WMReadBox box;
        for(size_t j=start+1;j<=end && ok;++j) {
            const auto& keys=ds[j].texture_keys;
            ok=keys.size()>=2 && keys[0]==ds[j-1].target_key &&
               !scene.FindRenderTarget(keys[1]) && WMFlowQuad(m.prepared[j]);
        }
        for(size_t j=end+1;j<ds.size() && ok;++j) {
            const auto& d=ds[j];
            if(d.source_key==key) {ok=false;break;}
            for(size_t k=0;k<d.texture_keys.size();++k) {
                if(d.texture_keys[k]!=key) continue;
                if(k!=0 || !WMCollectUV(m.prepared[j],box)) {ok=false;break;}
            }
        }
        if(ok && box.interior()) m.wmChains.push_back({start,end,box});
    }
}

// Recheck all live uniform values and geometry assumptions before clipping.
// No temporal reuse: movement, input, script and physics still run as usual.
template<class Impl>
static void WMUpdateRegions(Impl& m,const uint8_t* uniforms) {
    std::fill(m.wmRects.begin(),m.wmRects.end(),MTLScissorRect{});
    uint64_t saved=0;
    for(const auto& c:m.wmChains) {
        WMReadBox box=c.area;
        bool valid=uniforms && m.execution_order.empty();
        for(size_t j=c.last; valid && j>=c.first;--j) {
            const auto& p=m.prepared[j];
            id<MTLTexture> tex=m.pass_targets[j];
            const size_t w=tex.width,h=tex.height;
            if(!w || !h || tex.pixelFormat!=MTLPixelFormatRGBA8Unorm ||
               w!=m.pass_targets[c.last].width || h!=m.pass_targets[c.last].height ||
               !m.passDraws(j) || (j<m.static_skip.size() && m.static_skip[j]) ||
               !m.passOverwritesTarget(j,tex,uniforms)) {valid=false; break;}
            box.grow(4.0/w,4.0/h); // filtering, quad derivatives, subpixel rounding
            if(!box.interior()) {valid=false;break;}
            const auto x=size_t(std::floor(w*box.l)),y=size_t(std::floor(h*box.t));
            m.wmRects[j]={x,y,size_t(std::ceil(w*box.r))-x,size_t(std::ceil(h*box.b))-y};
            if(j==c.first) break;
            auto amp=p.reflection.member("g_Amp");
            auto mat=p.reflection.member("g_ModelViewProjectionMatrix");
            if(!amp || !mat || amp->offset+4>p.uniform_size || mat->offset+64>p.uniform_size) {valid=false;break;}
            const auto* base=uniforms+p.uniform_offset;
            float strength,matrix[16];
            std::memcpy(&strength,base+amp->offset,4);
            std::memcpy(matrix,base+mat->offset,64);
            if(!std::isfinite(strength) || matrix[0]!=1 || matrix[5]!=1 || matrix[15]!=1 ||
                matrix[1]!=0 || matrix[4]!=0 || matrix[3]!=0 || matrix[7]!=0 ||
                matrix[12]!=0 || matrix[13]!=0) {valid=false;break;}
            // Stock shake: offset in [-1,1], unorm flow scaled by 2 about .498.
            const auto& mask=m.descriptions[j].texture_keys[1];
            const auto it=m.images.find(mask);
            if(it==m.images.end() || it->second.size()!=1 || (it->second[0].pixelFormat!=MTLPixelFormatRG8Unorm && it->second[0].pixelFormat!=MTLPixelFormatRGBA8Unorm && it->second[0].pixelFormat!=MTLPixelFormatBGRA8Unorm)) {valid=false;break;}
            const double delta=1.01*double(strength)*strength;
            box.grow(delta,delta);
        }
        for(size_t j=c.first;j<=c.last;++j) {
            auto& rect=m.wmRects[j];
            if(!valid) rect={};
            else saved+=m.pass_targets[j].width*m.pass_targets[j].height-rect.width*rect.height;
        }
    }
    wmSkippedTexels.store(saved,std::memory_order_relaxed);
}
