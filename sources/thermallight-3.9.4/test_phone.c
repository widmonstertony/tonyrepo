#include "src/PhonePolicy.h"
#include <assert.h>
int main(void) {
    TPState state={0};
    assert(TPTransition(&state,1,1,0,0,.75)<0);
    for(int i=1;i<=3;i++) {
        assert(TPTransition(&state,1,1,0,i,.8)<0);
        assert(TPTransition(&state,1,1,0,2,.35)<0);
        assert(TPTransition(&state,1,1,0,0,.4)==.8);
        assert(TPTransition(&state,1,1,0,0,.4)<0);
    }
    for(int i=0;i<5;i++) {
        assert(TPTransition(&state,1,1,0,2,.8)<0);
        assert(TPTransition(&state,i!=0,i!=1,i==2,i==3?-1:0,i==4?NAN:.25)<0);
        assert(!state.pending);
    }
    assert(TPTransition(&state,1,1,0,2,.5)<0);
    assert(TPTransition(&state,1,1,0,0,.75)<0);
}
