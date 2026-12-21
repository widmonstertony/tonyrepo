#!/usr/bin/env python3
"""Exercise version selection and installation effects with a temporary root."""
import bz2
import gzip
import hashlib
import io
from pathlib import Path
import shlex
import subprocess
import tarfile
import tempfile
import unittest

from package import BUILDS, LAUNCH_DAEMON, PROFILE_DIR, REPO, SHARED_FILES, SOURCE, VERSION
from package import deb_path, make_package, read_deb, read_tar


class PackageTest(unittest.TestCase):
    def test_dpkg_directory_order(self):
        # extractall() creates missing parents and used to hide a dpkg error.
        payload = read_deb(deb_path(VERSION))['data.tar.gz']
        dirs = {Path('var/jb')}
        with tarfile.open(fileobj=io.BytesIO(payload)) as archive:
            for entry in archive:
                path = Path(entry.name)
                self.assertIn(path.parent, dirs, entry.name)
                if entry.isdir():
                    self.assertEqual(entry.mode, 0o755)
                    self.assertNotIn(path, dirs)
                    dirs.add(path)
        for profile in BUILDS:
            self.assertIn(Path(PROFILE_DIR) / profile / 'Library/LaunchDaemons', dirs)

    def test_payload_and_index(self):
        pkg = deb_path(VERSION)
        self.assertEqual(pkg.read_bytes(), make_package()[0])
        archive = read_deb(pkg)
        data = read_tar(archive['data.tar.gz'])
        with tarfile.open(fileobj=io.BytesIO(archive['data.tar.gz'])) as tar:
            links = {m.name.removeprefix('./'): m.linkname for m in tar if m.issym()}
        for profile, (version, _) in BUILDS.items():
            original = read_tar(read_deb(deb_path(version))['data.tar.gz'])
            for name, contents in original.items():
                if name != LAUNCH_DAEMON and name not in SHARED_FILES:
                    self.assertEqual(data[f'{PROFILE_DIR}/{profile}/{name.removeprefix("var/jb/")}'], contents)
                    self.assertIn(name, links)
        self.assertNotIn(f'{PROFILE_DIR}/current', data | links)
        self.assertEqual(len([p for p in links if 'TweakInject' in p]), 1)
        control = read_tar(archive['control.tar.gz'])
        scripts = ('preinst', 'postinst', 'prerm')
        self.assertEqual(set(control), {'control', *scripts})
        for name in scripts:
            code = control[name][0].decode().splitlines()
            active = '\n'.join(line for line in code if not line.lstrip().startswith(('#', 'echo ')))
            self.assertNotRegex(active, r'\b(reboot|ldrestart|sbreload|respring|finish:usreboot|kickstart)\b')
        indexes = {name: (REPO / name).read_bytes() for name in ('Packages', 'Packages.gz', 'Packages.bz2')}
        self.assertEqual(indexes['Packages'], gzip.decompress(indexes['Packages.gz']))
        self.assertEqual(indexes['Packages'], bz2.decompress(indexes['Packages.bz2']))
        stanzas = indexes['Packages'].decode().strip().split('\n\n')
        thermal = [s for s in stanzas if s.startswith('Package: com.codex.thermalcontrol\n')]
        self.assertEqual(len(thermal), 1)
        self.assertIn(f'Version: {VERSION}\n', thermal[0])
        self.assertIn(hashlib.sha256(pkg.read_bytes()).hexdigest(), thermal[0])
        release = (REPO / 'Release').read_text()
        for filename, data in indexes.items():
            self.assertIn(f'{hashlib.sha256(data).hexdigest()} {len(data)} {filename}', release)

    def test_install_and_loader(self):
        for model, build, expected in (
            ('iPad14,6', '20B82', 'native'),
            ('iPad14,6', '20B101', 'universal'),
            ('iPad14,5', '20B82', 'universal'),
            ('iPad7,2', '21H461', 'universal'),
            ('iPad14,6', '22A3354', ''),
            ('iPhone14,2', '20B82', ''),
            ('', '', ''),
        ):
            with self.subTest(model=model, build=build), tempfile.TemporaryDirectory() as temp:
                self.check_profile(Path(temp), model, build, expected)

    def check_profile(self, root, model, build, expected):
        def write(path, contents):
            path = root / path.lstrip('/')
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(contents)
            path.chmod(0o755)
            return path

        def mock(path, body):
            return write(path, '#!/bin/sh\n' + body)

        def sandbox(script):
            script = '\n'.join(script.splitlines()[1:])
            script = script.replace('/var/jb/', f'{root}/var/jb/').replace('/var/mobile/', f'{root}/var/mobile/')
            return script.replace('/bin/ps -e', f'{root}/ps -e')

        def run(script, action):
            return subprocess.run(['/bin/sh', '-c', sandbox(script), 'test', action],
                                  capture_output=True, text=True)

        def command_script(tool):
            return f'printf "%s %s\\n" {tool} "$*" >> {shlex.quote(str(log))}\n'

        archive = read_deb(deb_path(VERSION))
        scripts = read_tar(archive['control.tar.gz'])
        with tarfile.open(fileobj=io.BytesIO(archive['data.tar.gz'])) as tar:
            tar.extractall(root)
        log = root / 'calls'
        profile_dir = root / PROFILE_DIR
        stage = root / 'var/mobile/Library/Caches/com.codex.thermallight.core.staged'
        stage.parent.mkdir(parents=True)
        (root / 'var/mobile/Library/Logs').mkdir()
        mock('var/jb/usr/sbin/sysctl', f'case "$2" in hw.machine) echo {shlex.quote(model)};; '
             f'kern.osversion) echo {shlex.quote(build)};; *) exit 1;; esac\n')
        mock('var/jb/usr/bin/opainject', command_script('opainject'))
        mock('var/jb/bin/launchctl', command_script('launchctl'))
        mock('var/jb/bin/sh', 'exec /bin/sh "$@"\n')
        mock('var/jb/bin/echo', 'echo "$@"\n')
        mock('var/jb/bin/rm', 'exec /bin/rm "$@"\n')
        mock('var/jb/usr/bin/readlink', 'exec readlink "$@"\n')
        mock('var/jb/usr/bin/killall', command_script('killall'))
        mock('var/jb/usr/bin/id', 'id\n')
        mock('var/jb/usr/bin/date', 'date\n')
        mock('var/jb/bin/ln', 'shift; rm -f "$2" && ln -s "$1" "$2"\n')
        mock('ps', 'echo "123 ?? /usr/libexec/backboardd"\n')
        preinst = run(scripts['preinst'][0].decode(), 'upgrade')
        if not expected:
            self.assertNotEqual(preinst.returncode, 0)
            self.assertFalse(stage.exists())
            self.assertFalse(log.exists())
            return
        self.assertEqual(preinst.returncode, 0, preinst.stderr)
        staged_version = '3.8.0~rc2' if expected == 'native' else '3.7.1'
        self.assertEqual(stage.read_text().strip(), f'123 version={staged_version}')
        current = profile_dir / 'current'
        current.symlink_to('universal' if expected == 'native' else 'native')
        postinst = run(scripts['postinst'][0].decode(), 'configure')
        self.assertEqual(postinst.returncode, 0, postinst.stderr)
        self.assertEqual(str(current.readlink()), expected)
        self.assertIn(expected, postinst.stdout)
        self.assertIn('manually reboot userspace', postinst.stdout)
        self.assertEqual((root / 'var/jb/usr/bin/thermallightctl').resolve().parents[2].name, expected)
        mock(f'{PROFILE_DIR}/native/usr/libexec/thermallight-loader-lock', command_script('native'))
        mock(f'{PROFILE_DIR}/universal/usr/libexec/thermallight-autoload', command_script('universal'))
        profile = profile_dir / 'profile.sh'
        profile.write_text(sandbox('#!/bin/sh\n' + profile.read_text()) + '\n')
        activate = (SOURCE / 'activate.sh').read_text()
        self.assertEqual(run(activate, '').returncode, 0)
        calls = log.read_text()
        self.assertEqual(calls.splitlines()[-1].strip(), expected)
        self.assertNotIn('opainject', calls)
        current.unlink()
        current.symlink_to('universal' if expected == 'native' else 'native')
        self.assertEqual(run(activate, '').returncode, 0)
        self.assertEqual(log.read_text(), calls)
        current.unlink()
        current.symlink_to(expected)
        self.assertEqual(run(scripts['prerm'][0].decode(), 'upgrade').returncode, 0)
        self.assertEqual(log.read_text(), calls)
        self.assertEqual(run(scripts['prerm'][0].decode(), 'remove').returncode, 0)
        self.assertFalse(current.is_symlink())


if __name__ == '__main__':
    unittest.main()
