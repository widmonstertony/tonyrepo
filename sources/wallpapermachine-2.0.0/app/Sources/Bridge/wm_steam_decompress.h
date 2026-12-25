#ifndef WM_STEAM_DECOMPRESS_H
#define WM_STEAM_DECOMPRESS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

int wm_decompress_steam_content(
    const uint8_t *in_ptr, size_t in_len,
    uint8_t **out_ptr, size_t *out_len,
    char *err_buf, size_t err_buf_len);

void wm_steam_free(uint8_t *ptr, size_t len);

#ifdef __cplusplus
}
#endif

#endif
