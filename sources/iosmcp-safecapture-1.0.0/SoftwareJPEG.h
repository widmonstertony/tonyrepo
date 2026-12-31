#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#define STB_IMAGE_WRITE_IMPLEMENTATION
#define STBI_WRITE_NO_STDIO
#define STB_IMAGE_WRITE_STATIC
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-function"
#include "vendor/stb_image_write.h"
#pragma clang diagnostic pop

typedef struct {
    unsigned char *bytes;
    size_t length, capacity;
    bool overflow;
} SCBuffer;

static void SCWrite(void *context, void *data, int size) {
    SCBuffer *b = context;
    if (size < 0 || (size_t)size > b->capacity - b->length) {
        b->overflow = true;
        return;
    }
    memcpy(b->bytes + b->length, data, size);
    b->length += size;
}

// Fixed-coordinate points match MCP's tap space, also in landscape.
static NSData *SCJPEG(CGImageRef input, CGSize points, CGImageRef *thumbnail) {
    *thumbnail = NULL;
    if (!input || !isfinite(points.width) || !isfinite(points.height)) return nil;
    double sw = CGImageGetWidth(input), sh = CGImageGetHeight(input);
    double limit = fmax(points.width, points.height);
    if (sw < 1 || sh < 1 || limit < 1 || limit > 4096) return nil;
    double factor = fmax(1, fmax(sw, sh) / limit);
    size_t w = MAX(1L, lround(sw / factor)), h = MAX(1L, lround(sh / factor));
    if (w * h > 4096 * 1024) return nil;
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!rgb) return nil;
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, rgb,
        (CGBitmapInfo)kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(rgb);
    if (!ctx) return nil;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), input);
    SCBuffer buffer = {.capacity = 4 * 1024 * 1024};
    buffer.bytes = malloc(buffer.capacity);
    NSData *data = nil;
    if (buffer.bytes) {
        // Same soft 400 KiB target as MCP. Keep the last quality for noisy frames.
        for (int quality = 82; quality >= 46; quality -= 18) {
            buffer.length = 0;
            buffer.overflow = false;
            if (!stbi_write_jpg_to_func(SCWrite, &buffer, (int)w, (int)h, 4,
                                        CGBitmapContextGetData(ctx), quality)) break;
            if (buffer.overflow || !buffer.length) continue;
            if (buffer.length <= 409600 || quality == 46) {
                data = [NSData dataWithBytes:buffer.bytes length:buffer.length];
                *thumbnail = CGBitmapContextCreateImage(ctx);
                break;
            }
        }
        free(buffer.bytes);
    }
    CGContextRelease(ctx);
    return data;
}
