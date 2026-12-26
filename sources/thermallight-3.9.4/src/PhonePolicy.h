#pragma once
#include <stdbool.h>
#include <math.h>

// A single cooling cycle may restore a previously observed user brightness.
// Never brighten a hot, locked or low-power phone or keep writing the slider.
typedef struct { bool pending; double target; } TPState;
static inline double TPTransition(TPState *state, bool enabled, bool visible, bool lowPower,
                                  int thermal, double brightness) {
    if (!enabled || !visible || lowPower || thermal < 0 || thermal > 3 ||
        !isfinite(brightness) || brightness < 0 || brightness > 1) {
        *state = (TPState){0};
        return -1;
    }
    if (thermal != 0) {
        if (!state->pending) *state = (TPState){true,brightness};
        return -1;
    }
    double target = state->pending && state->target > brightness + 0.02 ? state->target : -1;
    *state = (TPState){0};
    return target;
}
