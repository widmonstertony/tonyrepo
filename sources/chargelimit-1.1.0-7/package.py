#!/usr/bin/env python3
"""Compile universal arm64+arm64e ChargeLimitControl 1.1.0 (Battery Health UI + Charge-to-100%-Once) and refresh APT index."""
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
PACKAGE = 'com.tony.chargelimit'
VERSION = '1.1.0-7'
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


def write_tar(files):
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode='w', format=tarfile.USTAR_FORMAT) as archive:
        directories = set()
        for name in files:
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


def compile_universal_binary(clang, sdk, name, src_rel, extra_flags=None, with_entitlements=True):
    entitlements = str(SOURCE / 'entitlements.plist')
    plistlib.loads((SOURCE / 'entitlements.plist').read_bytes())
    slices = []
    for arch in ARCHS:
        out_slice = OUT / f'{name}.{arch}'
        subprocess.run([
            clang, '-isysroot', sdk,
            '-target', f'{arch}-apple-ios16.0',
            '-fobjc-arc', '-fblocks',
            '-Wall', '-Wextra', '-Werror', '-Werror=arc-non-pod-memaccess', '-O2',
            '-framework', 'Foundation', '-framework', 'CoreFoundation', '-framework', 'IOKit',
            *(extra_flags or []),
            str(SOURCE / src_rel),
            '-o', str(out_slice),
        ], check=True, cwd=SOURCE)
        slices.append(str(out_slice))
    fat_out = str(OUT / name)
    subprocess.run(['lipo', '-create', *slices, '-output', fat_out], check=True)
    if with_entitlements:
        subprocess.run(['codesign', '-f', '-s', '-', '--entitlements', entitlements, fat_out], check=True)
    else:
        subprocess.run(['codesign', '-f', '-s', '-', fat_out], check=True)
    subprocess.run(['codesign', '--verify', '--strict', fat_out], check=True)


def compile_binaries():
    OUT.mkdir(exist_ok=True)
    sdk = resolve_sdk()
    clang = os.environ.get('CHARGELIMIT_CLANG') or subprocess.check_output(
        ['xcrun', '--find', 'clang'], text=True
    ).strip()
    compile_universal_binary(clang, sdk, 'chargelimitd', 'src/chargelimitd.m')
    compile_universal_binary(clang, sdk, 'chargelimitctl', 'src/chargelimitctl.m')
    compile_universal_binary(
        clang, sdk, 'ChargeLimitSettings', 'src/CLSettingsBundle.m',
        extra_flags=['-framework', 'UIKit', '-bundle'],
        with_entitlements=False,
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
            files[rel] = (payload, 0o644)

    control = (
        'Package: com.tony.chargelimit\n'
        'Name: ChargeLimitControl\n'
        f'Version: {VERSION}\n'
        'Architecture: iphoneos-arm64\n'
        'Description: Universal arm64/arm64e battery charge limiter for iPadOS/iOS 16–17 rootless. '
        'Backports iPadOS 18/26 Battery Health (maximum capacity %, cycle count, live mA/W bypass telemetry) '
        'and one-tap Charge to 100% Once directly into Settings, with current verification and accessory-friendly automatic stopping.'
        ' Experimental iPhone10,6 protection may stop below the target (e.g. 69% for an 80% limit).\n'
        'Maintainer: widmonstertony\n'
        'Author: widmonstertony\n'
        'Section: Utilities\n'
        'Depends: firmware (>= 16.0), firmware (<< 18.0), preferenceloader\n'
        'Priority: optional\n'
        'Rootless: true\n'
    )
    controls['control'] = (control.encode(), 0o644)

    files['var/jb/usr/libexec/chargelimitd'] = ((OUT / 'chargelimitd').read_bytes(), 0o755)
    files['var/jb/usr/bin/chargelimitctl'] = ((OUT / 'chargelimitctl').read_bytes(), 0o755)
    files['var/jb/Library/PreferenceBundles/ChargeLimitSettings.bundle/ChargeLimitSettings'] = (
        (OUT / 'ChargeLimitSettings').read_bytes(), 0o755
    )
    return write_deb(write_tar(controls), write_tar(files)), control


def update_index(package, control, release_date):
    path = deb_path(VERSION)
    index = REPO / 'Packages'
    stanzas = index.read_text().strip().split('\n\n')
    depiction = 'https://widmonstertony.github.io/tonyrepo/depictions/chargelimit.html'
    stanza = control + f'Depiction: {depiction}\nFilename: {path.relative_to(REPO)}\nSize: {len(package)}'
    for label, algorithm in [('MD5sum', 'md5'), ('SHA1', 'sha1'), ('SHA256', 'sha256')]:
        stanza += f'\n{label}: {hashlib.new(algorithm, package).hexdigest()}'

    positions = [i for i, s in enumerate(stanzas) if s.splitlines()[0] == f'Package: {PACKAGE}']
    if len(positions) == 1:
        stanzas[positions[0]] = stanza
    elif len(positions) == 0:
        stanzas.append(stanza)
    else:
        raise ValueError(f'Multiple stanzas found for {PACKAGE}')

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
