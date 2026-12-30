#pragma once
#include <stdbool.h>
#include <stdint.h>
// Identify the UI hierarchy, not a transient pointer position or a PID.
static inline uint32_t MPHostComponent(uint32_t n,const char *key) {
    for (; *key; key++) n=n*33u+(unsigned char)*key;
    return n*33u+1u;
}
static inline bool MPExcluded(uint32_t host,uint32_t skip,uint32_t live) {
    return skip && live && skip!=live && host==skip;
}

// Only mask artwork below an arrow or a positively identified feedback layer.
// Neither the pointer host nor its ancestors may ever be hidden.
static inline bool MPMayMask(bool enabled,bool isDefault,bool arrowBranch,
                             bool nativeChild,bool feedback) {
    return enabled && isDefault && !arrowBranch && (nativeChild || feedback);
}
