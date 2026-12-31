// Pure C11 configuration & policy helpers for Tony WindowBoost 1.1.0.
#ifndef WB_POLICY_H
#define WB_POLICY_H

#include <stdbool.h>
#include <stdint.h>
#include <string.h>

typedef struct {
    bool enabled;
    bool unlock_stage_manager;    // Unlock native Stage Manager on non-M iPads (e.g. A10X)
    bool unlock_external_display; // Allow external display extended Stage Manager
    bool status_app_label;        // Minimal native status-bar active-app label (OFF by default)
    bool free_resize_grid;        // Finer resize steps (half-screen / third-screen / smaller min size)
    int max_windows;              // Clamped [4, 12], default 6 on non-M / 8 on M-series
    bool protect_virtualmac;      // Auto-hide overlay & never alter VirtualMac window
} WBConfig;

static inline bool WBIsLegacyNonMDevice(const char *hw_machine) {
    if (!hw_machine || !hw_machine[0]) return false;
    if (strncmp(hw_machine, "iPad13,", 7) == 0 ||
        strncmp(hw_machine, "iPad14,", 7) == 0 ||
        strncmp(hw_machine, "iPad16,", 7) == 0) {
        return false;
    }
    return strncmp(hw_machine, "iPad", 4) == 0;
}

static inline WBConfig WBDefaultConfig(const char *hw_machine) {
    bool legacy = WBIsLegacyNonMDevice(hw_machine);
    WBConfig c = {
        .enabled = true,
        .unlock_stage_manager = legacy,
        .unlock_external_display = legacy,
        .status_app_label = false, // Pure native Apple look by default (zero fake pill!)
        .free_resize_grid = true,
        .max_windows = legacy ? 6 : 8,
        .protect_virtualmac = true,
    };
    return c;
}

static inline WBConfig WBNormalizeConfig(WBConfig c) {
    if (c.max_windows < 4) c.max_windows = 4;
    if (c.max_windows > 12) c.max_windows = 12;
    return c;
}

static inline bool WBShouldHideOverlayForBundle(const char *bundle_id, bool protect_vm) {
    if (!bundle_id || !bundle_id[0]) return false;
    if (protect_vm && (strstr(bundle_id, "virtual") != NULL ||
                       strstr(bundle_id, "VirtualMac") != NULL ||
                       strcmp(bundle_id, "com.mac.virtual") == 0)) {
        return true;
    }
    return false;
}

static inline bool WBIsChamoisCapabilityKey(const char *key, bool unlock_ext) {
    if (!key || !key[0]) return false;
    // Stage Manager / Enhanced Multitasking (iPadOS 16 & 17 real MobileGestalt keys!)
    if (strcmp(key, "qeaj75wk3HF4DwQ8qbIi7g") == 0 ||
        strcmp(key, "DeviceSupportsEnhancedMultitasking") == 0 ||
        strcmp(key, "nVh/gwNpy7Jv1NOk00CMrw") == 0 ||
        strcmp(key, "DeviceSupportsChamois") == 0 ||
        strcmp(key, "j9Th5smJEsrQXNTllLPcuA") == 0 ||
        strcmp(key, "SupportsStageManager") == 0) {
        return true;
    }
    if (unlock_ext && (strcmp(key, "gI6iTAvSJCDNhROMoo0oRA") == 0 ||
                       strcmp(key, "z5G/N9jcMdgPm8UegLwbKg") == 0 ||
                       strcmp(key, "DeviceSupportsExternalDisplay") == 0)) {
        return true;
    }
    return false;
}

// Guard against hooking short ARM64 tail-call stubs (e.g. `b _MGCopyAnswer_internal` on iOS 17)
// which causes SIGSEGV inside inline-hook trampolines.
static inline bool WBIsSafeHookPrologue(uint32_t insn0, uint32_t insn1) {
    // Reject unconditional B / BL (`0x14xxxxxx`, `0x17xxxxxx`, `0x94xxxxxx`, `0x97xxxxxx`)
    if ((insn0 & 0x7C000000U) == 0x14000000U) return false;
    // Reject indirect BR / BLR / RET in first two instructions
    if ((insn0 & 0xFE000000U) == 0xD6000000U) return false;
    if ((insn1 & 0xFE000000U) == 0xD6000000U) return false;
    // Reject ADRP+ADD+BR stub pattern when insn1 is B/BL
    if ((insn1 & 0x7C000000U) == 0x14000000U) return false;
    return true;
}

// Decode ARM64 unconditional relative branch (`B imm26`, opcode 000101): returns signed byte offset or 0.
static inline int64_t WBDecodeARM64BranchOffset(uint32_t insn) {
    if ((insn & 0xFC000000U) != 0x14000000U) return 0;
    int32_t imm26 = (int32_t)(insn & 0x03FFFFFFU);
    if (imm26 & 0x02000000) imm26 |= (int32_t)0xFC000000U;
    return (int64_t)imm26 * 4;
}

#endif
