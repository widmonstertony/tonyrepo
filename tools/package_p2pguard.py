#!/usr/bin/env python3
"""Build the rootless package and update just its stanza in Tony Repo."""
import bz2, email.utils, gzip, hashlib, io, pathlib, plistlib, re, tarfile, zipfile

root = pathlib.Path(__file__).resolve().parents[1]
pkg = 'com.tony.p2pguard'
version = '0.6.2-1'
ipa = root/'apps/TonTon-P2PGuard-0.6.2-21.ipa'
deb = root/f'debs/{pkg}_{version}_iphoneos-arm64.deb'
base = 'var/jb/Applications/TonTonP2PGuard.app'
url = 'https://widmonstertony.github.io/tonyrepo/'
expected = {'GuardSystem','GuardData','GuardControl'}
# Leave empty while binary distribution is paused. Record the exact same
# release IPA hash after testing installation, filter activation, ordinary
# traffic, background BT in both directions and offline maps on each device.
verified_ipa_sha256 = {}
if not __debug__:
    raise SystemExit("Package validation requires Python assertions")
if set(verified_ipa_sha256) != {"iPhone", "iPad"}:
    raise SystemExit("Source only: awaiting iPhone and iPad release tests")
if set(verified_ipa_sha256.values()) != {hashlib.sha256(ipa.read_bytes()).hexdigest()}:
    raise SystemExit("The input IPA differs from the tested release")
payload = {}
with zipfile.ZipFile(ipa) as archive:
    assert archive.testzip() is None
    for item in archive.infolist():
        if item.is_dir():
            continue
        name = item.filename
        assert name.startswith('Payload/GuardSystem.app/') and '..' not in name.split('/')
        assert not name.endswith(('.mobileprovision','.p12','.pem','.key'))
        assert not (item.external_attr >> 16) & 0o170000 == 0o120000
        relative = name[len('Payload/GuardSystem.app/'):]
        data = archive.read(item)
        if name.endswith('/Info.plist'):
            info = plistlib.loads(data)
            assert info['CFBundleVersion']=='21' and info['CFBundleShortVersionString']=='0.6.2'
            assert sorted(info['UIDeviceFamily']) == [1,2]
            assert info['CFBundleSupportedPlatforms'] == ['iPhoneOS']
        assert b'/Users/' not in data and b'-----BEGIN PRIVATE KEY' not in data
        program = relative.split('/')[-1] in expected
        if program:
            assert b'get-task-allow' not in data
        payload[base+'/'+relative] = (data,0o755 if program else 0o644)
assert {k.split('/')[-1] for k,v in payload.items() if v[1]==0o755} == expected
for asset in ('BlueMarble.jpg','coast.json','map-centers.json'):
    assert payload[base+'/'+asset][0], 'Missing offline map resource'
payload['var/jb/usr/share/doc/'+pkg+'/copyright'] = ((root/'licenses/p2pguard-GPL-3.0.txt').read_bytes(),0o644)

def tar(files):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode='w',format=tarfile.GNU_FORMAT) as t:
        dirs = {str(p) for path in files for p in pathlib.PurePosixPath(path).parents if str(p).startswith('var/jb/')}
        for path in sorted(dirs):
            entry = tarfile.TarInfo('./'+path+'/')
            entry.mode,entry.type = 0o755,tarfile.DIRTYPE
            t.addfile(entry)
        for path,(data,mode) in sorted(files.items()):
            entry=tarfile.TarInfo('./'+path)
            entry.size,entry.mode=len(data),mode
            t.addfile(entry,io.BytesIO(data))
    return gzip.compress(buf.getvalue(),mtime=0)

def script(body):
    return (('#!/bin/sh\nset -e\napp=/'+base+'\nui=/var/jb/usr/bin/uicache\n'+body+'\n').encode(),0o755)

control=f"""Package: {pkg}
Name: TonTon P2PGuard
Version: {version}
Architecture: iphoneos-arm64
Section: Utilities
Rootless: true
Priority: optional
Author: widmonstertony
Maintainer: widmonstertony
Depends: firmware (>= 16.1), uikittools
Installed-Size: {sum((len(v[0])+1023)//1024 for v in payload.values())}
Homepage: https://github.com/widmonstertony/thunder-guard/tree/main/iPad
Depiction: {url}depictions/p2pguard.html
Icon: {url}depictions/p2pguard.png
Description: iPhone / iPad network map and per-app BitTorrent controls (preview)
 Requires OS support for network content filtering and shared groups.
 No automatic filter activation. Do not install alongside the IPA.
 预览版。安装不代表过滤已启用。需要系统允许网络扩展，卸载前请先在护栏内关闭过滤。
"""
scripts={'control':(control.encode(),0o644),
'preinst':script("""[ -x "$ui" ] || { echo "uicache is required"; exit 1; }
old=$("$ui" -i org.thunderguard.ipad 2>/dev/null | sed -n 's/^Path: //p')
case "$old" in
  ""|"$app") ;;
  *) if [ ! "$old" -ef "$app" ]; then
       echo "TonTon P2PGuard is installed in another location. Keep one installation only."
       exit 1
     fi ;;
esac"""),
'postinst':script('"$ui" -p "$app"\necho "Open P2PGuard to check filter availability. No filter has been enabled by the installer."'),
'prerm':script('if [ "$1" = remove ] && [ -x "$ui" ]; then "$ui" -u "$app"; fi')}
binary=bytearray(b'!<arch>\n')
for name,blob in [('debian-binary',b'2.0\n'),('control.tar.gz',tar(scripts)),('data.tar.gz',tar(payload))]:
    binary.extend(f'{name:<16}{0:<12}{0:<6}{0:<6}{"100644":<8}{len(blob):<10}' .encode()+b'\x60\n'+blob)
    if len(blob)%2:
        binary.extend(b'\n')
deb.write_bytes(binary)
stanza=control+f'Filename: {deb.relative_to(root)}\nSize: {len(binary)}\n'
algs={'MD5Sum':'md5','SHA1':'sha1','SHA256':'sha256'}
for heading,alg in algs.items():
    stanza+=('MD5sum' if alg=='md5' else heading)+': '+hashlib.new(alg,binary).hexdigest()+'\n'
original=(root/'Packages').read_text()
rest=[s for s in original.strip().split('\n\n') if not s.startswith(f'Package: {pkg}\n')]
new=(stanza+'\n'+'\n\n'.join(rest)+'\n').encode()
indexes={'Packages':new,'Packages.gz':gzip.compress(new,mtime=0),'Packages.bz2':bz2.compress(new)}
for name,data in indexes.items():
    (root/name).write_bytes(data)
release=(root/'Release').read_text().split('MD5Sum:')[0]
release=re.sub(r'^Date: .*','Date: '+email.utils.formatdate(usegmt=True),release,flags=re.M)
for heading,alg in algs.items():
    release+=heading+':\n'
    for name,data in indexes.items():
        release+=f' {hashlib.new(alg,data).hexdigest()} {len(data)} {name}\n'
(root/'Release').write_text(release)
for path in [ipa,deb]:
    print(hashlib.sha256(path.read_bytes()).hexdigest(),path.name)
