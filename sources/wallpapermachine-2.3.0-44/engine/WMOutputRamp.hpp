#pragma once
#include <atomic>
#include <cstddef>
#include <cstdint>

// One envelope per device. Only the audio callback modifies the sample
// cursor. start() runs before ma_device_start with the old callback stopped.
class WMOutputRamp {
    static_assert(std::atomic<bool>::is_always_lock_free);
    std::atomic<bool> ending{false}, done{false};
    uint32_t cursor=0, length=1;
public:
    void start(uint32_t rate) noexcept {
        length=rate ? uint32_t((uint64_t(rate)*18+999)/1000) : 864;
        cursor=0;
        done.store(false,std::memory_order_relaxed);
        ending.store(false,std::memory_order_release);
    }
    void fadeOut() noexcept { ending.store(true,std::memory_order_release); }
    bool drained() const noexcept { return done.load(std::memory_order_acquire); }
    void process(float *samples, size_t frames, size_t channels) noexcept {
        const bool down=ending.load(std::memory_order_acquire);
        if (!samples || !frames || !channels || (!down && cursor==length)) return;
        // Wait for an entire silent callback after the fade. A queued tail
        // must reach the output before the control thread stops the device.
        const bool silentBlock=down && cursor==0;
        for (size_t i=0; i<frames; ++i) {
            if (down && cursor) --cursor;
            const float t=float(cursor)/float(length);
            const float gain=t*t*(3.f-2.f*t);
            for (size_t c=0;c<channels;++c) samples[i*channels+c]*=gain;
            if (!down && ++cursor==length) break;
        }
        if (silentBlock) done.store(true,std::memory_order_release);
    }
};
