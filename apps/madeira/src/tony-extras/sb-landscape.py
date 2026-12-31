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

def landscape(en,gs):
 assert b'r.Streaming.PoolSize=512' in en
 en=en.replace(b'r.Streaming.PoolSize=512',b'r.Streaming.PoolSize=896')
 en=en.rstrip()+b'\r\nr.ViewDistanceScale=1.0\r\nr.StaticMeshLODDistanceScale=1.0\r\nr.Streaming.MipBias=0\r\nr.MaxAnisotropy=4\r\nr.SkyAtmosphere=1\r\nr.Fog=1\r\n'
 for k in (b'EnviromentObjectDetail',b'EnviromentTextures',b'EnvironmentQuality',b'FoliageQuality'):
  assert gs.count(k+b'=SB_GAMEUSERSETTINGS_LOW')==1
  gs=gs.replace(k+b'=SB_GAMEUSERSETTINGS_LOW',k+b'=SB_GAMEUSERSETTINGS_MEDIUM')
 for k,v in ((b'ViewDistance',b'2'),(b'Texture',b'1'),(b'Foliage',b'1')):
  key=b'sg.'+k+b'Quality='
  assert gs.count(key+b'0')==1
  gs=gs.replace(key+b'0',key+v)
 return en,gs

if __name__=="__main__":
 source,target=map(Path,sys.argv[1:])
 gs,en=candidates((source/'GameUserSettings.ini').read_bytes(),(source/'Engine.ini').read_bytes())
 en,gs=landscape(en.rstrip()+b'\r\nr.HighQualityLightMaps=0\r\nr.IndirectLightingCache=0\r\nr.VolumetricLightmap=0\r\nr.PostProcessAAQuality=4\r\nr.DefaultFeature.AntiAliasing=2\r\nr.TemporalAA.Upsampling=1',gs)
 target.mkdir(exist_ok=False)
 for name,data in [('Engine.ini',en),('GameUserSettings.ini',gs)]:
  with (target/name).open('xb') as f:f.write(data)
