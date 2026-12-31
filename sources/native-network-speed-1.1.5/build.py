"""Build a runtime upgrade using the released settings bundle without changes."""
from pathlib import Path
import io,sys,tarfile,gzip,hashlib,subprocess as sp
root=Path(__file__).resolve().parent
out=Path(sys.argv[1]).resolve()
out.mkdir(parents=True,exist_ok=True)
base=Path(sys.argv[2]).resolve()
assert hashlib.sha256(base.read_bytes()).hexdigest()=='129f76ee7a71fd236839e65232d4b64593b23c523071316aba6115d4175ed2b6'
sdk=sp.check_output(['xcrun','--sdk','iphoneos','--show-sdk-path'],text=True).strip()
arches=[]
for cpu in ('arm64','arm64e'):
 dest=out/(cpu+'.dylib')
 sp.run(['xcrun','clang','-target',cpu+'-apple-ios16.0','-isysroot',sdk,'-Os','-Wall','-Wextra','-Werror','-fobjc-arc','-dynamiclib','-framework','UIKit','-framework','Foundation','-framework','CoreFoundation','-framework','CoreGraphics','-Wl,-install_name,/var/jb/usr/lib/TweakInject/TonyNetStatus.dylib','-o',dest,root/'TonyNetStatus.m'],check=True)
 arches.append(dest)
lib=out/'TonyNetStatus.dylib'
sp.run(['xcrun','lipo','-create',*arches,'-output',lib],check=True)
sp.run(['codesign','-f','-s','-',lib],check=True)
sp.run(['codesign','--verify',lib],check=True)
def replace_tar(part,filename,change):
 data=sp.check_output(['ar','-p',base,part])
 buf=io.BytesIO()
 count=0
 with tarfile.open(fileobj=io.BytesIO(data)) as src,tarfile.open(fileobj=buf,mode='w',format=tarfile.USTAR_FORMAT) as dst:
  for m in src:
   b=src.extractfile(m).read() if m.isfile() else b''
   if m.name.removeprefix('./')==filename:
    count+=1
    b=change(b);m.size=len(b)
   dst.addfile(m,io.BytesIO(b))
 assert count==1
 return gzip.compress(buf.getvalue(),mtime=0)
def metadata(b):
 lines=b.decode().splitlines()
 assert 'Version: 1.1.4+settings3' in lines
 return (''.join(('Description: Live network speed for the outer status bar and active full-screen iPad apps on supported versions.' if l.startswith('Description:') else l.replace('1.1.4+settings3','1.1.5').replace('= 1.1.4)','= 1.1.5)'))+'\n' for l in lines)).encode()
result=bytearray(b'!<arch>\n')
for name,b in [('debian-binary',b'2.0\n'),('control.tar.gz',replace_tar('control.tar.gz','control',metadata)),('data.tar.gz',replace_tar('data.tar.gz','var/jb/usr/lib/TweakInject/TonyNetStatus.dylib',lambda _:lib.read_bytes()))]:
 result+=(name.ljust(16)+'0'.ljust(12)+'0'.ljust(6)+'0'.ljust(6)+'100644'.ljust(8)+str(len(b)).ljust(10)+'`\n').encode()+b
 if len(b)%2:result+=b'\n'
(out/'com.tony.netstatus_1.1.5_iphoneos-arm64.deb').write_bytes(result)
