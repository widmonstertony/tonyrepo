#include "../engine/WMPointerFrames.hpp"
#include <cassert>
#include <cstdio>
int main() {
    WMPointerFrames q;
    auto next=[&]{ return q.next(101,0,false); };
    auto down=[&](int x){ q.edge(x,1,1,true,true); };
    auto up=[&](int x){ q.edge(x,0,1,false,true); };
    down(1); up(1); down(2); up(2);
    for(unsigned x:{1u,2u}) {
        auto a=next(), b=next();
        assert(a.position==x && b.position==x && a.pressed && a.down && !a.released);
        assert(b.inside && !b.down && b.released && !b.pressed);
    }
    assert(!q.pending());
    down(3); q.move(4,1,true); q.move(5,1,true); up(5);
    assert(next().position==3);
    auto motion=next();
    assert(motion.position==5 && motion.down && !motion.pressed && !motion.released);
    assert(next().released);
    down(6); assert(next().pressed);
    q.cancel(7);
    auto cancel=next();
    assert(cancel.released && !cancel.inside && !q.pending());
    down(8); up(8); q.cancel(9); assert(!q.pending());
    for(int i=0;i<250;++i) {down(i);up(i);}
    int n=0;bool held=false;
    while(q.pending()) {auto a=next();assert(++n<=8);held=a.down;}
    assert(!held && n==8);
    down(40);assert(next().pressed);up(40);
    for (int i=41;i<=47;++i) {down(i);up(i);}
    auto first = next();
    assert(first.released && first.position==40);
    for (unsigned i=45;i<=47;++i) {
        auto a=next(),b=next();
        assert(a.pressed && b.released && a.position==i && b.position==i);
    }
    assert(!q.pending());
    down(1);q.reset();assert(!q.pending() && !next().down);
    using namespace std::chrono;
    const auto start = WMPointerFrames::Clock::now();
    down(52);up(52);
    assert(q.next(52,0,false,start).pressed);
    auto released=q.next(52,0,false,start+milliseconds(20));
    assert(released.released && !released.down && released.visual);
    auto hover=q.next(77,0,false,start+milliseconds(300));
    assert(hover.position==52 && hover.visual && hover.inside && hover.hovering && !hover.down && !hover.pressed && !hover.released);
    assert(q.next(52,0,false,start+milliseconds(1200)).inside);
    auto leave=q.next(52,0,false,start+milliseconds(1420));
    assert(!leave.visual && !leave.inside && !leave.down && !leave.released);
    down(53);up(53);next();next();down(54);
    auto replaced=next();
    assert(replaced.pressed && !replaced.hovering && replaced.position==54);
    q.cancel(54);assert(!next().inside);
    down(54);up(54);next();next();q.cancel(54);
    assert(!next().visual);
    down(55);up(55);next();next();q.reset();
    assert(!next().visual);
    std::puts("PASS rapid taps, drag, cancel, pause, overflow, scene switch");
}
