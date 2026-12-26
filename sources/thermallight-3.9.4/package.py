#!/usr/bin/env python3
"""Compile universal arm64+arm64e ThermalLightControl 3.9.6 (with live Max-Nit Settings bundle) and refresh APT index."""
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
PACKAGE = 'com.tony.thermalcontrol'
VERSION = '3.9.6-2'
ARCHS = ('arm64', 'arm64e')


def deb_path(version):
    return REPO / 'debs' / f'{PACKAGE}_{version}_iphoneos-arm64.deb'


def read_deb(path):
    raw = path.read_bytes()
    if not raw.startswith(b'!<arch>\n'):
        raise ValueError(f'Invalid archive: {path}')
    offset, members = 8, {}
    while offset < len(raw):
        header = raw[offset:offset + 60]
        name = header[:16].decode().strip().rstrip('/')
        size = int(header[48:58])
        if header[58:] != b'`\n' or name in members or offset + 60 + size > len(raw):
            raise ValueError(f'Invalid member: {name}')
        members[name] = raw[offset + 60:offset + 60 + size]
        offset += 60 + size + size % 2
    return members


def read_tar(payload):
    with tarfile.open(fileobj=io.BytesIO(payload)) as archive:
        return {
            entry.name.removeprefix('./'): (archive.extractfile(entry).read(), entry.mode)
            for entry in archive if entry.isfile()
        }


def write_tar(files, links=None):
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode='w', format=tarfile.USTAR_FORMAT) as archive:
        directories = set()
        for name in set(files).union(links or {}):
            parent = posixpath.dirname(name)
            while parent.startswith('var/jb/'):
                directories.add(parent)
                parent = posixpath.dirname(parent)
        for name in sorted(directories):
            entry = tarfile.TarInfo('./' + name + '/')
            entry.type, entry.mode = tarfile.DIRTYPE, 0o755
            entry.uid = entry.gid = 0
            entry.uname, entry.gname = 'root', 'wheel'
            archive.addfile(entry)
        for name, (payload, mode) in sorted(files.items()):
            entry = tarfile.TarInfo('./' + name)
            entry.size, entry.mode = len(payload), mode
            entry.uid = entry.gid = 0
            entry.uname, entry.gname = 'root', 'wheel'
            archive.addfile(entry, io.BytesIO(payload))
        for name, target in sorted((links or {}).items()):
            entry = tarfile.TarInfo('./' + name)
            entry.type, entry.linkname, entry.mode = tarfile.SYMTYPE, target, 0o777
            entry.uid = entry.gid = 0
            entry.uname, entry.gname = 'root', 'wheel'
            archive.addfile(entry)
    return gzip.compress(buffer.getvalue(), mtime=0)


def write_deb(control, data):
    output = io.BytesIO()
    output.write(b'!<arch>\n')
    for name, payload in [('debian-binary', b'2.0\n'), ('control.tar.gz', control),
                          ('data.tar.gz', data)]:
        header = f'{name:<16}{0:<12}{0:<6}{0:<6}{"100644":<8}{len(payload):<10}`\n'
        output.write(header.encode())
        output.write(payload)
        if len(payload) % 2:
            output.write(b'\n')
    return output.getvalue()


def resolve_sdk():
    env_sdk = os.environ.get('SDKROOT')
    if env_sdk:
        return str(Path(env_sdk).resolve())
    return subprocess.check_output(
        ['xcrun', '--sdk', 'iphoneos', '--show-sdk-path'], text=True
    ).strip()


def compile_universal_binary(clang, sdk, name, src_rel, extra_flags):
    slices = []
    for arch in ARCHS:
        out_slice = OUT / f'{name}.{arch}'
        cmd = [
            clang, '-isysroot', sdk,
            '-target', f'{arch}-apple-ios16.0',
            '-Wall', '-Wextra', '-Werror', '-O2',
            *extra_flags,
            str(SOURCE / src_rel),
            '-o', str(out_slice),
        ]
        subprocess.run(cmd, check=True, cwd=SOURCE)
        slices.append(str(out_slice))
    fat_out = str(OUT / name)
    subprocess.run(['lipo', '-create', *slices, '-output', fat_out], check=True)
    subprocess.run(['codesign', '-f', '-s', '-', fat_out], check=True)
    subprocess.run(['codesign', '--verify', '--strict', fat_out], check=True)


def compile_binaries():
    OUT.mkdir(exist_ok=True)
    sdk = resolve_sdk()
    clang = os.environ.get('THERMALLIGHT_CLANG') or subprocess.check_output(
        ['xcrun', '--find', 'clang'], text=True
    ).strip()
    objc_flags = [
        '-fobjc-arc', '-fblocks', '-Werror=arc-non-pod-memaccess',
        '-framework', 'Foundation', '-framework', 'CoreFoundation',
    ]
    compile_universal_binary(
        clang, sdk, 'ThermalLight.dylib', 'src/ThermalLight.m',
        [*objc_flags, '-dynamiclib',
         '-Wl,-install_name,/var/jb/usr/lib/TweakInject/ThermalLight.dylib'],
    )
    compile_universal_binary(
        clang, sdk, 'TonyPhoneThermal.dylib', 'src/Phone.m',
        [*objc_flags, '-framework','UIKit','-dynamiclib',
         '-Wl,-install_name,/var/jb/usr/lib/TweakInject/TonyPhoneThermal.dylib'],
    )
    compile_universal_binary(
        clang, sdk, 'thermallightctl', 'src/thermallightctl.m',
        [*objc_flags, '-framework', 'IOKit'],
    )
    compile_universal_binary(
        clang, sdk, 'thermallight-loader-lock', 'src/loader_lock.c',
        [],
    )
    compile_universal_binary(
        clang, sdk, 'ThermalLightSettings', 'src/TLSettingsBundle.m',
        [*objc_flags, '-framework', 'UIKit', '-framework', 'IOKit',
         '-bundle'],
    )


def make_package():
    compile_binaries()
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
            mode = 0o755 if p.name == 'thermallight-autoload' else 0o644
            if p.name == 'thermallight-autoload':
                subprocess.run(['/bin/sh', '-n', str(p)], check=True)
            files[rel] = (payload, mode)

    control = (
        'Package: com.tony.thermalcontrol\n'
        'Name: ThermalLightControl\n'
        f'Version: {VERSION}\n'
        'Architecture: iphoneos-arm64\n'
        'Description: iOS/iPadOS 16–17 · 自动识别设备。支持 AppleARMBacklight 面板驱动上限。手机显示电池温度和热状态，可选降温后恢复亮度。iPad 保留原有亮度控制。\n'
        'Provides: com.codex.thermalcontrol (= 3.9.6-1)\n'
        'Conflicts: com.codex.thermalcontrol (<< 3.9.6-1), com.tony.thermalcontrol.phone (<= 3.9.5-1)\n'
        'Replaces: com.codex.thermalcontrol (<< 3.9.6-1), com.tony.thermalcontrol.phone (<= 3.9.5-1)\n'
        'Maintainer: widmonstertony\n'
        'Author: widmonstertony\n'
        'Section: Tweaks\n'
        'Depends: firmware (>= 16.0), firmware (<< 18.0), ellekit (>= 1.2), '
        'preferenceloader, dopamine-basebin-link\n'
        'Priority: optional\n'
        'Rootless: true\n'
    )
    controls['control'] = (control.encode(), 0o644)

    files['var/jb/usr/lib/TweakInject/TonyPhoneThermal.dylib'] = ((OUT/'TonyPhoneThermal.dylib').read_bytes(), 0o755)
    files['var/jb/usr/lib/TweakInject/TonyPhoneThermal.plist'] = (
        plistlib.dumps({'Filter': {'Bundles': ['com.apple.springboard']}}), 0o644)
    dylib = (OUT / 'ThermalLight.dylib').read_bytes()
    files['var/jb/usr/lib/TweakInject/ThermalLight.dylib'] = (dylib, 0o755)
    files['var/jb/usr/lib/thermallight/ThermalLightCore.dylib'] = (dylib, 0o755)
    files['var/jb/usr/bin/thermallightctl'] = ((OUT / 'thermallightctl').read_bytes(), 0o755)
    files['var/jb/usr/libexec/thermallight-loader-lock'] = (
        (OUT / 'thermallight-loader-lock').read_bytes(), 0o755
    )
    files['var/jb/Library/PreferenceBundles/ThermalLightSettings.bundle/ThermalLightSettings'] = (
        (OUT / 'ThermalLightSettings').read_bytes(), 0o755
    )

    return write_deb(write_tar(controls), write_tar(files)), control


def update_index(package, control, release_date):
    path = deb_path(VERSION)
    index = REPO / 'Packages'
    stanzas = index.read_text().strip().split('\n\n')
    stanzas = [s for s in stanzas if not s.startswith(('Package: com.tony.thermalcontrol.phone\n', 'Package: com.codex.thermalcontrol\n'))]
    positions = [i for i, stanza in enumerate(stanzas)
                 if stanza.splitlines()[0] == f'Package: {PACKAGE}']
    depiction = 'https://widmonstertony.github.io/tonyrepo/depictions/thermallight.html'
    stanza = control + f'Depiction: {depiction}\nFilename: {path.relative_to(REPO)}\nSize: {len(package)}'
    for label, algorithm in [('MD5sum', 'md5'), ('SHA1', 'sha1'), ('SHA256', 'sha256')]:
        stanza += f'\n{label}: {hashlib.new(algorithm, package).hexdigest()}'
    if len(positions) == 1:
        stanzas[positions[0]] = stanza
    elif len(positions) == 0:
        stanzas.append(stanza)
    else:
        raise ValueError('Expected at most one active ThermalLightControl stanza')
    plain = ('\n\n'.join(stanzas) + '\n').encode()
    indexes = {
        'Packages': plain,
        'Packages.gz': gzip.compress(plain, mtime=0),
        'Packages.bz2': bz2.compress(plain),
    }
    release = REPO / 'Release'
    lines = release.read_text().split('MD5Sum:', 1)[0].rstrip().splitlines()
    for i, line in enumerate(lines):
        if line.startswith('Date:'):
            lines[i] = f'Date: {release_date}'
    for label, algorithm in [('MD5Sum', 'md5'), ('SHA1', 'sha1'), ('SHA256', 'sha256')]:
        lines.append(label + ':')
        for name, payload in indexes.items():
            lines.append(f' {hashlib.new(algorithm, payload).hexdigest()} {len(payload)} {name}')
    path.write_bytes(package)
    for filename, payload in indexes.items():
        (REPO / filename).write_bytes(payload)
    release.write_text('\n'.join(lines) + '\n')


if __name__ == '__main__':
    payload, fields = make_package()
    update_index(payload, fields, format_datetime(datetime.now(timezone.utc), usegmt=True))
    print(hashlib.sha256(payload).hexdigest(), deb_path(VERSION).relative_to(REPO))
