#pragma once
#include "WPPuppetPhysics.hpp"
#include <algorithm>
#include <cmath>

namespace wallpaper {
// Guarantee visible intermediate poses on slow displays, without slowing
// scene clocks, authored animation, audio or unrelated puppet instances.
inline double WMResponseStep(double elapsed, unsigned& remaining) noexcept {
    if (!remaining || elapsed<=0) return elapsed;
    --remaining;
    return std::min(elapsed, 1.0/30.0);
}

// A slow display must not turn a spring's velocity damping into a hard
// stop. Reuse the engine solver at its reference cadence. A script or
// parent transform is applied once, never as a fresh kick on each substep.
inline PhysicsMatrix WMAdvanceBone(const WPPuppet::BoneSimulation& sim, BonePhysicsState& state,
    const PhysicsMatrix& current, const PhysicsMatrix& previous, double scale, double elapsed) noexcept {
    using S = WPPuppet::BoneSimulation;
    const double dt = std::isfinite(elapsed) ? std::clamp(elapsed,0.0,0.25) : 0;
    if (dt <= 1.0/50 || !(sim.flags & S::kSpring) || (sim.flags & S::kRigid))
        return StepBonePhysics(sim,state,current,previous,scale,dt);
    const int count = std::clamp(static_cast<int>(std::lround(dt*60)),2,15);
    PhysicsMatrix prior = previous;
    PhysicsMatrix offset{};
    for (int step=0;step<count;++step) {
        offset = StepBonePhysics(sim,state,current,prior,scale,dt/count);
        if (step+1==count) break;
        // Column-major affine world * local offset. Only the last displayed
        // world matrix is available; hold the base pose over this interval.
        for (int c=0;c<4;++c) {
            for (int r=0;r<3;++r)
                prior[4*c+r] = current[r]*offset[4*c] + current[4+r]*offset[4*c+1] +
                               current[8+r]*offset[4*c+2] + (c==3 ? current[12+r] : 0);
            prior[4*c+3] = (c==3 ? 1. : 0.);
        }
    }
    return offset;
}
}
