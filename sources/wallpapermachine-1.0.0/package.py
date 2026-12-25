#!/usr/bin/env python3
"""Compile universal arm64+arm64e Tony WallpaperMachine iOS 1.0.0 and refresh APT index."""
import bz2
import gzip
import hashlib
import io
import os
import plistlib
import posixpath
import subprocess
import tarfile
from datetime import datetime, timezone
from email.utils import format_datetime
from pathlib import Path

SOURCE = Path(__file__).resolve().parent
REPO = SOURCE.parent.parent
OUT = SOURCE / 'build'
PACKAGE = 'com.tony.wallpapermachine'
VERSION = '1.0.0-1'
ARCHS = ('arm64', 'arm64e')


def deb_path(version):
    return REPO / 'debs' / f'{PACKAGE}_{version}_iphoneos-arm64.deb'


def write_tar(files):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode='w', format=tarfile.USTAR_FORMAT) as archive:
        dirs = set()
        for name in files:
            parent = posixpath.dirname(name)
            while parent.startswith('var/jb/'):
                dirs.add(parent)
                parent = posixpath.dirname(parent)
        for name in sorted(dirs):
            e = tarfile.TarInfo('./' + name + '/')
            e.type, e.mode = tarfile.DIRTYPE, 0o755
            e.uid = e.gid = 0
            e.uname, e.gname = 'root', 'wheel'
            archive.addfile(e)
        for name, (payload, mode) in sorted(files.items()):
            e = tarfile.TarInfo('./' + name)
            e.size, e.mode = len(payload), mode
            e.uid = e.gid = 0
            e.uname, e.gname = 'root', 'wheel'
            archive.addfile(e, io.BytesIO(payload))
    return gzip.compress(buf.getvalue(), mtime=0)


def write_deb(control, data):
    out = io.BytesIO()
    out.write(b'!<arch>\n')
    for name, payload in [('debian-binary', b'2.0\n'), ('control.tar.gz', control), ('data.tar.gz', data)]:
        out.write(f'{name:<16}{0:<12}{0:<6}{0:<6}{"100644":<8}{len(payload):<10}`\n'.encode())
        out.write(payload)
        if len(payload) % 2:
            out.write(b'\n')
    return out.getvalue()


def resolve_sdk():
    return os.environ.get('SDKROOT') or subprocess.check_output(
        ['xcrun', '--sdk', 'iphoneos', '--show-sdk-path'], text=True
    ).strip()


def compile_universal(clang, sdk, name, src_rel, extra_flags):
    slices = []
    for arch in ARCHS:
        out_slice = OUT / f'{name}.{arch}'
        subprocess.run([
            clang, '-isysroot', sdk,
            '-target', f'{arch}-apple-ios16.0',
            '-fobjc-arc', '-fblocks',
            '-Wall', '-Wextra', '-Werror', '-Werror=arc-non-pod-memaccess', '-O2',
            '-framework', 'Foundation', '-framework', 'CoreFoundation', '-framework', 'UIKit',
            *extra_flags,
            str(SOURCE / src_rel),
            '-o', str(out_slice),
        ], check=True, cwd=SOURCE)
        slices.append(str(out_slice))
    fat_out = str(OUT / name)
    subprocess.run(['lipo', '-create', *slices, '-output', fat_out], check=True)
    subprocess.run(['codesign', '-f', '-s', '-', fat_out], check=True)
    subprocess.run(['codesign', '--verify', '--strict', fat_out], check=True)


def make_package():
    OUT.mkdir(exist_ok=True)
    sdk = resolve_sdk()
    clang = subprocess.check_output(['xcrun', '--find', 'clang'], text=True).strip()
    compile_universal(
        clang, sdk, 'WallpaperMachine.dylib', 'src/WallpaperMachine.m',
        ['-framework', 'QuartzCore', '-framework', 'AVFoundation', '-framework', 'WebKit', '-dynamiclib',
         '-Wl,-install_name,/var/jb/usr/lib/TweakInject/WallpaperMachine.dylib'],
    )
    compile_universal(
        clang, sdk, 'WallpaperMachineSettings', 'src/WMSettingsBundle.m',
        ['-bundle'],
    )

    pkg_root = SOURCE / 'package'
    controls, files = {}, {}
    for p in sorted(pkg_root.rglob('*')):
        if not p.is_file():
            continue
        rel = p.relative_to(pkg_root).as_posix()
        payload = p.read_bytes()
        if p.suffix == '.plist':
            plistlib.loads(payload)
        if rel.startswith('DEBIAN/'):
            subprocess.run(['/bin/sh', '-n', str(p)], check=True)
            controls[p.name] = (payload, 0o755)
        else:
            files[rel] = (payload, 0o644)

    # Bundle built-in demo wallpaper inside /var/jb/Library/Application Support/WallpaperMachine/
    for demo_file in sorted((SOURCE / 'demo/00_Aurora_Live').iterdir()):
        if demo_file.is_file():
            files[f'var/jb/Library/Application Support/WallpaperMachine/00_Aurora_Live/{demo_file.name}'] = (
                demo_file.read_bytes(), 0o644
            )

    control = (
        f'Package: {PACKAGE}\n'
        'Name: Tony WallpaperMachine iOS\n'
        f'Version: {VERSION}\n'
        'Architecture: iphoneos-arm64\n'
        'Description: Wallpaper Engine for iPadOS/iOS 16-17 rootless (arm64/arm64e), built for '
        'compatibility with widmonstertony/WallpaperMachine Steam Workshop folders. Plays Video '
        '(.mp4/.mov via hardware AVPlayer), interactive Web (.html with wallpaperPropertyListener '
        'bridge), and Scene (.pkg PKGV container) wallpapers behind Home Screen & Lock Screen icons, '
        'coexisting with Stella snowflakes and auto-pausing for apps, VirtualMac, and GameMode.\n'
        'Maintainer: widmonstertony\n'
        'Author: widmonstertony\n'
        'Section: Tweaks\n'
        'Depends: firmware (>= 16.0), firmware (<< 18.0), ellekit (>= 1.2), preferenceloader\n'
        'Priority: optional\n'
        'Rootless: true\n'
    )
    controls['control'] = (control.encode(), 0o644)

    files['var/jb/usr/lib/TweakInject/WallpaperMachine.dylib'] = ((OUT / 'WallpaperMachine.dylib').read_bytes(), 0o755)
    files['var/jb/Library/PreferenceBundles/WallpaperMachineSettings.bundle/WallpaperMachineSettings'] = (
        (OUT / 'WallpaperMachineSettings').read_bytes(), 0o755
    )
    return write_deb(write_tar(controls), write_tar(files)), control


def update_index(package, control, release_date):
    path = deb_path(VERSION)
    index = REPO / 'Packages'
    stanzas = [s for s in index.read_text().strip().split('\n\n')
               if not s.startswith(f'Package: {PACKAGE}\n')]
    stanza = control + f'Filename: {path.relative_to(REPO)}\nSize: {len(package)}'
    for label, alg in [('MD5sum', 'md5'), ('SHA1', 'sha1'), ('SHA256', 'sha256')]:
        stanza += f'\n{label}: {hashlib.new(alg, package).hexdigest()}'
    stanzas.append(stanza)

    plain = ('\n\n'.join(stanzas) + '\n').encode()
    indexes = {'Packages': plain, 'Packages.gz': gzip.compress(plain, mtime=0), 'Packages.bz2': bz2.compress(plain)}
    rel = REPO / 'Release'
    lines = rel.read_text().split('MD5Sum:', 1)[0].rstrip().splitlines()
    for i, line in enumerate(lines):
        if line.startswith('Date:'):
            lines[i] = f'Date: {release_date}'
    for label, alg in [('MD5Sum', 'md5'), ('SHA1', 'sha1'), ('SHA256', 'sha256')]:
        lines.append(label + ':')
        for fn, payload in indexes.items():
            lines.append(f' {hashlib.new(alg, payload).hexdigest()} {len(payload)} {fn}')
    path.write_bytes(package)
    for fn, payload in indexes.items():
        (REPO / fn).write_bytes(payload)
    rel.write_text('\n'.join(lines) + '\n')


if __name__ == '__main__':
    pkg, ctrl = make_package()
    update_index(pkg, ctrl, format_datetime(datetime.now(timezone.utc), usegmt=True))
    print(hashlib.sha256(pkg).hexdigest(), deb_path(VERSION).relative_to(REPO))
