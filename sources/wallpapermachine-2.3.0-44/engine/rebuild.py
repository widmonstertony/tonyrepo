"""Rebuild the iPad engine from the prepared iOS CMake and Rust workspaces."""
import os, subprocess, shutil
from pathlib import Path

source = Path(__file__).resolve().parents[1]
build = source/'build'
tree = build/'wm-engine-src/Renderer/Engine/src'
cmake = build/'wm-engine-build'
shader = source.parents[2]/'WallpaperMachine/Renderer/target/aarch64-apple-ios/release/libwm_shader.a'
steam = source/'rust-steam-decompress/target/aarch64-apple-ios/release/libwm_steam_decompress.a'
out = build/'libWallpaperMachineEngine.dylib'
tmp = build/'libWallpaperMachineEngine.new.dylib'

def link():
    flags = ['xcrun','--sdk','iphoneos','clang++','-target','arm64-apple-ios16.0',
             '-dynamiclib','-Wl,-dead_strip','-Wl,-install_name,/var/jb/usr/lib/'+out.name,
             '-Wl,-exported_symbols_list,'+str(build/'engine_exports.txt')]
    for lib in sorted(cmake.rglob('*.a')):
        if lib.name == 'libwescene-renderer.a':
            flags.append('-Wl,-force_load,'+str(lib))
        else:
            flags.append(str(lib))
    flags += [str(shader),str(steam),'-L'+str(source/'ios-deps/lib'),'-lqjs','-llz4','-lz','-lbz2','-liconv']
    for framework in 'Accelerate AudioToolbox AVFoundation AVFAudio CoreAudio CoreFoundation CoreGraphics CoreMedia CoreText CoreVideo Foundation ImageIO IOSurface Metal QuartzCore UIKit VideoToolbox'.split():
        flags += ['-framework',framework]
    subprocess.run(flags+['-weak_framework','MetalFX','-o',tmp],check=True)
    subprocess.run(['strip','-x',tmp],check=True)
    def exports(binary):
        return {line.split()[-1] for line in subprocess.check_output(['nm','-gU',binary],text=True).splitlines() if line.strip()}
    missing=exports(out)-exports(tmp)
    if missing: raise RuntimeError('missing exports: '+repr(missing))
    os.replace(tmp,out)

if __name__ == '__main__':
    metal = tree/'Scene/MetalRender'
    for filename, patch in [('WMTextureUpload.hpp', 'ios-texture.patch'),
                            ('WMParticleSource.hpp', 'ios-particle.patch')]:
        header = Path(__file__).resolve().with_name(filename)
        target = metal / filename
        if not target.exists() or target.read_bytes() != header.read_bytes():
            shutil.copyfile(header, target)
        if filename not in (metal/'MetalRender.mm').read_text():
            subprocess.run(['patch','-p0','-i',header.with_name(patch)],cwd=metal,check=True)
    header = metal/'WMFrameBudget.hpp'
    adapter = Path(__file__).resolve().parent
    if not header.exists() or header.read_bytes() != (adapter/header.name).read_bytes():
        shutil.copyfile(adapter/header.name, header)
    if 'owe_ios_set_balanced' not in (metal/'MetalRender.mm').read_text():
        subprocess.run(['patch','-p0','-i',adapter/'ios-budget.patch'],cwd=metal,check=True)
    audio = tree/"Audio"
    if 'owe_ios_audio_activity' not in (audio/'miniaudio-wrapper.hpp').read_text():
        subprocess.run(['patch','-p0','-i',Path(__file__).resolve().with_name('ios-audio.patch')],cwd=audio,check=True)
    ramp=adapter/'WMOutputRamp.hpp'
    if not (audio/ramp.name).exists() or (audio/ramp.name).read_bytes()!=ramp.read_bytes():
        shutil.copyfile(ramp,audio/ramp.name)
    if 'WMOutputRamp.hpp' not in (audio/'miniaudio-wrapper.hpp').read_text():
        subprocess.run(['patch','-p0','-F0','-i',adapter/'ios-audio-ramp.patch'],cwd=audio,check=True)
    runtime = tree/'Runtime'
    # Migrate previously patched builds to normal authored scene events.
    engine = Path(__file__).resolve().parent
    if 'iPad touch replay' in (runtime/'SceneRuntimeContext.cpp').read_text():
        subprocess.run(['patch','-R','-p0','-i',engine/'ios-touch.patch'],cwd=runtime,check=True)
    header = tree/'Scene/WMPointerFrames.hpp'
    if not header.exists() or header.read_bytes() != (engine/header.name).read_bytes():
        shutil.copyfile(engine/header.name, header)
    if 'owe_ios_pointer_activity' not in (runtime/'SceneRuntimeContext.cpp').read_text():
        subprocess.run(['patch','-p0','-i',engine/'ios-pointer.patch'],cwd=tree,check=True)
    physics = tree/'Scene/Parse'
    header = physics/'WMMobilePhysics.hpp'
    if not header.exists() or header.read_bytes() != (engine/header.name).read_bytes():
        shutil.copyfile(engine/header.name, header)
    if 'WMAdvanceBone' not in (physics/'WPPuppet.cpp').read_text():
        subprocess.run(['patch','-p0','-i',engine/'ios-physics.patch'],cwd=physics,check=True)
    if 'owe_ios_pose_updates' not in (metal/'MetalRender.mm').read_text():
        subprocess.run(['patch','-p0','-F0','-i',engine/'ios-leave.patch'],cwd=tree/'Scene',check=True)
    if 'sample.visual' not in (tree/'Scene/SceneWallpaper.cpp').read_text():
        subprocess.run(['patch','-p0','-F0','-i',engine/'ios-hover.patch'],cwd=tree/'Scene',check=True)
    if 'wmAcquireOutput' not in (metal/'MetalRender.mm').read_text():
        subprocess.run(['patch','-p0','-F0','-i',engine/'ios-output.patch'],cwd=metal,check=True)
    if 'owe_ios_compact_art' not in (metal/'MetalRender.mm').read_text():
        subprocess.run(['patch','-p0','-F0','-i',engine/'ios-compact.patch'],cwd=metal,check=True)
    if 'wmPaceOutput' not in (metal/'MetalRender.mm').read_text():
        subprocess.run(['patch','-p0','-F0','-i',engine/'ios-response.patch'],cwd=tree,check=True)
    if 'sample.hovering' not in (tree/'Scene/SceneWallpaper.cpp').read_text():
        subprocess.run(['patch','-p0','-F0','-i',engine/'ios-hover-lifetime.patch'],cwd=tree,check=True)
    header=metal/'WMEffectRegions.inc'
    if not header.exists() or header.read_bytes() != (engine/header.name).read_bytes():
        shutil.copyfile(engine/header.name,header)
    if 'WMUpdateRegions(' not in (metal/'MetalRender.mm').read_text():
        subprocess.run(['patch','-p0','-F0','-i',engine/'ios-regions.patch'],cwd=metal,check=True)
    if 'descriptor.renderTargetWidth  = bounded' not in (metal/'MetalRender.mm').read_text():
        subprocess.run(['patch','-p0','-F0','-i',engine/'ios-tiles.patch'],cwd=metal,check=True)
    if '650 * NSEC_PER_MSEC' not in (metal/'MetalRender.mm').read_text():
        subprocess.run(['patch','-p0','-F0','-i',engine/'ios-pacing.patch'],cwd=metal,check=True)
    header=metal/'WMMobilePasses.inc'
    if not header.exists() or header.read_bytes() != (engine/header.name).read_bytes():
        shutil.copyfile(engine/header.name,header)
    if 'WMMobilePasses.inc' not in (metal/'MetalRender.mm').read_text():
        subprocess.run(['patch','-p0','-F0','-i',engine/'ios-mobile-passes.patch'],cwd=metal,check=True)
    header=metal/'WMStockEffects.inc'
    if not header.exists() or header.read_bytes() != (engine/header.name).read_bytes():
        shutil.copyfile(engine/header.name,header)
    if 'WMStockEffects.inc' not in (metal/'MetalRender.mm').read_text():
        subprocess.run(['patch','-p0','-F0','-i',engine/'ios-stock-effects.patch'],cwd=metal,check=True)
    if 'signature==0xd13f5a0c9216596fULL' not in (metal/'MetalRender.mm').read_text():
        subprocess.run(['patch','-p0','-F0','-i',engine/'ios-water-masks.patch'],cwd=metal,check=True)
    if '-mobile2.metallib-archive' not in (metal/'MetalRender.mm').read_text():
        subprocess.run(['patch','-p0','-F0','-i',engine/'ios-mobile-archive.patch'],cwd=metal,check=True)
    header=metal/'WMUVRegions.inc'
    if not header.exists() or header.read_bytes() != (engine/header.name).read_bytes():
        shutil.copyfile(engine/header.name,header)
    if 'WMUVRegions.inc' not in (metal/'MetalRender.mm').read_text():
        subprocess.run(['patch','-p0','-F0','-i',engine/'ios-uv-regions.patch'],cwd=metal,check=True)
    header=metal/'WMVerifyBase.inc'
    if not header.exists() or header.read_bytes() != (engine/header.name).read_bytes():
        shutil.copyfile(engine/header.name,header)
    if 'WMVerifyBase.inc' not in (metal/'MetalRender.mm').read_text():
        subprocess.run(['patch','-p0','-F0','-i',engine/'ios-verify-base.patch'],cwd=metal,check=True)
    subprocess.run(['ninja','-C',cmake,'wpMetalRender','wescene-renderer'],check=True)
    link()
