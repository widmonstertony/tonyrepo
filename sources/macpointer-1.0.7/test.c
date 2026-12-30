#include "src/MPOrientation.h"
#include <assert.h>
int main(void) {
    assert(MPCompensation(1,0,0,1)==0);
    assert(MPCompensation(0,2,-3,0)==-1);
    assert(MPCompensation(0,-2,3,0)==1);
    assert(MPCompensation(-2,0,0,-3)==2);
    assert(MPCompensation(0,0,0,0)==0);
    for(int i=0;i<4;i++){
        double a=i*M_PI_2;
        int q=MPCompensation(cos(a),sin(a),-sin(a),cos(a));
        assert(fabs(cos(a+q*M_PI_2)-1)<1e-10);
        assert(fabs(sin(a+q*M_PI_2))<1e-10);
    }
}
#include "src/MPHost.h"
__attribute__((constructor)) static void checkHost(void){
    uint32_t a=MPHostComponent(5381,"active"),b=MPHostComponent(5381,"preview");
    assert(a!=b && !MPExcluded(a,0,0));
    assert(!MPExcluded(a,b,a) && MPExcluded(b,b,a));
    assert(!MPExcluded(a,a,a) && !MPExcluded(b,b,0));
}
__attribute__((constructor)) static void checkMask(void) {
    for(unsigned k=0;k<32;k++) {
        bool on=k&1, def=k&2, protected=k&4, native=k&8, feedback=k&16;
        bool result=MPMayMask(on,def,protected,native,feedback);
        if (protected || !on || !def) assert(!result);
        else assert(result==(native||feedback));
    }
}
