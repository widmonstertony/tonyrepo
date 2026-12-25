#!/usr/bin/env python3
"""Verify 3.9.0-1 package structure, PAC/ABI codegen, APT index, and device-aware install."""
import bz2
import gzip
import hashlib
import io
import os
import plistlib
import re
import shlex
import subprocess
import tarfile
import tempfile
import unittest
from pathlib import Path

from package import (
    LAUNCH_DAEMON, OUT, PROFILE_DIR, REPO, SHARED_FILES, SOURCE,
    UNIVERSAL_BUILD, VERSION, deb_path, read_deb, read_tar,
)


class Package390Test(unittest.TestCase):
    def test_dpkg_directory_order(self):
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
        for profile in ('native', 'universal'):
            self.assertIn(Path(PROFILE_DIR) / profile / 'Library/LaunchDaemons', dirs)

    def test_arm64e_pac_and_abi_codegen(self):
        dylib = OUT / 'ThermalLight.dylib'
        self.assertTrue(dylib.exists(), 'Run package.py first to compile native binaries')
        objdump = os.environ.get('THERMALLIGHT_OBJDUMP')
        tool = [objdump] if objdump else ['xcrun', 'llvm-objdump']
        asm = subprocess.check_output([*tool, '-d', str(dylib)], text=True)

        # Verify native CLTM hook preserves S1 fade argument and uses PAC blraaz + 0x480 read.
        start = asm.index('<_TLSetThermalCap>:')
        tail = asm.find('\n0000', start + 1)
        wrapper = asm[start:tail if tail != -1 else None]
        self.assertRegex(wrapper, r'mov\.16b\s+(v(?:8|9|1[0-5])), v1\b[\s\S]*?mov\.16b\s+v1, \1\b')
        self.assertIn('blraaz', wrapper)
        self.assertRegex(wrapper, r'ldr\s+s\d+, \[x\d+, #0x480\]')

        # Verify key ObjC hooks also authenticate original IMP calls via PAC blraaz/braaz.
        for sym in (
            '<_TLHookBSISetProperty>:',
            '<_TLHookDisplayModBrightnessUpdate>:',
            '<_TLHookCASetBrightnessLimit>:',
            '<_TLHookCPMSRegisterClient>:',
            '<_TLHookBackLightSetMaxLI>:',
            '<_TLHookBackLightSetMaxLISoft>:',
        ):
            s = asm.index(sym)
            t = asm.find('\n0000', s + 1)
            fn = asm[s:t if t != -1 else None]
            self.assertRegex(fn, r'\b(blraaz|braaz)\b', f'Missing PAC call in {sym}')

    def test_payload_scripts_and_index(self):
        pkg = deb_path(VERSION)
        archive = read_deb(pkg)
        data = read_tar(archive['data.tar.gz'])
        with tarfile.open(fileobj=io.BytesIO(archive['data.tar.gz'])) as tar:
            links = {m.name.removeprefix('./'): m.linkname for m in tar if m.issym()}

        # Universal profile preserves original 3.7.1 payload verbatim.
        u_ver, _ = UNIVERSAL_BUILD
        u_orig = read_tar(read_deb(deb_path(u_ver))['data.tar.gz'])
        for name, contents in u_orig.items():
            if name != LAUNCH_DAEMON and name not in SHARED_FILES:
                self.assertEqual(data[f'{PROFILE_DIR}/universal/{name.removeprefix("var/jb/")}'], contents)
                self.assertIn(name, links)

        # Native LaunchDaemon uses 60s StartInterval via profile-autoload wrapper.
        ld_job = plistlib.loads(data[f'{PROFILE_DIR}/native/Library/LaunchDaemons/com.codex.thermallight.autoload.plist'][0])
        self.assertEqual(ld_job['ProgramArguments'], ['/var/jb/usr/libexec/thermallight-profile-autoload'])
        self.assertEqual(ld_job['StartInterval'], 60)

        self.assertNotIn(f'{PROFILE_DIR}/current', data | links)
        self.assertEqual(len([p for p in links if 'TweakInject' in p]), 1)

        control = read_tar(archive['control.tar.gz'])
        scripts = ('preinst', 'postinst', 'prerm')
        self.assertEqual(set(control), {'control', *scripts})
        for name in scripts:
            code = control[name][0].decode().splitlines()
            active = '\n'.join(line for line in code if not line.lstrip().startswith(('#', 'echo ')))
            self.assertNotRegex(active, r'\b(reboot|ldrestart|sbreload|respring|finish:usreboot|kickstart)\b')
            native_src = (SOURCE / 'native/package/DEBIAN' / name).read_text().splitlines()
            native_active = '\n'.join(line for line in native_src if not line.lstrip().startswith(('#', 'echo ')))
            self.assertNotRegex(native_active, r'\b(killall|opainject|reboot|ldrestart|sbreload|respring|kickstart)\b')

        indexes = {name: (REPO / name).read_bytes() for name in ('Packages', 'Packages.gz', 'Packages.bz2')}
        self.assertEqual(indexes['Packages'], gzip.decompress(indexes['Packages.gz']))
        self.assertEqual(indexes['Packages'], bz2.decompress(indexes['Packages.bz2']))
        stanzas = indexes['Packages'].decode().strip().split('\n\n')
        thermal = [s for s in stanzas if s.startswith('Package: com.codex.thermalcontrol\n')]
        self.assertEqual(len(thermal), 1)
        self.assertIn(f'Version: {VERSION}\n', thermal[0])
        self.assertIn(hashlib.sha256(pkg.read_bytes()).hexdigest(), thermal[0])
        release = (REPO / 'Release').read_text()
        for filename, content in indexes.items():
            self.assertIn(f'{hashlib.sha256(content).hexdigest()} {len(content)} {filename}', release)

    def test_install_upgrade_and_legacy_log_cleanup(self):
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
        logs_dir = root / 'var/mobile/Library/Logs'
        logs_dir.mkdir()
        oversized_log = logs_dir / 'thermallight-autoload.log'
        oversized_log.write_bytes(b'L' * 200000)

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
        staged_version = '3.9.0' if expected == 'native' else '3.7.1'
        self.assertEqual(stage.read_text().strip(), f'123 version={staged_version}')

        current = profile_dir / 'current'
        current.symlink_to('universal' if expected == 'native' else 'native')
        postinst = run(scripts['postinst'][0].decode(), 'configure')
        self.assertEqual(postinst.returncode, 0, postinst.stderr)
        self.assertEqual(str(current.readlink()), expected)
        self.assertIn(expected, postinst.stdout)
        self.assertIn('manually reboot userspace', postinst.stdout)
        if expected == 'native':
            self.assertFalse(oversized_log.exists(), 'Native postinst should clean oversized legacy log')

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

        self.assertEqual(run(scripts['prerm'][0].decode(), 'upgrade').returncode, 0)
        self.assertEqual(run(scripts['prerm'][0].decode(), 'remove').returncode, 0)
        self.assertFalse(current.is_symlink())


if __name__ == '__main__':
    unittest.main(verbosity=2)
