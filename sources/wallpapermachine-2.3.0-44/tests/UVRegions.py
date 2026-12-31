"""Conservative coverage and cache checks without a Workshop download."""
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

src=(Path(__file__).resolve().parents[1]/'engine/WMUVRegions.inc').read_text()
code=r'''
#include <algorithm>
#include <array>
#include <bit>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <random>
#include <vector>
struct MTLScissorRect { size_t x,y,width,height; };
''' + src[:src.index('template<class Pass>')] + r'''
static double address(double x,int mode) {
    if(mode==0)return std::clamp(x,0.,1.);
    if(mode==1)return x-std::floor(x);
    return 1-std::abs(1-(x-2*std::floor(x/2)));
}
int main() {
    WMUVGrid g;
    assert(!g.add(NAN,0,1,1) && !g.add(-1,0,1,1));
    assert(!g.add(0,.5,0,.25));
    std::mt19937 rng(12345);
    std::uniform_real_distribution<double> random(0,1);
    WMUVPlan::Pass cache;
    for(int trial=0;trial<512;trial++){
        WMUVGrid grid;
        double l=random(rng)*1.13-.11,t=random(rng)*1.13-.11;
        double w=random(rng)*.095,h=random(rng)*.095;
        assert(grid.add(l,t,l+w,t+h));
        assert(grid.add(.48,.61,.62,.68));
        size_t W=trial%2?1415:2048,H=trial%2?2047:1024;
        double pad=.005+random(rng)*.08;
        cache={};
        auto saved=cache.update(grid,W,H,pad);
        assert(saved && cache.active && !cache.pieces.empty());
        size_t area=0;
        for(auto& a:cache.pieces) {
            assert(a.width && a.height && a.x+a.width<=W && a.y+a.height<=H);
            area+=a.width*a.height;
            for(auto& b:cache.pieces)if(&a!=&b)
                assert(a.x+a.width<=b.x || b.x+b.width<=a.x ||
                       a.y+a.height<=b.y || b.y+b.height<=a.y);
        }
        assert(area+saved==W*H);
        for(int point=0;point<100;point++) {
            double u=l+w*random(rng),v=t+h*random(rng);
            double x=2*random(rng)-1,y=2*random(rng)-1;
            for(int mode=0;mode<3;++mode) {
                size_t i=std::min(W-1,size_t(W*address(u+pad*x,mode)));
                size_t j=std::min(H-1,size_t(H*address(v+pad*y,mode)));
                bool inside=false;
                for(auto& a:cache.pieces)
                    if(i>=a.x && j>=a.y && i<a.x+a.width && j<a.y+a.height)inside=true;
                assert(inside);
            }
        }
        cache.active=false;
        assert(cache.update(grid,W,H,pad)==saved && cache.active);
        assert(!cache.update(grid,W,H,.6) && !cache.active && cache.pieces.empty());
        assert(cache.update(grid,H,W,pad) && cache.active && cache.width==H);
        assert(!cache.update(grid,W,H,NAN) && !cache.active);
    }
    float invalid[3][2]={{0,0},{NAN,0},{0,1}};
    assert(!g.triangle(invalid));
    invalid[1][0]=1.25;
    assert(!g.triangle(invalid));
    size_t checks=0;
    for(int trial=0;trial<768;trial++){
        WMUVGrid mesh;
        float tri[3][2];
        for(auto& vertex:tri)for(float& a:vertex)a=float(random(rng)*1.25-.125);
        if(trial%5==0)tri[1][1]=tri[2][1];
        if(trial%7==0)tri[1][0]=tri[0][0];
        if(trial%11==0)tri[0][1]=float(trial%65)/64;
        if(trial%13==0)tri[0][0]=tri[1][0]=1.125;
        assert(mesh.triangle(tri));
        size_t W=trial%2?1415:2047,H=trial%2?2047:1861;
        double pad=.001+random(rng)*.065;
        cache={};
        if(!cache.update(mesh,W,H,pad))continue; // full draw
        for(int k=0;k<100;k++){
            double a=random(rng),b=random(rng)*(1-a);
            if(k<3){a=k==0;b=k==1;}
            auto point=[&](int axis){
                return a*tri[0][axis]+b*tri[1][axis]+(1-a-b)*tri[2][axis]
                    +pad*(2*random(rng)-1);
            };
            const auto u=point(0),v=point(1);
            for(int mode=0;mode<3;++mode){
                size_t x=std::min(W-1,size_t(W*address(u,mode)));
                size_t y=std::min(H-1,size_t(H*address(v,mode)));
                unsigned hits=0;
                for(const auto& r:cache.pieces)
                    hits+=x>=r.x && x<r.x+r.width && y>=r.y && y<r.y+r.height;
                assert(hits==1);++checks;
            }
        }
    }
    assert(checks>200000);
    printf("Triangle samples covered exactly once: %zu\n",checks);
    WMUVGrid full;
    assert(full.add(0,0,1,1));
    assert(!cache.update(full,1024,1024,0) && cache.pieces.empty());
    puts("PASS sparse UVs, 153600 addressed samples, no overlap, safe fallback, cache and resize");
}
'''
with TemporaryDirectory() as d:
    f=Path(d)/'test.cpp'
    f.write_text(code)
    subprocess.run(['clang++','-std=c++20','-O2','-fsanitize=address,undefined',f,'-o',f.with_suffix('')],check=True)
    subprocess.run([f.with_suffix('')],check=True)
