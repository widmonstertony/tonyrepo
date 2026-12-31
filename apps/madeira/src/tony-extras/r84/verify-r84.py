from pathlib import Path as P
import hashlib,zipfile,plistlib
ipa=P(__import__('sys').argv[1])
with zipfile.ZipFile(ipa) as z:
 root='Payload/Madeira.app/'
 assert plistlib.loads(z.read(root+'Info.plist'))['CFBundleVersion']=='331.84'
 for n in ['d3d12.dll','madeira_d3d12.dll']:
  b=z.read(root+'arm64ec-windows/'+n)
  assert b==(P('build/madeira-d3d12/out-pe')/n).read_bytes() and b'winpad-rg' in b and b'winpad-r32' in b and b'd3d12-r32-linear' in b
  print(n,len(b),hashlib.sha256(b).hexdigest()[:16])
 print(hashlib.file_digest(ipa.open('rb'),'sha256').hexdigest(),ipa.name)
