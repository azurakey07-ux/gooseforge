/*
 * GooseForge minimal C image decode helper (uses public-domain stb_image.h).
 * All other functionality (PNG write, SVG, GLB, OBJ, FBX, AI, 2D/3D engines, GUI)
 * is written in 100% pure Goose.
 */
#include <stdint.h>
#include <stdlib.h>

#define STB_IMAGE_IMPLEMENTATION
#define STBI_NO_STDIO
#include "stb_image.h"

typedef struct {
    const uint8_t *data;
    int64_t len;
} gf_u8_slice;

/*
 * Decode PNG/JPG/BMP/TGA/GIF from an in-memory Goose byte slice into RGBA8.
 * Returns a heap pointer as uint64_t (0 on failure). Caller copies pixels with
 * ffi::bytes(...) and frees via gf_stbi_free(ptr).
 */
uint64_t gf_stbi_decode_rgba(gf_u8_slice src, int32_t *out_w, int32_t *out_h) {
    if (!src.data || src.len <= 0 || src.len > 2147483647LL) {
        if (out_w) *out_w = 0;
        if (out_h) *out_h = 0;
        return 0;
    }
    int w = 0, h = 0, comp = 0;
    unsigned char *px = stbi_load_from_memory(src.data, (int)src.len, &w, &h, &comp, 4);
    if (!px) {
        if (out_w) *out_w = 0;
        if (out_h) *out_h = 0;
        return 0;
    }
    if (out_w) *out_w = (int32_t)w;
    if (out_h) *out_h = (int32_t)h;
    return (uint64_t)(uintptr_t)px;
}

void gf_stbi_free(uint64_t ptr) {
    if (ptr != 0) {
        stbi_image_free((void *)(uintptr_t)ptr);
    }
}
