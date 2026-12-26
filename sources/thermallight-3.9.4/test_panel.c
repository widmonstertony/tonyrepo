#include "src/PanelReading.h"
#include <assert.h>
int main(void) {
    assert(fabs(TLPanelNits(674028,0)-674.028)<0.0001);
    assert(fabs(TLPanelNits(0,44173121)-674.028)<0.001);
    assert(TLPanelNits(650000,44173121)==650.);
    assert(TLPanelNits(NAN,INFINITY)==0.);
    assert(TLPanelNits(0,-1)==0.);
    assert(TLPanelNits(65536.*625,0)==0.);
}
