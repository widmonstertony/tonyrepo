#include "../engine/WMFrameBudget.hpp"
#include <cassert>
#include <cstdio>
int main() {
    assert(WMEffectScale(1,false,2048,2048)==1);
    assert(WMEffectScale(1,true,512,512)==1);
    assert(WMEffectScale(1,true,4096,256)==1);
    assert(WMEffectScale(1,true,2048,1860)==0.75);
    assert(WMEffectScale(.5,true,4096,4096)==.5);
    std::puts("PASS effect budget and manual render scale");
}
