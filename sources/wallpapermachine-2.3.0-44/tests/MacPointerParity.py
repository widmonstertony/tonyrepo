"""Compare the iOS renderer against the Mac sources plus the event adapter.

Run from this checkout after engine/rebuild.py. No wallpaper files are needed.
"""
from pathlib import Path
import shutil
import subprocess
import tempfile

source = Path(__file__).resolve().parents[1]
renderer = Path('Renderer/Engine/src')
mac = source.parents[2]/'WallpaperMachine'/renderer
ios = source/'build/wm-engine-src'/renderer
patch = source/'engine/ios-pointer.patch'
extensions = {'.cc', '.cpp', '.c', '.mm', '.h', '.hpp', '.inc'}

def files(root, area):
    return {path.relative_to(root) for path in (root/area).rglob('*') if path.suffix in extensions}

with tempfile.TemporaryDirectory() as temp:
    expected = Path(temp)
    modified = [Path(line[4:]) for line in patch.read_text().splitlines() if line.startswith('--- ')]
    assert set(modified) == {Path('Scene/SceneWallpaper.cpp'), Path('Runtime/SceneRuntimeContext.cpp'),
                             Path('Runtime/SceneRuntimeContext.hpp')}
    for name in modified:
        (expected/name).parent.mkdir(exist_ok=True, parents=True)
        shutil.copyfile(mac/name, expected/name)
    subprocess.run(['patch','-p0','-F0','-i',str(patch)],cwd=temp,check=True)
    for name in ['WPShaderValueUpdater.cpp','MetalRender/MetalRender.mm']:
        path=Path('Scene')/name
        (expected/path).parent.mkdir(parents=True,exist_ok=True)
        shutil.copyfile(mac/path,expected/path)
        modified.append(path)
    # The prepared iOS checkout guards an API missing before iOS 16.4.
    # ios-texture.patch consumes those two guards and replaces them with WMNativeBC.
    metal=expected/'Scene/MetalRender/MetalRender.mm'
    signature='ToMetalImageFormat(parsed->header.format, device.supportsBCTextureCompression,'
    assert metal.read_text().count(signature)==2
    metal.write_text(metal.read_text().replace(signature,
        'ToMetalImageFormat(parsed->header.format, ([device respondsToSelector:@selector(supportsBCTextureCompression)] ? device.supportsBCTextureCompression : NO),'))
    for item in ['ios-texture.patch','ios-particle.patch','ios-budget.patch','ios-leave.patch']:
        folder=expected/'Scene'
        if item!='ios-leave.patch':folder=folder/'MetalRender'
        subprocess.run(['patch','-p0','-F0','-i',str(source/'engine'/item)],cwd=folder,check=True)
    subprocess.run(['patch','-p0','-F0','-i',str(source/'engine/ios-hover.patch')],cwd=expected/'Scene',check=True)
    subprocess.run(['patch','-p0','-F0','-i',str(source/'engine/ios-output.patch')],cwd=metal.parent,check=True)
    subprocess.run(['patch','-p0','-F0','-i',str(source/'engine/ios-compact.patch')],cwd=metal.parent,check=True)
    physical = Path('Scene/Parse/WPPuppet.cpp')
    (expected/physical).parent.mkdir(parents=True)
    shutil.copyfile(mac/physical, expected/physical)
    shutil.copy(source/'engine/WMMobilePhysics.hpp',(expected/physical).parent)
    subprocess.run(['patch','-p0','-F0','-i',str(source/'engine/ios-physics.patch')],
                   cwd=(expected/physical).parent,check=True)
    shutil.copyfile(mac/physical.with_suffix('.hpp'), expected/physical.with_suffix('.hpp'))
    subprocess.run(['patch','-p0','-F0','-i',str(source/'engine/ios-response.patch')],cwd=expected,check=True)
    subprocess.run(['patch','-p0','-F0','-i',str(source/'engine/ios-hover-lifetime.patch')],cwd=expected,check=True)
    subprocess.run(['patch','-p0','-F0','-i',str(source/'engine/ios-regions.patch')],cwd=metal.parent,check=True)
    assert (ios/'Scene/MetalRender/WMEffectRegions.inc').read_bytes()==(source/'engine/WMEffectRegions.inc').read_bytes()
    subprocess.run(['patch','-p0','-F0','-i',str(source/'engine/ios-tiles.patch')],cwd=metal.parent,check=True)
    subprocess.run(['patch','-p0','-F0','-i',str(source/'engine/ios-pacing.patch')],cwd=metal.parent,check=True)
    assert (ios/'Scene/MetalRender/WMMobilePasses.inc').read_bytes()==(source/'engine/WMMobilePasses.inc').read_bytes()
    subprocess.run(['patch','-p0','-F0','-i',str(source/'engine/ios-mobile-passes.patch')],cwd=metal.parent,check=True)
    assert (ios/'Scene/MetalRender/WMStockEffects.inc').read_bytes()==(source/'engine/WMStockEffects.inc').read_bytes()
    subprocess.run(['patch','-p0','-F0','-i',str(source/'engine/ios-stock-effects.patch')],cwd=metal.parent,check=True)
    subprocess.run(['patch','-p0','-F0','-i',str(source/'engine/ios-water-masks.patch')],cwd=metal.parent,check=True)
    subprocess.run(['patch','-p0','-F0','-i',str(source/'engine/ios-mobile-archive.patch')],cwd=metal.parent,check=True)
    assert (ios/'Scene/MetalRender/WMUVRegions.inc').read_bytes()==(source/'engine/WMUVRegions.inc').read_bytes()
    subprocess.run(['patch','-p0','-F0','-i',str(source/'engine/ios-uv-regions.patch')],cwd=metal.parent,check=True)
    assert (ios/'Scene/MetalRender/WMVerifyBase.inc').read_bytes()==(source/'engine/WMVerifyBase.inc').read_bytes()
    subprocess.run(['patch','-p0','-F0','-i',str(source/'engine/ios-verify-base.patch')],cwd=metal.parent,check=True)
    for area in ['Scripting','Scene/Parse','Runtime']:
        names=files(mac,area)
        if area=='Scene/Parse':
            names.add(Path('Scene/Parse/WMMobilePhysics.hpp'))
        assert names and names == files(ios,area), area
        for name in names:
            base = expected if (expected/name).exists() else mac
            assert (ios/name).read_bytes() == (base/name).read_bytes(), name
        print(f'PASS {area} ({len(names)} files)')
    for name in modified:
        assert (ios/name).read_bytes() == (expected/name).read_bytes(), name
    assert (ios/'Scene/WMPointerFrames.hpp').read_bytes() == (source/'engine/WMPointerFrames.hpp').read_bytes()
    print('PASS Mac renderer + iOS pointer adapter')
