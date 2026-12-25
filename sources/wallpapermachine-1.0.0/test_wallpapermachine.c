#include "src/WMPkgParser.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static void write_le32(uint8_t *dst, uint32_t v) {
    dst[0] = (uint8_t)(v & 0xFF);
    dst[1] = (uint8_t)((v >> 8) & 0xFF);
    dst[2] = (uint8_t)((v >> 16) & 0xFF);
    dst[3] = (uint8_t)((v >> 24) & 0xFF);
}

int main(void) {
    unsigned cases = 0;

    // 1. Safe relative path validation (blocks traversal & absolute paths)
    assert(WMIsSafeRelativeEntry("index.html") == true);
    assert(WMIsSafeRelativeEntry("sub/bg.mp4") == true);
    assert(WMIsSafeRelativeEntry("/etc/passwd") == false);
    assert(WMIsSafeRelativeEntry("../secret.png") == false);
    assert(WMIsSafeRelativeEntry("a/../../b") == false);
    cases += 5;

    // 2. Project classification
    assert(WMClassifyProjectType("video", "x.bin") == WM_TYPE_VIDEO);
    assert(WMClassifyProjectType("Web", "x.bin") == WM_TYPE_WEB);
    assert(WMClassifyProjectType("scene", "scene.pkg") == WM_TYPE_SCENE);
    assert(WMClassifyProjectType(NULL, "loop.mp4") == WM_TYPE_VIDEO);
    assert(WMClassifyProjectType(NULL, "index.html") == WM_TYPE_WEB);
    cases += 5;

    // 3. Synthetic valid PKGV0001 binary archive test
    uint8_t buf[128];
    memset(buf, 0, sizeof(buf));
    size_t pos = 0;
    write_le32(buf + pos, 8); pos += 4;
    memcpy(buf + pos, "PKGV0001", 8); pos += 8;
    write_le32(buf + pos, 1); pos += 4; // 1 entry
    const char *ename = "materials/bg.jpg";
    uint32_t elen = (uint32_t)strlen(ename);
    write_le32(buf + pos, elen); pos += 4;
    memcpy(buf + pos, ename, elen); pos += elen;
    write_le32(buf + pos, 0); pos += 4;  // offset 0
    write_le32(buf + pos, 4); pos += 4;  // length 4
    memcpy(buf + pos, "\xFF\xD8\xFF\xE0", 4); pos += 4;

    WMPkgEntry entries[4];
    size_t base = 0;
    int n = WMParsePkgHeader(buf, pos, entries, 4, &base);
    assert(n == 1);
    assert(strcmp(entries[0].name, "materials/bg.jpg") == 0);
    assert(entries[0].offset == 0 && entries[0].length == 4);
    assert(buf[base] == 0xFF && buf[base + 1] == 0xD8);
    // Truncated archive rejected cleanly
    assert(WMParsePkgHeader(buf, pos - 2, entries, 4, &base) == -1);
    cases += 5;

    // 4. Smart auto-pause policy
    WMConfig cfg = WMDefaultConfig();
    assert(WMShouldPausePlayback(cfg, false, false, false, false, false) == true);  // screen off
    assert(WMShouldPausePlayback(cfg, true, false, false, false, false) == false);  // home screen visible
    assert(WMShouldPausePlayback(cfg, true, false, true, false, false) == true);    // app/VirtualMac covering home
    assert(WMShouldPausePlayback(cfg, true, false, false, true, false) == true);    // GameMode active
    assert(WMShouldPausePlayback(cfg, true, false, false, false, true) == true);    // Low Power Mode
    assert(WMShouldPausePlayback(cfg, true, true, false, false, false) == false);   // Lock Screen visible
    cases += 6;

    printf("PASS %u Tony WallpaperMachine iOS 1.0.0 tests.\n", cases);
    return 0;
}
