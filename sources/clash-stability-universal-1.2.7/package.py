#!/usr/bin/env python3
"""Universal Clash Stability 1.2.7 (com.tony.clashstability): rebranded with all 4 verified payloads."""
import bz2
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
PACKAGE = 'com.tony.clashstability'
VERSION = '1.2.7'
SOURCE_DEB = REPO / 'debs' / 'com.codex.clashstability_1.2.6_iphoneos-arm64.deb'

EXPECTED_SHAS = {
    'ios16_3013': '50284a7727f453197310af41080bd3e818d3b03d65d112d7ccb94d335b0bb969',
    'ios16_3011': 'd9dbc5299c92274bc6160ef1666678843d06ee24bf783a6344d97e4ec01a634f',
    'ios17_3013': '93e638024885a22e91e2586f4e6128c63443c3dcae4d4686001f50b9be49e052',
    'ios17_3010': 'af5aa166f22195bcc362375cdd3bed3803c16c216c22db3c017557665d47a44e',
}

CONTROL = f'''Package: {PACKAGE}
Name: Clash Stability
Version: {VERSION}
Architecture: iphoneos-arm64
Maintainer: widmonstertony
Author: widmonstertony
Section: Tweaks
Priority: optional
Depends: firmware (>= 16.0), firmware (<< 18.0), mobilesubstrate, coreutils
Description: Single installer for verified iPad14,6/16.1 and iPad7,2/17.7.11 profiles (Dopamine 3.0.13 fingerprint-gated CoC & historical 3.0.10/3.0.11). Selects one unchanged accepted runtime; unknown OS/device/jailbreak files refused. Close and reopen CoC; no reboot/respring actions.
Rootless: true
'''


def read_deb(path: Path):
    raw = path.read_bytes()
    assert raw.startswith(b'!<arch>\n')
    off, members = 8, {}
    while off < len(raw):
        hdr = raw[off:off + 60]
        name = hdr[:16].decode().strip().rstrip('/')
        size = int(hdr[48:58])
        members[name] = raw[off + 60:off + 60 + size]
        off += 60 + size + size % 2
    return members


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


def build():
    members = read_deb(SOURCE_DEB)
    with tarfile.open(fileobj=io.BytesIO(members['data.tar.gz'])) as arc:
        src_files = {m.name.lstrip('./'): arc.extractfile(m).read() for m in arc if m.isfile()}

    profiles = {}
    for prof, sha in EXPECTED_SHAS.items():
        data = src_files[f'var/jb/usr/share/clash-stability/profiles/{prof}.dylib']
        assert hashlib.sha256(data).hexdigest() == sha, f'{prof} SHA mismatch'
        profiles[prof] = data

    plist = src_files['var/jb/usr/lib/TweakInject/ClashTraceDiagnostic.plist']
    data_files = [
        ('var/jb/usr/lib/TweakInject/ClashTraceDiagnostic.dylib', profiles['ios16_3013'], 0o755),
        ('var/jb/usr/lib/TweakInject/ClashTraceDiagnostic.plist', plist, 0o644),
    ] + [(f'var/jb/usr/share/clash-stability/profiles/{k}.dylib', v, 0o644) for k, v in sorted(profiles.items())]

    src_dir = REPO / 'sources' / 'clash-stability-universal-1.2.6'
    profile_sh = (src_dir / 'profile.sh').read_bytes()
    preinst = b'#!/var/jb/usr/bin/sh\nset -eu\n' + profile_sh + b'\n' + (src_dir / 'preinst.body').read_bytes()
    postinst = b'#!/var/jb/usr/bin/sh\nset -eu\n' + profile_sh + b'\n' + (src_dir / 'postinst.body').read_bytes()

    control_files = [
        ('control', CONTROL.encode(), 0o644),
        ('preinst', preinst, 0o755),
        ('postinst', postinst, 0o755),
    ]
    pkg_bytes = write_deb(write_tar(control_files), write_tar(data_files))
    out_path = REPO / 'debs' / f'{PACKAGE}_{VERSION}_iphoneos-arm64.deb'
    out_path.write_bytes(pkg_bytes)

    # Update Packages & Release (replace old com.codex.clashstability stanza)
    index_path = REPO / 'Packages'
    stanzas = [s for s in index_path.read_text().strip().split('\n\n')
               if not s.startswith('Package: com.codex.clashstability\n')
               and not s.startswith(f'Package: {PACKAGE}\n')]
    depiction = 'https://widmonstertony.github.io/tonyrepo/depictions/clash-stability.html'
    stanza = CONTROL + f'Depiction: {depiction}\nFilename: {out_path.relative_to(REPO)}\nSize: {len(pkg_bytes)}'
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
