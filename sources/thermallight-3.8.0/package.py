#!/usr/bin/env python3
"""Package both accepted ThermalLightControl payloads and refresh the APT index."""
import bz2
import gzip
import hashlib
import io
import plistlib
from datetime import datetime, timezone
from email.utils import format_datetime
from pathlib import Path
import posixpath
import subprocess
import tarfile

SOURCE = Path(__file__).resolve().parent
REPO = SOURCE.parent.parent
PACKAGE = 'com.codex.thermalcontrol'
VERSION = '3.8.0-2'
PROFILE_DIR = 'var/jb/usr/share/thermallight'
LAUNCH_DAEMON = 'var/jb/Library/LaunchDaemons/com.codex.thermallight.autoload.plist'
SHARED_FILES = (
    'var/jb/Library/PreferenceLoader/Preferences/ThermalLight.plist',
    'var/jb/usr/lib/TweakInject/ThermalLight.plist',
)
BUILDS = {
    'universal': ('3.7.1-1', '4f1458b90195bd98b695e627089abba2a8ecde85b9e64faf95a2dfb755e61b2f'),
    'native': ('3.8.0~rc2-1', '90aced4498134cc058e678f205777489b2a4487b386cd354a9fb3f979920653b'),
}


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
        # dpkg unpacks members in order. Only own directories below the
        # jailbreak prefix, leaving /var and the /var/jb symlink alone.
        directories = set()
        for name in set(files).union(links or {}):
            parent = posixpath.dirname(name)
            while parent.startswith('var/jb/'):
                directories.add(parent)
                parent = posixpath.dirname(parent)
        for name in sorted(directories):
            entry = tarfile.TarInfo('./' + name + '/')
            entry.type, entry.mode = tarfile.DIRTYPE, 0o755
            entry.uname, entry.gname = 'root', 'wheel'
            archive.addfile(entry)
        for name, (payload, mode) in sorted(files.items()):
            entry = tarfile.TarInfo('./' + name)
            entry.size, entry.mode = len(payload), mode
            entry.uname, entry.gname = 'root', 'wheel'
            archive.addfile(entry, io.BytesIO(payload))
        for name, target in sorted((links or {}).items()):
            entry = tarfile.TarInfo('./' + name)
            entry.type, entry.linkname, entry.mode = tarfile.SYMTYPE, target, 0o777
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


def maintainer_script(name, controls):
    script = (SOURCE / name).read_text().replace('@profile@', (SOURCE / 'profile.sh').read_text().rstrip())
    for profile, files in controls.items():
        upstream = files[name][0].decode().split('\n', 1)[1].rstrip()
        script = script.replace(f'@{profile}@', upstream)
    subprocess.run(['/bin/sh', '-n'], input=script, text=True, check=True)
    return script.encode(), 0o755


def make_package():
    controls, profiles = {}, {}
    for profile, (version, digest) in BUILDS.items():
        path = deb_path(version)
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise ValueError(f'Unexpected input package: {path}')
        deb = read_deb(path)
        controls[profile] = read_tar(deb['control.tar.gz'])
        profiles[profile] = read_tar(deb['data.tar.gz'])
    control = ('Package: com.codex.thermalcontrol\n'
               'Name: ThermalLightControl\n'
               f'Version: {VERSION}\n'
               'Architecture: iphoneos-arm64\n'
               'Description: Selects the tested VirtualMac brightness fix for iPad14,6 / '
               'iPadOS 16.1 (20B82) or the existing compatible implementation for other iPadOS '
               '16–17 iPads. Manually reboot userspace after installation.\n'
               'Maintainer: widmonstertony\n'
               'Author: widmonstertony\n'
               'Section: Tweaks\n'
               'Depends: firmware (>= 16.0), firmware (<< 18.0), ellekit (>= 1.2), '
               'preferenceloader, dopamine-basebin-link\n'
               'Priority: optional\n'
               'Rootless: true\n')
    scripts = {name: maintainer_script(name, controls) for name in ('preinst', 'postinst', 'prerm')}
    scripts['control'] = (control.encode(), 0o644)
    files, links = {}, {}
    for path in SHARED_FILES:
        native, universal = (profiles[p].pop(path) for p in ('native', 'universal'))
        if plistlib.loads(native[0]) != plistlib.loads(universal[0]):
            raise ValueError(f'Divergent shared file: {path}')
        files[path] = universal
    for profile, contents in profiles.items():
        for path, (payload, mode) in contents.items():
            if not path.startswith('var/jb/'):
                raise ValueError(f'Unexpected payload path: {path}')
            relative = path.removeprefix('var/jb/')
            if path == LAUNCH_DAEMON:
                job = plistlib.loads(payload)
                job['ProgramArguments'] = ['/var/jb/usr/libexec/thermallight-profile-autoload']
                payload = plistlib.dumps(job)
            files[f'{PROFILE_DIR}/{profile}/{relative}'] = payload, mode
            links[path] = posixpath.relpath(f'{PROFILE_DIR}/current/{relative}', posixpath.dirname(path))
    files[f'{PROFILE_DIR}/profile.sh'] = (SOURCE / 'profile.sh').read_bytes(), 0o644
    files['var/jb/usr/libexec/thermallight-profile-autoload'] = (SOURCE / 'activate.sh').read_bytes(), 0o755
    return write_deb(write_tar(scripts), write_tar(files, links)), control


def update_index(package, control, release_date):
    path = deb_path(VERSION)
    index = REPO / 'Packages'
    stanzas = index.read_text().strip().split('\n\n')
    positions = [i for i, stanza in enumerate(stanzas) if stanza.splitlines()[0] == f'Package: {PACKAGE}']
    if len(positions) != 1:
        raise ValueError('Expected exactly one active ThermalLightControl stanza')
    depiction = 'https://widmonstertony.github.io/tonyrepo/depictions/thermallight.html'
    stanza = control + f'Depiction: {depiction}\nFilename: {path.relative_to(REPO)}\nSize: {len(package)}'
    for label, algorithm in [('MD5sum', 'md5'), ('SHA1', 'sha1'), ('SHA256', 'sha256')]:
        stanza += f'\n{label}: {hashlib.new(algorithm, package).hexdigest()}'
    stanzas[positions[0]] = stanza
    plain = ('\n\n'.join(stanzas) + '\n').encode()
    indexes = {'Packages': plain, 'Packages.gz': gzip.compress(plain, mtime=0),
               'Packages.bz2': bz2.compress(plain)}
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
