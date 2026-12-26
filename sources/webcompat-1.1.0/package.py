#!/usr/bin/env python3
"""Package com.tony.webcompat 1.2.0-1: unified iPadOS 16-17 Safari/WebKit modern API Polyfills pack."""
import bz2, plistlib, subprocess, tempfile
import gzip
import hashlib
import io
import posixpath
import tarfile
from datetime import datetime, timezone
from email.utils import format_datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent
PACKAGE = 'com.tony.webcompat'
VERSION = '1.2.0-1'

CONTROL = f'''Package: {PACKAGE}
Name: Tony Web & Login Compat
Version: {VERSION}
Architecture: iphoneos-arm64
Maintainer: widmonstertony
Author: widmonstertony
Section: Tweaks
Priority: optional
Depends: firmware (>= 16.0), firmware (<< 18.0), mobilesubstrate (>= 0.9.5000)
Description: 自带网页脚本加载器，无需另装 Polyfills 或添加其他源。兼容现有 Polyfills。 Built-in iOS/iPadOS 16-17 WebKit script loader. Uses existing Polyfills if loaded. Backports Safari 16.4/17/18/26 APIs: Constructable Stylesheets, attachInternals, SharedWorker (16.1), Popover, checkVisibility, URL.parse/canParse, AbortSignal.any/timeout, requestIdleCallback, Promise.withResolvers/try, Object/Map.groupBy, Set methods, RegExp.escape, and ES2023 Array shims.
Rootless: true
'''


def write_tar(files):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode='w', format=tarfile.USTAR_FORMAT) as out:
        dirs = set()
        for name, _, _ in files:
            parent = posixpath.dirname(name)
            while parent.startswith('var/jb/'):
                dirs.add(parent)
                parent = posixpath.dirname(parent)
        for d in sorted(dirs):
            e = tarfile.TarInfo('./' + d + '/')
            e.type, e.mode = tarfile.DIRTYPE, 0o755
            e.uid = e.gid = 0
            e.uname, e.gname = 'root', 'wheel'
            out.addfile(e)
        for name, data, mode in sorted(files):
            e = tarfile.TarInfo('./' + name)
            e.size, e.mode = len(data), mode
            e.uid = e.gid = 0
            e.uname, e.gname = 'root', 'wheel'
            out.addfile(e, io.BytesIO(data))
    return gzip.compress(buf.getvalue(), mtime=0)


def write_deb(control_gz, data_gz):
    out = bytearray(b'!<arch>\n')
    for name, payload in [('debian-binary', b'2.0\n'), ('control.tar.gz', control_gz), ('data.tar.gz', data_gz)]:
        out += f'{name:<16}{0:<12}{0:<6}{0:<6}{"100644":<8}{len(payload):<10}`\n'.encode()
        out += payload
        if len(payload) % 2:
            out += b'\n'
    return bytes(out)


def build_loader():
    with tempfile.TemporaryDirectory() as temp:
        work = Path(temp)
        with (work / 'Embedded.h').open('w') as header:
            for name, filename in [('TWEarly','A_1_SharedWorker161.js'),('TWCompat','A_2_WebCompat16.js')]:
                data = (ROOT / 'scripts' / filename).read_bytes()
                header.write(f'static const unsigned char {name}Data[] = {{' + ','.join(map(str,data)) + '};\n')
                header.write(f'#define {name} [[NSString alloc] initWithBytes:{name}Data length:sizeof({name}Data) encoding:NSUTF8StringEncoding]\n')
        binary = work / 'TonyWebCompat.dylib'
        subprocess.run(['xcrun','--sdk','iphoneos','clang','-dynamiclib','-arch','arm64','-arch','arm64e',
            '-miphoneos-version-min=16.0','-fobjc-arc','-Os','-Wall','-Wextra','-Werror',
            '-framework','UIKit','-framework','Foundation','-framework','WebKit','-I',temp,
            '-Wl,-install_name,/var/jb/usr/lib/TweakInject/TonyWebCompat.dylib',
            str(ROOT/'Loader.m'),'-o',str(binary)],check=True)
        subprocess.run(['codesign','-f','-s','-',binary],check=True)
        subprocess.run(['codesign','--verify','--strict',binary],check=True)
        return binary.read_bytes()


def build():
    data_files = [
        ('var/jb/usr/lib/TweakInject/TonyWebCompat.dylib',build_loader(),0o755),
        ('var/jb/usr/lib/TweakInject/TonyWebCompat.plist',
         plistlib.dumps({'Filter':{'Bundles':['com.apple.mobilesafari','com.apple.SafariViewService','com.apple.WebKit']}}),0o644),
        ('var/jb/Library/Application Support/Polyfills/scripts-priority/16.2/A_1_SharedWorker161.js',
         (ROOT / 'scripts/A_1_SharedWorker161.js').read_bytes(), 0o644),
        ('var/jb/Library/Application Support/Polyfills/scripts-priority/16.4/A_2_WebCompat16.js',
         (ROOT / 'scripts/A_2_WebCompat16.js').read_bytes(), 0o644),
        ('var/jb/Library/Application Support/Polyfills/scripts-priority/18.0/A_2_WebCompat16.js',
         (ROOT / 'scripts/A_2_WebCompat16.js').read_bytes(), 0o644),
    ]
    pkg_bytes = write_deb(write_tar([('control', CONTROL.encode(), 0o644)]), write_tar(data_files))
    out_path = REPO / 'debs' / f'{PACKAGE}_{VERSION}_iphoneos-arm64.deb'
    out_path.write_bytes(pkg_bytes)

    index_path = REPO / 'Packages'
    stanzas = [s for s in index_path.read_text().strip().split('\n\n')
               if not s.startswith(f'Package: {PACKAGE}\n')]
    stanza = CONTROL + 'Depiction: https://widmonstertony.github.io/tonyrepo/depictions/webcompat.html\n' + f'Filename: {out_path.relative_to(REPO)}\nSize: {len(pkg_bytes)}'
    for label, alg in [('MD5sum', 'md5'), ('SHA1', 'sha1'), ('SHA256', 'sha256')]:
        stanza += f'\n{label}: {hashlib.new(alg, pkg_bytes).hexdigest()}'
    stanzas.append(stanza)

    plain = ('\n\n'.join(stanzas) + '\n').encode()
    indexes = {'Packages': plain, 'Packages.gz': gzip.compress(plain, mtime=0), 'Packages.bz2': bz2.compress(plain)}
    rel = REPO / 'Release'
    lines = rel.read_text().split('MD5Sum:', 1)[0].rstrip().splitlines()
    now = format_datetime(datetime.now(timezone.utc), usegmt=True)
    for i, line in enumerate(lines):
        if line.startswith('Date:'):
            lines[i] = f'Date: {now}'
    for label, alg in [('MD5Sum', 'md5'), ('SHA1', 'sha1'), ('SHA256', 'sha256')]:
        lines.append(label + ':')
        for fn, payload in indexes.items():
            lines.append(f' {hashlib.new(alg, payload).hexdigest()} {len(payload)} {fn}')
    for fn, payload in indexes.items():
        (REPO / fn).write_bytes(payload)
    rel.write_text('\n'.join(lines) + '\n')
    print(hashlib.sha256(pkg_bytes).hexdigest(), out_path.relative_to(REPO))


if __name__ == '__main__':
    build()
