#!/usr/bin/env python3
"""Compile universal arm64+arm64e Tony MacPointer 1.0.7 (iPadOS 26 arrow cursor) and refresh APT index."""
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
PACKAGE = 'com.tony.macpointer'
VERSION = '1.0.7-1+icons2'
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
        clang, sdk, 'MacPointer.dylib', 'src/MacPointer.m',
        ['-framework', 'QuartzCore', '-framework', 'CoreGraphics', '-dynamiclib',
         '-Wl,-install_name,/var/jb/usr/lib/TweakInject/MacPointer.dylib'],
    )
    compile_universal(
        clang, sdk, 'MacPointerSettings', 'src/MPSettingsBundle.m',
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
        files[rel] = (payload, 0o644)

    # Verify the PreferenceLoader entry together with its bitmap variants.
    entry=plistlib.loads(files['var/jb/Library/PreferenceLoader/Preferences/MacPointer.plist'][0])['entry']
    if entry.get('icon') != 'icon.png':
        raise ValueError("Missing MacPointer Settings icon reference")
    for suffix in ('', '@2x', '@3x'):
        icon = f"var/jb/Library/PreferenceBundles/{entry['bundle']}.bundle/icon{suffix}.png"
        if not files[icon][0].startswith(bytes.fromhex('89504e470d0a1a0a')):
            raise ValueError(icon)
    control = (
        f'Package: {PACKAGE}\n'
        'Name: Tony MacPointer\n'
        f'Version: {VERSION}\n'
        'Architecture: iphoneos-arm64\n'
        'Description: Backports iPadOS 26 macOS-style crisp arrow mouse pointer to iPadOS 16-17 rootless '
        '(arm64/arm64e). Injects ONLY into pointeruid (never SpringBoard or VirtualMac), preserves native '
        'I-beam, magnetic button hover morphing, app-icon lift, and auto-hide, with Settings toggle, color '
        'style (black/white), and size scale.\n'
        'Maintainer: widmonstertony\n'
        'Author: widmonstertony\n'
        'Section: Tweaks\n'
        'Depends: firmware (>= 16.0), firmware (<< 18.0), ellekit (>= 1.2), preferenceloader\n'
        'Priority: optional\n'
        'Rootless: true\n'
    )
    controls['control'] = (control.encode(), 0o644)

    files['var/jb/usr/lib/TweakInject/MacPointer.dylib'] = ((OUT / 'MacPointer.dylib').read_bytes(), 0o755)
    files['var/jb/Library/PreferenceBundles/MacPointerSettings.bundle/MacPointerSettings'] = (
        (OUT / 'MacPointerSettings').read_bytes(), 0o755
    )
    return write_deb(write_tar(controls), write_tar(files)), control


if __name__ == '__main__':
    pkg, ctrl = make_package()
    file=SOURCE / f'{PACKAGE}_{VERSION}_iphoneos-arm64.deb'
    file.write_bytes(pkg)
    print(file.name,len(pkg),hashlib.sha256(pkg).hexdigest())
