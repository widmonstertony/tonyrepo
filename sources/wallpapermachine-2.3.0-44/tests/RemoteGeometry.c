#include "../daemon/WMRemoteGeometry.h"
#include <assert.h>
#include <stdio.h>
static void check(CGFloat width, CGFloat height, CGFloat scale) {
    WMRemoteGeometry geometry = WMRemoteGeometryForDisplay(CGSizeMake(width, height), scale);
    assert(geometry.bounds.width * geometry.contentsScale == width * scale);
    assert(geometry.bounds.height * geometry.contentsScale == height * scale);
    if (scale == 3) {
        assert(geometry.contentsScale == 1);
        assert(geometry.bounds.width == width * 3);
        assert(geometry.bounds.height == height * 3);
        assert(fabs(width / geometry.bounds.width * scale - 1) < 1e-6);
        assert(fabs(height / geometry.bounds.height * scale - 1) < 1e-6);
    } else {
        assert(geometry.bounds.width == width && geometry.bounds.height == height);
    }
}
int main(void) {
    check(375,812,3);
    check(812,375,3);
    check(430,932,3);
    check(1366,1024,2);
    check(768,1024,2);
    puts("PASS remote pixel mapping, rotation and unchanged 2x layout");
}
