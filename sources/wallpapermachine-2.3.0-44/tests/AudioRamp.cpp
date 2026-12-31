#include "../engine/WMOutputRamp.hpp"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <vector>

// A constant input makes any discontinuity at the output boundary measurable.
int main() {
    WMOutputRamp ramp;
    unsigned passes=0;
    for (unsigned rate: {8000u,44100u,48000u,96000u})
    for (unsigned chunk: {64u,128u,256u,512u,1024u})
    for (unsigned channels: {1u,2u})
    for (unsigned onset: {0u,1u,3u,40u}) {
        ramp.start(rate);
        assert(!ramp.drained());
        float last=0;
        unsigned length=(rate*18+999)/1000;
        std::vector<float> block(chunk*channels);
        auto submit=[&](bool down) {
            for (unsigned i=0;i<block.size();++i)
                block[i]=(i%channels) ? -0.5f : 1.f;
            ramp.process(block.data(),chunk,channels);
            for (unsigned i=0;i<chunk;++i) {
                const float sample=block[i*channels];
                assert(sample>=0 && sample<=1);
                if (channels==2) assert(block[i*channels+1]==-sample*0.5f);
                assert(down ? sample<=last : sample>=last);
                assert(std::abs(sample-last)<=1.51f/length);
                last=sample;
            }
        };
        for (unsigned i=0;i<onset;++i) submit(false);
        if (onset*chunk>length) assert(last==1);
        ramp.fadeOut();
        unsigned blocks=0;
        while (!ramp.drained()) {
            assert(++blocks<=2+length/chunk);
            float before=last;
            submit(true);
            if (ramp.drained()) assert(before==0 && last==0);
        }
        submit(true);
        assert(last==0);
        ++passes;
    }
    std::printf("PASS %u ramp boundaries, restart, early pause and silent tail\n",passes);
}
