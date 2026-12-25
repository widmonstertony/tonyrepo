#include "src/WindowBoostPolicy.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    unsigned cases = 0;

    // 1. Device classification (A10X vs M2)
    assert(WBIsLegacyNonMDevice("iPad7,2") == true);
    assert(WBIsLegacyNonMDevice("iPad8,1") == true);
    assert(WBIsLegacyNonMDevice("iPad14,6") == false);
    assert(WBIsLegacyNonMDevice("iPad13,8") == false);
    WBConfig a10x = WBDefaultConfig("iPad7,2");
    assert(a10x.unlock_stage_manager == true && a10x.max_windows == 6);
    WBConfig m2 = WBDefaultConfig("iPad14,6");
    assert(m2.unlock_stage_manager == false && m2.max_windows == 8);
    cases += 6;

    // 2. Clamping & VirtualMac protection
    WBConfig c = WBNormalizeConfig((WBConfig){.max_windows = 2});
    assert(c.max_windows == 4);
    c = WBNormalizeConfig((WBConfig){.max_windows = 99});
    assert(c.max_windows == 12);
    assert(WBShouldHideOverlayForBundle("com.mac.virtual", true) == true);
    assert(WBShouldHideOverlayForBundle("com.mac.virtual", false) == false);
    assert(WBShouldHideOverlayForBundle("com.apple.mobilesafari", true) == false);
    // Prologue stub guard: reject tail-call `b _internal` (0x14000123), allow normal PAC/STP
    assert(WBIsSafeHookPrologue(0x14000123U, 0xD503201FU) == false);
    assert(WBIsSafeHookPrologue(0xD503237FU, 0xA9BD7BFDU) == true);
    assert(a10x.status_app_label == false && m2.status_app_label == false);
    cases += 8;

    // 3. MobileGestalt Stage Manager keys
    assert(WBIsChamoisCapabilityKey("nVh/gwNpy7Jv1NOk00CMrw", false) == true);
    assert(WBIsChamoisCapabilityKey("DeviceSupportsChamois", false) == true);
    assert(WBIsChamoisCapabilityKey("gI6iTAvSJCDNhROMoo0oRA", false) == false);
    assert(WBIsChamoisCapabilityKey("gI6iTAvSJCDNhROMoo0oRA", true) == true);
    assert(WBIsChamoisCapabilityKey("UniqueDeviceID", true) == false);
    cases += 5;

    printf("PASS %u Tony WindowBoost 1.0.0 policy cases.\n", cases);
    return 0;
}
