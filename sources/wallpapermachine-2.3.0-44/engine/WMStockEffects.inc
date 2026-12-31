// Optional equivalents for exact versions of the stock Metal programs.
// Work on a copy, preserving reflection, pipeline bindings and the source
// program used for bounds proofs. Unknown compiler output keeps its pipeline.
static bool WMStockVariant(std::vector<SceneMetalStage>& stages,uint64_t signature) {
    std::string *vertex=nullptr,*fragment=nullptr;
    for(auto& stage:stages) {
        if(stage.kind==SceneMetalStageKind::Fragment)fragment=&stage.source;
        if(stage.kind==SceneMetalStageKind::Vertex)vertex=&stage.source;
    }
    if(!vertex || !fragment || stages.size()!=2)return false;
    auto& f=*fragment;
    auto& v=*vertex;
    auto span=[](std::string& s,const char* begin,const char* end) {
        const auto l=s.find(begin);
        const auto r=s.find(end);
        if(l==std::string::npos || r==std::string::npos || r<=l ||
           s.find(begin,l+1)!=std::string::npos || s.find(end,r+1)!=std::string::npos)
            return std::string{};
        return s.substr(l,r-l);
    };
    auto edit=[](std::string& s,const std::string& from,const std::string& to) {
        auto i=s.find(from);
        if(from.empty() || i==std::string::npos || s.find(from,i+1)!=std::string::npos)return false;
        s.replace(i,from.size(),to);
        return true;
    };
    if(signature==0x90ed824104228731ULL) {
        // This variant has no audio or flow-phase texture. Speed, time,
        // friction and bounds are uniform. Evaluate the original expression
        // once per vertex; the sampled flow map is still fully per pixel.
        auto phase=span(f,"    float _e43 = global.g_Speed;","    metal::float2 _e100 = flowMask;");
        if(phase.empty())return false;
        const auto insertion=v.find("    v_Bounds.y = 1.0 / (_e62.y - _e64.x);");
        if(insertion==std::string::npos)return false;
        auto at=v.find('\n',insertion);
        if(at==std::string::npos)return false;
        v.insert(at,R"(
    {
        float flowPhase=0.0, offset=0.0, time=0.0, base=0.0;
        metal::float2 v_Bounds_1=v_Bounds;
)"+phase+R"(
        v_Bounds=metal::float2((_e95 * _e96) * _e98, 0.0);
    })");
        const std::string smooth="metal::float2 v_Bounds [[user(loc1), center_perspective]];";
        const std::string flat="metal::float2 v_Bounds [[user(loc1), flat]];";
        return edit(v,smooth,flat) && edit(f,smooth,flat) &&
            edit(f,phase,"") && edit(f,"((_e95 * _e96) * _e98) * _e100","v_Bounds_1.x * _e100");
    }
    if(signature==wmFoliage) {
        // A zero-amplitude fragment has zero displacement. Leave all
        // implicit-derivative texture reads outside divergent control flow.
        auto trig=span(f,"    metal::float3 _e52 = noise;","    metal::float4 _e129 = v_TexCoordNoise_1;");
        return edit(f,trig,"    if (amp != 0.0) {\n"+trig+"    }\n");
    }
    if(signature==0xd13f5a0c9216596fULL) {
        // No derivative-producing operation inside this interval. Preserve
        // the final sample (including its derivatives across mask edges).
        auto wave=span(f,"    metal::float2 _e35 = texCoord;","    metal::float2 _e87 = texCoord;");
        return edit(f,wave,"    if (mask != 0.0) {\n"+wave+"    }\n");
    }
    if(signature==0xea37b6b59af05883ULL || signature==0x1fa5507e5282ecfaULL) {
        auto normals=span(f,"    metal::float4 _e44 = v_TexCoordRipple_1;","    metal::float2 _e97 = texCoord;");
        auto active=normals;
        if(!edit(active,"_e44.xy);","_e44.xy, metal::gradient2d(wmDx.xy, wmDy.xy));") ||
           !edit(active,"_e56.zw);","_e56.zw, metal::gradient2d(wmDx.zw, wmDy.zw));"))return false;
        return edit(f,normals,R"(
    auto wmDx=metal::dfdx(v_TexCoordRipple_1);
    auto wmDy=metal::dfdy(v_TexCoordRipple_1);
    if (mask != 0.0) {
)"+active+"    }\n");
    }
    if(signature==wmWater) {
        // Snapshot gradients before branching, so even at mask boundaries
        // the two normal-map taps retain their original filtering and LOD.
        auto normals=span(f,"    metal::float4 _e48 = rippleCoords;","    metal::float2 _e101 = texCoord;");
        auto active=normals;
        if(!edit(active,"_e48.xy);","_e48.xy, metal::gradient2d(wmDx.xy, wmDy.xy));") ||
           !edit(active,"_e60.zw);","_e60.zw, metal::gradient2d(wmDx.zw, wmDy.zw));")) return false;
        return edit(f,normals,R"(
    auto wmDx=metal::dfdx(rippleCoords);
    auto wmDy=metal::dfdy(rippleCoords);
    if (mask != 0.0) {
)"+active+"    }\n");
    }
    return false;
}
