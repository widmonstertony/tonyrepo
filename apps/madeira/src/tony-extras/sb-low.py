"""Generate candidates from local backed up INIs. Never edit input files."""
from pathlib import Path
import sys,re
def candidates(gs,en):
 assert b'[/Script/SB.SBGameUserSettings]' in gs and b'[systemsettings]' not in en.lower()
 gs=re.sub(rb'(?m)^(EnviromentObjectDetail|CharacterObjectDetail|EnviromentTextures|CharacterTextures|ShadowQuality|EffectQuality|EnvironmentQuality|Lighting|FoliageQuality|AmbientOcclusion|ScreenSpaceReflection|MaterialQuality|AntiAliasing|AnimationQuality)=SB_GAMEUSERSETTINGS_\w+',rb'\1=SB_GAMEUSERSETTINGS_LOW',gs)
 gs=re.sub(rb'(?m)^(sg\.[a-zA-Z]+Quality)=3\b',rb'\1=0',gs)
 gs=gs.replace(b'sg.ResolutionQuality=100.000000',b'sg.ResolutionQuality=75.000000')
 assert gs.count(b'=SB_GAMEUSERSETTINGS_LOW')>=14
 en=en.rstrip()+b'\r\n\r\n[SystemSettings]\r\nr.Streaming.PoolSize=512\r\nr.Streaming.LimitPoolSizeToVRAM=1\r\nr.ShadowQuality=0\r\nr.SSR.Quality=0\r\nr.VolumetricFog=0\r\nr.MotionBlurQuality=0\r\n'
 return gs,en
if __name__=='__main__':
 source,target=map(Path,sys.argv[1:])
 names=['GameUserSettings.ini','Engine.ini']
 changes=candidates(*(source.joinpath(n).read_bytes() for n in names))
 target.mkdir(exist_ok=False)
 for name,data in zip(names,changes):
  with (target/name).open('xb') as f:f.write(data)
