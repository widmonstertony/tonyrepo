#pragma once
#include "Scene/Parse/TexelSample.hpp"
#include <cstring>
#include <new>

namespace wallpaper {
// The hardware capability bit can be true before iPadOS exposes BC pixel
// formats. Preserve the source image shared by masks and other CPU readers.
// Expand only the current slot, once on import, never on frame submission.
inline bool WMDecodeTextureSlot(const Image::Slot& input, TextureFormat fmt, Image::Slot& out) {
    if (fmt != TextureFormat::BC1 && fmt != TextureFormat::BC2 && fmt != TextureFormat::BC3)
        return false;
    if (input.depth != 1 || input.mipmaps.empty()) return false;
    Image::Slot decoded;
    decoded.width = input.width;
    decoded.height = input.height;
    size_t remaining = 192u * 1024u * 1024u;
    for (const auto& level : input.mipmaps) {
        if (!level.data || level.depth != 1 || level.width < 1 || level.height < 1 ||
            level.width > 16384 || level.height > 16384 || level.size <= 0) return false;
        size_t row = size_t(level.width) * 4;
        size_t bytes = row * level.height;
        size_t blocks = size_t((level.width + 3) / 4) * ((level.height + 3) / 4);
        if (bytes > remaining || blocks * (fmt == TextureFormat::BC1 ? 8 : 16) > size_t(level.size))
            return false;
        remaining -= bytes;
        ImageData dst;
        dst.data = ImageDataPtr(new (std::nothrow) uint8_t[bytes], [](uint8_t* p){ delete[] p; });
        if (!dst.data) return false;
        dst.width = level.width;
        dst.height = level.height;
        dst.size = bytes;
        for (i32 y=0; y<level.height; ++y) {
            auto* dest = dst.data.get() + row*y;
            for (i32 x=0; x<level.width; ++x) {
                auto pixel = TexelRgba(level, fmt, x, y);
                std::memcpy(dest + 4*x, pixel.data(), 4);
            }
        }
        decoded.mipmaps.push_back(std::move(dst));
    }
    out = std::move(decoded);
    return true;
}
}

namespace wallpaper {
// Only the immutable GPU copy of large 2D art can shrink. The parsed
// image, including its full-resolution CPU hit mask, remains untouched.
// Prefer the author's mip chain. Otherwise box-filter in a single pass,
// without allocating a full-size RGBA copy of BC data.
inline bool WMCompactImage(const Image::Slot& in, TextureFormat format, Image::Slot& out) {
    if (in.depth != 1 || in.width < 512 || in.height < 512 ||
        in.width > 16384 || in.height > 16384 || in.mipmaps.empty() ||
        int64_t(in.width)*in.height < 1024*1024) return false;
    const bool bc = format == TextureFormat::BC1 || format == TextureFormat::BC2 || format == TextureFormat::BC3;
    if (!bc && format != TextureFormat::RGBA8) return false;
    if (in.width != in.mipmaps[0].width || in.height != in.mipmaps[0].height) return false;
    Image::Slot compact;
    int width=compact.width=in.width/2, height=compact.height=in.height/2;
    const bool chain=in.mipmaps.size()>1;
    size_t remaining=96u*1024*1024;
    for (size_t i=chain?1:0; i<in.mipmaps.size(); ++i) {
        const auto& src=in.mipmaps[i];
        if (src.depth!=1 || !src.data || src.size<=0 ||
            (chain && (src.width!=width || src.height!=height))) return false;
        const size_t need=bc ? size_t((src.width+3)/4)*((src.height+3)/4)*(format==TextureFormat::BC1?8:16)
                             : size_t(src.width)*src.height*4;
        const size_t bytes=size_t(width)*height*4;
        if (size_t(src.size)<need || bytes>remaining) return false;
        remaining-=bytes;
        ImageData level;
        level.width=width;level.height=height;level.size=bytes;
        level.data=ImageDataPtr(new (std::nothrow) uint8_t[bytes],[](uint8_t* p){delete[] p;});
        if (!level.data) return false;
        for (int y=0;y<height;++y) for (int x=0;x<width;++x) {
            uint8_t *dst=level.data.get()+(size_t(y)*width+x)*4;
            if (chain) {
                const auto pixel=TexelRgba(src,format,x,y);
                std::memcpy(dst,pixel.data(),4);
            } else {
                const auto a=TexelRgba(src,format,2*x,2*y), b=TexelRgba(src,format,2*x+1,2*y);
                const auto c=TexelRgba(src,format,2*x,2*y+1), d=TexelRgba(src,format,2*x+1,2*y+1);
                for(int k=0;k<4;++k) dst[k]=(int(a[k])+b[k]+c[k]+d[k]+2)/4;
            }
        }
        compact.mipmaps.push_back(std::move(level));
        width=width>1?width/2:1; height=height>1?height/2:1;
    }
    out=std::move(compact);
    return true;
}
}
