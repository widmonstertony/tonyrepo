#include "WMParticleSource.hpp"
#include <cassert>
#include <iostream>
int main() {
    using wallpaper::WMParticleSource;
    std::string decl = "metal::float4 f_ComputeParticleProjectedPosition_1(thread float& nearFade_1);\n";
    std::string call = "    metal::float4 z = f_ComputeParticleProjectedPosition_1(a - b, v.v_TexCoord.z, global);";
    std::string body = decl+call+"\n"+call;
    auto result=WMParticleSource(body);
    assert(result.starts_with(decl));
    assert(result.find("a - b, wmNearFadeTmp0, global);")!=std::string::npos);
    assert(result.ends_with("v.v_TexCoord.z = wmNearFadeTmp1;"));
    assert(WMParticleSource(result)==result);
    assert(WMParticleSource("//"+call)=="//"+call);
    assert(WMParticleSource("other(a, v.v_TexCoord.z, b);")=="other(a, v.v_TexCoord.z, b);");
    std::cout << "Particle inout tests passed\n";
}
