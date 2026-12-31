#include "WMTextureUpload.hpp"
#include <cassert>
#include <cstdio>
using namespace wallpaper;
static void level(Image::Slot &slot, int w, int h, int bytes) {
    ImageData mip;
    mip.width = w;
    mip.height = h;
    mip.size = bytes;
    mip.data = ImageDataPtr(new uint8_t[bytes](), [](uint8_t *p){delete[] p;});
    slot.mipmaps.push_back(std::move(mip));
}
int main() {
    Image::Slot a, result;
    a.width=5; a.height=3;
    level(a,5,3,32); level(a,2,1,16); level(a,1,1,16);
    uint8_t *b=a.mipmaps[0].data.get();
    b[0]=180; b[9]=0xf8; b[16]=77; b[24]=31;
    assert(WMDecodeTextureSlot(a,TextureFormat::BC3,result));
    assert(result.mipmaps.size()==3 && result.mipmaps.back().size==4);
    const auto *r=result.mipmaps[0].data.get();
    assert(r[0]==255 && r[3]==180 && r[18]==255 && r[19]==77);
    b[0]=0x1f;
    assert(WMDecodeTextureSlot(a,TextureFormat::BC2,result));
    assert(result.mipmaps[0].data.get()[3]==255 && result.mipmaps[0].data.get()[7]==17);
    assert(WMDecodeTextureSlot(a,TextureFormat::BC1,result));
    assert(result.mipmaps[0].data.get()[2]==255);
    assert(!WMDecodeTextureSlot(a,TextureFormat::BC7,result));
    a.mipmaps[0].size=31;
    assert(!WMDecodeTextureSlot(a,TextureFormat::BC3,result));
    a.mipmaps[0].width=-1;
    assert(!WMDecodeTextureSlot(a,TextureFormat::BC3,result));
    Image::Slot big, reduced;
    big.width=1024; big.height=1024;
    level(big,1024,1024,4*1024*1024);
    auto *raw=big.mipmaps[0].data.get();
    raw[0]=128;raw[3]=255;raw[7]=255;
    assert(WMCompactImage(big,TextureFormat::RGBA8,reduced));
    assert(reduced.width==512 && reduced.height==512 && reduced.mipmaps[0].data.get()[0]==32);
    assert(reduced.mipmaps[0].data.get()[3]==128 && raw[0]==128 && raw[3]==255);
    level(big,512,512,512*512*4);
    big.mipmaps.back().data.get()[0]=214;
    assert(WMCompactImage(big,TextureFormat::RGBA8,reduced));
    assert(reduced.mipmaps.size()==1 && reduced.mipmaps[0].data.get()[0]==214);
    assert(!WMCompactImage(big,TextureFormat::RG8,reduced));
    big.mipmaps.back().size=1;
    assert(!WMCompactImage(big,TextureFormat::RGBA8,reduced));
    assert(!WMCompactImage(big,TextureFormat::BC3,reduced));
    big.mipmaps.pop_back();
    assert(WMCompactImage(big,TextureFormat::BC3,reduced));
    assert(!WMCompactImage(reduced,TextureFormat::RGBA8,big));
    puts("PASS compact art, authored mip, CPU mask preservation and short buffers");
    puts("BC1/2/3, alpha, edge blocks, mip chains and malformed inputs passed");
}
