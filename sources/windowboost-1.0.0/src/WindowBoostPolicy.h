// Pure C11 configuration & policy helpers for Tony WindowBoost 1.0.0.
#ifndef WB_POLICY_H
#define WB_POLICY_H

#include <stdbool.h>
#include <string.h>

typedef struct {
    bool enabled;
    bool unlock_stage_manager;   // Unlock Chamois / Stage Manager on non-M iPads (e.g. A10X)
    bool unlock_external_display;// Allow external display extended Stage Manager
    bool always_on_menubar;      // iPadOS 27-style pinned top menu bar showing active app name
    bool free_resize_grid;       // Finer resize steps (half-screen / third-screen / smaller min size)
    int max_windows;             // Clamped [4, 12], default 6 on non-M / 8 on M-series
    bool protect_virtualmac;     // Auto-hide menu bar & never alter VirtualMac window
} WBConfig;

static inline bool WBIsLegacyNonMDevice(const char *hw_machine) {
    if (!hw_machine || !hw_machine[0]) return false;
    // M1/M2/M4 iPads are iPad13,4..iPad13,11, iPad14,3..iPad14,6, iPad16,*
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
        .always_on_menubar = true,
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

static inline bool WBShouldHideMenuBarForBundle(const char *bundle_id, bool protect_vm) {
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
    if (strcmp(key, "nVh/gwNpy7Jv1NOk00CMrw") == 0 || // DeviceSupportsChamois (obfuscated MG key)
        strcmp(key, "DeviceSupportsChamois") == 0 ||
        strcmp(key, "j9Th5smJEsrQXNTllLPcuA") == 0 ||
        strcmp(key, "SupportsStageManager") == 0) {
        return true;
    }
    if (unlock_ext && (strcmp(key, "gI6iTAvSJCDNhROMoo0oRA") == 0 ||
                       strcmp(key, "DeviceSupportsExternalDisplay") == 0)) {
        return true;
    }
    return false;
}

#endif
