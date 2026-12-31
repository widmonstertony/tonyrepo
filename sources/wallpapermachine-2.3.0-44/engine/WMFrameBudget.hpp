#pragma once
#include <algorithm>
#include <cstdint>

// Screen targets are resolved separately. Cap only large authored effect
// intermediates. A user-selected lower scale already includes that saving.
inline double WMEffectScale(double requested, bool balanced, uint32_t width, uint32_t height) {
    if (!balanced || width < 512 || height < 512 || uint64_t(width)*height < 1024*1024)
        return requested;
    return std::min(requested, 0.75);
}
