// Pure C11 Wallpaper Engine PKGV binary container parser, project classifier,
// canonical relative path guard, and smart auto-pause policy (shared with unit tests).
#ifndef WM_PKG_PARSER_H
#define WM_PKG_PARSER_H

#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include "Release.h"

typedef struct {
    char name[160];
    uint32_t offset;
    uint32_t length;
} WMPkgEntry;

static inline uint32_t WMReadLE32(const uint8_t *p) {
    return (uint32_t)p[0] |
           ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}

// Parses Wallpaper Engine PKGV0001..PKGV0009 binary archive header safely with full bounds checks.
// Returns number of parsed entries (up to max_entries), or -1 if invalid/truncated.
static inline int WMParsePkgHeader(const uint8_t *data, size_t size,
                                   WMPkgEntry *out_entries, int max_entries,
                                   size_t *out_data_base) {
    if (!data || size < 16 || !out_entries || max_entries <= 0) return -1;
    uint32_t magic_len = WMReadLE32(data);
    if (magic_len < 4 || magic_len > 32 || 4 + magic_len + 4 > size) return -1;
    if (memcmp(data + 4, "PKGV", 4) != 0) return -1;

    size_t pos = 4 + magic_len;
    uint32_t entry_count = WMReadLE32(data + pos);
    pos += 4;
    if (entry_count > 4096) return -1;

    int stored = 0;
    for (uint32_t i = 0; i < entry_count; i++) {
        if (pos + 4 > size) return -1;
        uint32_t name_len = WMReadLE32(data + pos);
        pos += 4;
        if (name_len == 0 || name_len > 1024 || pos + name_len + 8 > size) return -1;
        const uint8_t *name_ptr = data + pos;
        pos += name_len;
        uint32_t off = WMReadLE32(data + pos);
        uint32_t len = WMReadLE32(data + pos + 4);
        pos += 8;

        if (stored < max_entries) {
            size_t copy_len = name_len < sizeof(out_entries[stored].name) - 1
                                  ? name_len
                                  : sizeof(out_entries[stored].name) - 1;
            memcpy(out_entries[stored].name, name_ptr, copy_len);
            out_entries[stored].name[copy_len] = '\0';
            out_entries[stored].offset = off;
            out_entries[stored].length = len;
            stored++;
        }
    }

    size_t data_base = pos;
    for (int i = 0; i < stored; i++) {
        if (data_base + (size_t)out_entries[i].offset + (size_t)out_entries[i].length > size) {
            return -1;
        }
    }
    if (out_data_base) *out_data_base = data_base;
    return stored;
}

// Mirrors WallpaperMachine's WebWallpaperProtocol.canonicalEntryURL safety:
// rejects absolute paths and '..' traversal segments.
static inline bool WMIsSafeRelativeEntry(const char *rel) {
    if (!rel || !rel[0] || rel[0] == '/' || rel[0] == '\\') return false;
    const char *p = rel;
    while (*p) {
        if (p[0] == '.' && p[1] == '.' &&
            (p == rel || p[-1] == '/' || p[-1] == '\\') &&
            (p[2] == '\0' || p[2] == '/' || p[2] == '\\')) {
            return false;
        }
        p++;
    }
    return true;
}

static inline WMProjectType WMClassifyProjectType(const char *type_str, const char *file_name) {
    if (type_str && type_str[0]) {
        if (strcasecmp(type_str, "video") == 0) return WM_TYPE_VIDEO;
        if (strcasecmp(type_str, "web") == 0) return WM_TYPE_WEB;
        if (strcasecmp(type_str, "scene") == 0) return WM_TYPE_SCENE;
    }
    if (file_name && file_name[0]) {
        const char *dot = strrchr(file_name, '.');
        if (dot) {
            if (strcasecmp(dot, ".mp4") == 0 || strcasecmp(dot, ".mov") == 0 ||
                strcasecmp(dot, ".m4v") == 0) return WM_TYPE_VIDEO;
            if (strcasecmp(dot, ".html") == 0 || strcasecmp(dot, ".htm") == 0) return WM_TYPE_WEB;
            if (strcasecmp(dot, ".pkg") == 0 || strcasecmp(dot, ".json") == 0) return WM_TYPE_SCENE;
        }
    }
    return WM_TYPE_UNKNOWN;
}

typedef struct {
    bool enabled;
    bool show_home;
    bool show_lock;
    bool muted;
    bool pause_on_app_or_game;
    bool pause_on_low_power;
    WMFillMode fill_mode;
} WMConfig;

static inline WMConfig WMDefaultConfig(void) {
    WMConfig c = {
        .enabled = true,
        .show_home = true,
        .show_lock = true,
        .muted = true,
        .pause_on_app_or_game = true,
        .pause_on_low_power = true,
        .fill_mode = WM_FILL_ASPECT_FILL,
    };
    return c;
}

static inline bool WMShouldPausePlayback(WMConfig cfg, bool screen_on, bool is_locked,
                                         bool has_foreground_app, bool game_mode_engaged,
                                         bool low_power_mode) {
    if (!cfg.enabled || !screen_on) return true;
    if (cfg.pause_on_low_power && low_power_mode) return true;
    if (is_locked) return !cfg.show_lock;
    if (!cfg.show_home) return true;
    if (cfg.pause_on_app_or_game && (has_foreground_app || game_mode_engaged)) return true;
    return false;
}

static inline const char *WMTypeBadge(WMProjectType t) {
    switch (t) {
        case WM_TYPE_VIDEO: return "视频";
        case WM_TYPE_WEB:   return "网页";
        case WM_TYPE_SCENE: return "场景";
        default:            return "未知";
    }
}

#endif
