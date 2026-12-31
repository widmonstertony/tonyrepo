// A skinned mesh can span the entire texture but read only a fraction of
// it. Geometry motion changes projected coordinates, never the stock UVs.
// Keep a conservative cover of indexed triangles on a 64x64 grid.
struct WMUVGrid {
    std::array<uint64_t,64> rows{};
    // Project every out-of-range interval onto its possible addressed
    // texels. Include repeat, mirror and clamp without enlarging unrelated
    // triangles in the interior of the image.
    static uint64_t interval(double lo,double hi) {
        int l=int(std::floor(64*lo)),r=int(std::floor(64*hi));
        auto range=[](int x,int y) {return (~uint64_t(0)<<x) & (~uint64_t(0)>>(63-y));};
        auto result=range(std::clamp(l,0,63),std::clamp(r,0,63));
        if(l<0)result|=range(64+l,63)|range(0,-1-l);
        if(r>63)result|=range(0,r-64)|range(127-r,63);
        return result;
    }
    bool add(double u0,double v0,double u1,double v1) {
        if(!(u0>=-.125 && v0>=-.125 && u1<=1.125 && v1<=1.125 && u0<=u1 && v0<=v1))return false;
        auto bits=interval(u0,u1);
        for(auto lines=interval(v0,v1);lines;lines&=lines-1)rows[std::countr_zero(lines)]|=bits;
        return true;
    }

    // Intersect a triangle with each horizontal grid strip. Its extrema
    // lie at a vertex or an edge crossing a strip boundary. Fold the
    // interval only after clipping so wrap seams stay covered.
    bool triangle(const float (&uv)[3][2]) {
        double l=1.125,r=-.125,t=1.125,b=-.125;
        for(const auto& v:uv) {
            if(!(v[0]>=-.125 && v[0]<=1.125 && v[1]>=-.125 && v[1]<=1.125))return false;
            l=std::min(l,double(v[0]));r=std::max(r,double(v[0]));
            t=std::min(t,double(v[1]));b=std::max(b,double(v[1]));
        }
        const int top=int(std::floor(t*64)), bottom=int(std::floor(b*64));
        if(top==bottom || r-l<=1./64)return add(l,t,r,b);
        for(int y=top;y<=bottom;y++) {
            const double lo=y/64.,hi=(y+1)/64.;
            double left=INFINITY,right=-INFINITY;
            for(int i=0;i<3;i++) {
                const float *a=uv[i],*z=uv[(i+1)%3];
                if(a[1]>z[1])std::swap(a,z);
                if(a[1]>hi || z[1]<lo)continue;
                auto include=[&](double x){left=std::min(left,x);right=std::max(right,x);};
                auto cross=[&](double v){
                    return a[0]+(v-a[1])/(double(z[1])-a[1])*(double(z[0])-a[0]);
                };
                include(a[1]>=lo?a[0]:cross(lo));
                include(z[1]<=hi?z[0]:cross(hi));
            }
            if(left>right)return false;
            const auto mask=interval(std::max(l,left-1e-8),std::min(r,right+1e-8));
            for(auto lines=interval(lo,lo);lines;lines&=lines-1)
                rows[std::countr_zero(lines)]|=mask;
        }
        return true;
    }

    // Pad from the original cover, not a previously rounded rectangle.
    // Include the opposite edge for repeat, and the incident edge for
    // clamp/mirror. Quantization to even pixel boundaries protects quads.
    static std::array<int,2> padding(size_t w,size_t h,double extra) {
        if(w<256 || h<256 || w>16384 || h>16384 || !(extra>=0 && extra<.45))return {};
        return {int(std::ceil(64*(extra+2./w))),int(std::ceil(64*(extra+2./h)))};
    }
    size_t regions(size_t w,size_t h,std::array<int,2> pad,std::vector<MTLScissorRect>& out) const {
        out.clear();
        auto [xpad,ypad]=pad;
        if(xpad<=0 || ypad<=0 || xpad>=32 || ypad>=32)return 0;
        std::array<uint64_t,64> cover{};
        for(int y=0;y<64;y++) {
            uint64_t bits=rows[y];
            if(!bits)continue;
            for(int k=1;k<=xpad;k++)
                bits|=std::rotl(rows[y],k)|std::rotr(rows[y],k);
            for(int j=-ypad;j<=ypad;j++)cover[(y+j+64)%64]|=bits;
        }
        auto edge=[](int i,size_t side){return i==64?side:(i*side/64)&~size_t(1);};
        // Split the rows into bands. A fragmented outline can spend more
        // time setting scissors than sampling pixels. Minimize covered cells
        // plus a small per-draw cost over the 64 possible band boundaries.
        // Each candidate is a union, so it can only add coverage. The plan
        // is reused while the mesh, target and displacement are unchanged.
        constexpr unsigned drawCost=7;
        std::array<unsigned,65> cost{};
        std::array<int,64> next{};
        for(int y=63;y>=0;--y) {
            uint64_t bits=0;
            cost[y]=~0u;
            for(int end=y+1;end<=64;end++) {
                bits|=cover[end-1];
                unsigned area=std::popcount(bits)*(end-y);
                unsigned draws=std::popcount(bits & ~(bits<<1));
                unsigned total=area+drawCost*draws+cost[end];
                if(total<=cost[y]){cost[y]=total;next[y]=end;}
            }
        }
        size_t area=0;
        std::array<int,64> last;
        last.fill(-1);
        for(int y=0;y<64;) {
            int end=next[y];
            uint64_t bits=0;
            for(int j=y;j<end;j++)bits|=cover[j];
            while(bits) {
                int l=std::countr_zero(bits);
                int r=l+std::countr_one(bits>>l);
                bits=r==64 ? 0 : bits&(~uint64_t(0)<<r);
                auto x=edge(l,w),top=edge(y,h);
                MTLScissorRect rect{x,top,edge(r,w)-x,edge(end,h)-top};
                area+=rect.width*rect.height;
                if(area*100>=w*h*85){out.clear();return 0;}
                if(last[l]>=0) {
                    auto& prior=out[size_t(last[l])];
                    if(prior.y+prior.height==top && prior.width==rect.width) {
                        prior.height+=rect.height;
                        continue;
                    }
                }
                if(out.size()>=48){out.clear();return 0;}
                last[l]=int(out.size());
                out.push_back(rect);
            }
            y=end;
        }
        return area ? w*h-area : 0;
    }
};

struct WMUVChain {
    size_t first,last;
    WMUVGrid grid;
    std::vector<uint64_t> signatures;
};
struct WMUVPlan {
    std::vector<WMUVChain> chains;
    struct Pass {
        std::vector<MTLScissorRect> pieces;
        size_t width=0,height=0,skipped=0;
        bool active=false;
        std::array<int,2> padding{};
        size_t update(const WMUVGrid& grid,size_t w,size_t h,double extra) {
            // Animated uniforms can move every tick without crossing a
            // cell boundary. Keep the exact plan until coverage changes.
            auto pad=WMUVGrid::padding(w,h,extra);
            if(width!=w || height!=h || padding!=pad) {
                skipped=grid.regions(w,h,pad,pieces);
                width=w;height=h;padding=pad;
            }
            active=skipped>0;
            return skipped;
        }
    };
    std::vector<Pass> regions;
};

template<class Pass>
static bool WMIndexedCover(const Pass& p,WMUVGrid& grid) {
    if(!p.program || p.dynamic_mesh || p.vertex_buffers.size()!=1 ||
       !p.vertex_buffers[0] || p.vertex_buffers[0].storageMode==MTLStorageModePrivate || !p.index_buffer || !p.draw_ranges.empty() ||
       p.index_count<3 || p.index_count%3 || p.index_count>600000 ||
       p.index_buffer.storageMode==MTLStorageModePrivate || !p.sprites.empty())return false;
    auto sig=WMProgramSignature(p.program->stages);
    if(sig!=0x1478d0f1a84c2d2ULL && sig!=0x9386573af4ab1f85ULL)return false;
    size_t stride=0;
    auto vertices=WMStaticVertices(p,stride);
    auto idx=static_cast<const uint8_t*>(p.index_buffer.contents);
    size_t bytes=p.index_type==MTLIndexTypeUInt32?4:2;
    if(!vertices || !idx || p.index_element_size!=bytes || p.index_count>p.index_buffer.length/bytes)return false;
    for(size_t t=0;t<p.index_count;t+=3) {
        float triangle[3][2];
        for(size_t i=t;i<t+3;i++) {
            uint32_t vertex=0;
            std::memcpy(&vertex,idx+i*bytes,bytes);
            if(vertex>=p.vertex_count)return false;
            std::memcpy(triangle[i-t],vertices+vertex*stride+p.vertex_descriptor.attributes[1].offset,sizeof triangle[0]);
        }
        if(!grid.triangle(triangle))return false;
    }
    return true;
}

constexpr uint64_t wmUVReveal=0x7eed79368852d0ebULL, wmUVFlow=0x90ed824104228731ULL;
template<class Impl>
static void WMPlanUV(Impl& m) {
    auto& plan=m.wmUV;
    plan={};
    const auto& ds=m.descriptions;
    plan.regions.resize(ds.size());
    // Start from the closed, single-sample, non-feedback chains already
    // proved independent by the mobile pass planner.
    for(const auto& base:m.wmMobile.bases) {
        auto start=base.first;
        if(m.wmRects[start].width)continue;
        const auto& a=ds[start].target_key;
        const auto& b=ds[start+1].target_key;
        if(m.pinned_target_keys.contains(a) || m.pinned_target_keys.contains(b))continue;
        WMUVChain c{start,start};
        bool valid=true;
        for(size_t j=start+1;j<ds.size() && (ds[j].target_key==a || ds[j].target_key==b);++j) {
            auto& p=m.prepared[j];
            if(!WMUnitQuad(p) || p.sprites.size() || ds[j].texture_keys.size()<2) {valid=false;break;}
            auto id=WMProgramSignature(p.program->stages);
            if(id!=wmUVFlow && id!=wmFoliage && id!=wmWater && id!=wmUVReveal){valid=false;break;}
            const auto& mask=ds[j].texture_keys[1];
            auto it=m.images.find(mask);
            if(it==m.images.end() || it->second.size()!=1 || m.video.owns(mask) ||
               m.runtime_image_rings.contains(mask)) {valid=false;break;}
            auto fmt=it->second[0].pixelFormat;
            if(fmt!=MTLPixelFormatR8Unorm && fmt!=MTLPixelFormatRG8Unorm &&
               fmt!=MTLPixelFormatRGBA8Unorm && fmt!=MTLPixelFormatBGRA8Unorm){valid=false;break;}
            c.signatures.push_back(id);
            c.last=j;
        }
        if(!valid || c.last<start+2) continue;
        const auto& key=ds[c.last].target_key;
        bool read=false;
        for(size_t j=c.last+1;j<ds.size() && valid;j++) {
            auto& d=ds[j];
            for(const auto& k:d.cover_keys)if(k==key)valid=false;
            for(size_t slot=0;slot<d.texture_keys.size();slot++) {
                if(d.texture_keys[slot]!=key)continue;
                if(slot || d.samples!=1 || !WMIndexedCover(m.prepared[j],c.grid)){valid=false;break;}
                read=true;
            }
        }
        if(read && valid)plan.chains.push_back(std::move(c));
    }
}

template<class Pass>
static double WMUVOffset(const Pass& p,const uint8_t* uniforms,uint64_t sig) {
    auto get=[&](const char* name,float* data,size_t n=1) {
        auto s=p.reflection.member(name);
        if(!s || s->size<n*4 || s->offset+n*4>p.uniform_size)return false;
        std::memcpy(data,uniforms+p.uniform_offset+s->offset,n*4);
        for(size_t i=0;i<n;i++)if(!std::isfinite(data[i]))return false;
        return true;
    };
    float a[16],amp;
    if(!get("g_ModelViewProjectionMatrix",a,16) || a[0]!=1 || a[5]!=1 || a[15]!=1 ||
       a[1]!=0 || a[4]!=0 || a[3]!=0 || a[7]!=0 || a[12]!=0 || a[13]!=0)return 1;
    // Reveal changes the colour but reads the preceding surface at the
    // original UV. Only its secondary sprite follows the pointer.
    if(sig==wmUVReveal)return 0;
    if(!get(sig==wmUVFlow?"g_Amp":"g_Strength",&amp))return 1;
    if(sig==wmUVFlow || sig==wmWater)return 1.01*amp*amp;
    float ratio,res[4],power;
    if(sig!=wmFoliage || !get("g_Power",&power) || power<=0 || power>32 ||
       !get("g_Ratio",&ratio) || !get("g_Texture0Resolution",res,4) || res[3]<=0)return 1;
    double aspect=double(res[2])/res[3]*ratio;
    if(aspect<.001 || aspect>1000)return 1;
    return .021*amp*amp*(aspect+1/aspect);
}

template<class Impl>
static uint64_t WMUpdateUV(Impl& m,const uint8_t* uniforms) {
    uint64_t saved=0;
    auto& plan=m.wmUV;
    for(const auto& c:plan.chains) {
        for(size_t j=c.first;j<=c.last;++j)plan.regions[j].active=false;
        if(!uniforms || m.wmRects[c.first].width)continue;
        auto tex=m.pass_targets[c.last];
        size_t w=tex.width,h=tex.height;
        if(w*h<524288)continue;
        double pad=4./std::min(w,h);
        double extra=pad;
        // WMPlanUV rejects pinned targets. On a cache miss the private
        // opener is ordinary scratch, so its reader's UV proof applies too.
        const bool retained=m.wmMobile.compareIndex==c.first || m.wmMobile.skip[c.first] || m.wmMobile.write[c.first];
        const size_t stop=c.first+size_t(retained);
        for(size_t j=c.last+1;j-- > stop;) {
            auto t=m.pass_targets[j];
            if(!t || t.width!=w || t.height!=h || t.mipmapLevelCount!=1 ||
               t.pixelFormat!=MTLPixelFormatRGBA8Unorm || m.wmRects[j].width ||
               !m.passDraws(j) || (j<m.static_skip.size() && m.static_skip[j]) ||
               !m.passOverwritesTarget(j,t,uniforms))break;
            auto cut=plan.regions[j].update(c.grid,w,h,extra);
            if(!cut)break;
            m.wmRects[j]={0,0,w,h};
            saved+=cut;
            if(j>stop)extra+=pad+WMUVOffset(m.prepared[j],uniforms,c.signatures[j-c.first-1]);
        }
    }
    wmSkippedTexels.fetch_add(saved,std::memory_order_relaxed);
    return saved;
}
