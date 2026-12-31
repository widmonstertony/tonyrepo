#pragma once
#include <array>
#include <chrono>
#include <cstdint>

// Called under the renderer's mouse mutex. Finger taps can be shorter than
// a frame. Preserve both edges and the last intervening drag, not every move.
class WMPointerFrames {
public:
    struct Sample {
        uint64_t position;
        uint32_t down, pressed, released;
        bool inside;
        bool visual = false, hovering = false;
    };
    void edge(uint64_t position, uint32_t down, uint32_t bit, bool pressed, bool inside) {
        if (size == items.size()) {
            // Drop one complete, not-yet-delivered gesture on overload,
            // not the entire burst. If a finger was already down, keep its
            // release before accepting a later gesture.
            unsigned start = 0;
            if (delivered) {
                while (start < size && items[(head+start)%items.size()].down) ++start;
                if (start < size) ++start;
            }
            unsigned end = start;
            while (end < size && items[(head+end++)%items.size()].down) {}
            if (end == start || items[(head+end-1)%items.size()].down) {
                // No complete gesture to evict (multiple held buttons).
                // Reconcile the final mask without leaving any button stuck.
                size = 0;
                if (down != delivered)
                    push({position,down,down & ~delivered,delivered & ~down,inside});
                return;
            }
            for (unsigned i = end; i < size; ++i)
                items[(head+start+i-end)%items.size()] = items[(head+i)%items.size()];
            size -= end-start;
        }
        push({position,down,pressed ? bit : 0u,pressed ? 0u : bit,inside});
    }
    void move(uint64_t position, uint32_t down, bool inside) {
        if (!down || !size) return;
        auto& last=items[(head+size-1)%items.size()];
        if (last.position==position) return;
        if (!(last.pressed|last.released)) last.position=position;
        else if (size+1<items.size()) push({position,down,0,0,inside});
    }
    void cancel(uint64_t position) {
        size=0; hoverUntil={};
        if (delivered) push({position,0,0,delivered,false});
    }
    void reset(uint32_t down=0) { size=0; delivered=down; hoverUntil={}; }
    bool pending() const { return size!=0; }
    using Clock = std::chrono::steady_clock;
    Sample next(uint64_t position,uint32_t down,bool inside, Clock::time_point now=Clock::now()) {
        Sample s{position,down,0,0,inside};
        if (size) {
            s=items[head];
            head=(head+1)%items.size();
            --size;
        }
        // A click ends the button press, not the pointer's presence. Keep
        // both script and shader on the released position briefly. An actual
        // exit, cancellation, new edge or scene reset always wins.
        if (s.down || s.pressed || s.released || s.inside) hoverUntil={};
        if (s.released && s.inside && !s.down) {
            hoverPosition=s.position;
            hoverUntil=now+std::chrono::milliseconds(1400);
        }
        if (!s.inside && !s.down && now<hoverUntil) {
            s.hovering=true;
            s.position=hoverPosition;
            s.inside=true;
        }
        s.visual=s.inside || s.down;
        delivered=s.down;
        return s;
    }
private:
    void push(Sample s) { items[(head+size)%items.size()]=s; ++size; }
    std::array<Sample,8> items{};
    unsigned head=0, size=0;
    uint32_t delivered=0;
    Clock::time_point hoverUntil{};
    uint64_t hoverPosition=0;
};
