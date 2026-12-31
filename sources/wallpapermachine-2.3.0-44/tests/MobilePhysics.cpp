#include "Scene/Parse/WMMobilePhysics.hpp"
#include <cassert>
#include <cstdio>

using namespace wallpaper;
int main() {
    using Sim = WPPuppet::BoneSimulation;
    Sim sim;
    sim.flags = Sim::kSpring | Sim::kTranslation;
    sim.trans_stiffness=200;
    sim.trans_friction=20;
    sim.trans_inertia=.7;
    sim.trans_max=200;
    const PhysicsMatrix identity{1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1};
    for (double hz : {120.,60.,30.,20.,15.,14.,12.,10.,6.,4.}) {
        BonePhysicsState actual{}, reference{};
        PhysicsMatrix base=identity, expected=identity;
        base[13]=expected[13]=70;
        for (int frame=0;frame<120;++frame) {
            base=WMAdvanceBone(sim,actual,identity,base,1,1/hz);
            int steps=std::max(1,(int)std::lround(60/hz));
            for (int j=0;j<steps;++j)
                expected=StepBonePhysics(sim,reference,identity,expected,1,(1/hz)/steps);
            assert(std::abs(base[13]-expected[13])<1e-6);
            assert(std::abs(base[13])<70);
            if (hz==14 && frame==0) assert(base[13]>25 && base[13]<35);
        }
        assert(std::abs(base[13])<.01);
    }
    for (double hz : {4.,6.,8.,12.,15.,30.,60.}) {
        unsigned remaining=4;
        BonePhysicsState state{};
        PhysicsMatrix base=identity;
        base[13]=70;
        for (int i=0;i<4;++i) {
            base=WMAdvanceBone(sim,state,identity,base,1,WMResponseStep(1/hz,remaining));
            assert(base[13]>9);
        }
        assert(WMResponseStep(1/hz,remaining)==1/hz);
    }
    std::puts("PASS variable frame rate spring response (4 to 120 Hz)");
}
