#!/usr/bin/env python3
"""Verify 3.9.6-1 universal arm64+arm64e package, Settings bundle, PAC/ABI codegen, APT index, and iPadOS 16-17 install."""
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

from package import ARCHS, OUT, REPO, VERSION, deb_path, read_deb, read_tar


class Package394Test(unittest.TestCase):
    def test_universal_fat_binaries_and_pac_codegen(self):
        for name in ('TonyPhoneThermal.dylib', 'ThermalLight.dylib', 'thermallightctl', 'thermallight-loader-lock', 'ThermalLightSettings'):
            binary = OUT / name
            self.assertTrue(binary.exists(), f'Missing compiled binary {binary}')
            info = subprocess.check_output(['lipo', '-info', str(binary)], text=True)
            for arch in ARCHS:
                self.assertIn(arch, info, f'{name} missing {arch} slice: {info}')

        objdump = os.environ.get('THERMALLIGHT_OBJDUMP')
        tool = [objdump] if objdump else ['xcrun', 'llvm-objdump']
        with tempfile.TemporaryDirectory() as tmp:
            thin_e = Path(tmp) / 'dylib.arm64e'
            thin_64 = Path(tmp) / 'dylib.arm64'
            subprocess.run(['lipo', str(OUT / 'ThermalLight.dylib'), '-thin', 'arm64e', '-output', str(thin_e)], check=True)
            subprocess.run(['lipo', str(OUT / 'ThermalLight.dylib'), '-thin', 'arm64', '-output', str(thin_64)], check=True)
            asm = subprocess.check_output([*tool, '-d', str(thin_e)], text=True)

            start = asm.index('<_TLSetThermalCap>:')
            tail = asm.find('\n0000', start + 1)
            wrapper = asm[start:tail if tail != -1 else None]
            self.assertRegex(wrapper, r'mov\.16b\s+(v(?:8|9|1[0-5])), v1\b[\s\S]*?mov\.16b\s+v1, \1\b')
            self.assertIn('blraaz', wrapper)
            self.assertRegex(wrapper, r'ldr\s+s\d+, \[x\d+, #0x480\]')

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

            # Verify arm64 slice disassembles cleanly for pre-A12 iPads (e.g. iPad7,2 / iPadOS 17.7.11).
            asm64 = subprocess.check_output([*tool, '-d', str(thin_64)], text=True)
            self.assertIn('<_TLHookDisplayModBrightnessUpdate>:', asm64)
            self.assertIn('<_TLHookCPMSRegisterClient>:', asm64)
            self.assertNotIn('pacibsp', asm64)

    def test_dpkg_directory_order_and_index(self):
        pkg = deb_path(VERSION)
        archive = read_deb(pkg)
        dirs = {Path('var/jb')}
        with tarfile.open(fileobj=io.BytesIO(archive['data.tar.gz'])) as tar:
            for entry in tar:
                path = Path(entry.name)
                self.assertIn(path.parent, dirs, entry.name)
                if entry.isdir():
                    self.assertEqual(entry.mode, 0o755)
                    self.assertNotIn(path, dirs)
                    dirs.add(path)

        data = read_tar(archive['data.tar.gz'])
        self.assertNotIn('var/jb/usr/lib/TweakInject/ThermalLightCore.dylib', data)
        self.assertIn('var/jb/Library/PreferenceBundles/ThermalLightSettings.bundle/ThermalLightSettings', data)
        bundle_info = plistlib.loads(data['var/jb/Library/PreferenceBundles/ThermalLightSettings.bundle/Info.plist'][0])
        self.assertEqual(bundle_info['NSPrincipalClass'], 'TLSettingsController')
        prefs_entry = plistlib.loads(data['var/jb/Library/PreferenceLoader/Preferences/ThermalLight.plist'][0])['entry']
        self.assertEqual(prefs_entry['bundle'], 'ThermalLightSettings')
        self.assertEqual(prefs_entry['detail'], 'TLSettingsController')
        self.assertTrue(prefs_entry['isController'])
        job = plistlib.loads(data['var/jb/Library/LaunchDaemons/com.tony.thermallight.autoload.plist'][0])
        self.assertEqual(job['ProgramArguments'], ['/var/jb/usr/libexec/thermallight-loader-lock'])
        self.assertEqual(job['StartInterval'], 60)

        control = read_tar(archive['control.tar.gz'])
        for old in ('com.codex.thermalcontrol', 'com.tony.thermalcontrol.phone'):
            for relation in ('Replaces','Conflicts'):
                self.assertIn(old, next(line for line in control['control'][0].decode().splitlines() if line.startswith(relation+':')))
        self.assertEqual(sum('/PreferenceLoader/Preferences/' in p and p.endswith('.plist') for p in data), 1)
        scripts = ('preinst', 'postinst', 'prerm')
        self.assertEqual(set(control), {'control', *scripts})
        for name in scripts:
            code = control[name][0].decode().splitlines()
            active = '\n'.join(line for line in code if not line.lstrip().startswith(('#', 'echo ')))
            self.assertNotRegex(active, r'\b(reboot|ldrestart|sbreload|respring|finish:usreboot|kickstart|killall)\b')
            # Ensure opainject is never executed by maintainer scripts (only existence test in preinst).
            for line in code:
                stripped = line.lstrip()
                if 'opainject' in stripped and not stripped.startswith(('#', 'echo ', 'if [ ! -x ')):
                    self.fail(f'Unexpected opainject invocation in {name}: {line}')

        indexes = {name: (REPO / name).read_bytes() for name in ('Packages', 'Packages.gz', 'Packages.bz2')}
        self.assertEqual(indexes['Packages'], gzip.decompress(indexes['Packages.gz']))
        self.assertEqual(indexes['Packages'], bz2.decompress(indexes['Packages.bz2']))
        stanzas = indexes['Packages'].decode().strip().split('\n\n')
        thermal = [s for s in stanzas if s.startswith('Package: com.tony.thermalcontrol\n')]
        self.assertEqual(len(thermal), 1)
        self.assertIn(f'Version: {VERSION}\n', thermal[0])
        self.assertIn(hashlib.sha256(pkg.read_bytes()).hexdigest(), thermal[0])
        release = (REPO / 'Release').read_text()
        for filename, content in indexes.items():
            self.assertIn(f'{hashlib.sha256(content).hexdigest()} {len(content)} {filename}', release)

    def test_install_ipados16_and_ipados17_and_reject_unsupported(self):
        for model, build, accepted in (
            ('iPad14,6', '20B82', True),
            ('iPad14,6', '20B101', True),
            ('iPad7,2', '21H461', True),
            ('iPad13,8', '21F90', True),
            ('iPad14,6', '22A3354', False),
            ('iPhone10,6', '20H392', True),
            ('iPhone14,2', '21F90', True),
            ('iPhone14,2', '22A33', False),
            ('', '', False),
        ):
            with self.subTest(model=model, build=build), tempfile.TemporaryDirectory() as temp:
                self.check_install(Path(temp), model, build, accepted)

    def check_install(self, root, model, build, accepted):
        def write(path, contents):
            p = root / path.lstrip('/')
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(contents)
            p.chmod(0o755)
            return p

        def mock(path, body):
            return write(path, '#!/bin/sh\n' + body)

        def sandbox(script):
            script = '\n'.join(script.splitlines()[1:])
            script = script.replace('/var/jb/', f'{root}/var/jb/').replace('/var/mobile/', f'{root}/var/mobile/')
            return script.replace('/bin/ps -e', f'{root}/ps -e')

        def run(script, action):
            return subprocess.run(['/bin/sh', '-c', sandbox(script), 'test', action],
                                  capture_output=True, text=True)

        archive = read_deb(deb_path(VERSION))
        scripts = read_tar(archive['control.tar.gz'])
        with tarfile.open(fileobj=io.BytesIO(archive['data.tar.gz'])) as tar:
            tar.extractall(root)

        stage = root / 'var/mobile/Library/Caches/com.tony.thermallight.core.staged'
        stage.parent.mkdir(parents=True)
        logs_dir = root / 'var/mobile/Library/Logs'
        logs_dir.mkdir()
        oversized_log = logs_dir / 'thermallight-autoload.log'
        oversized_log.write_bytes(b'L' * 200000)

        # Simulate stale 3.7.1 failed attempt left on iPad7,2 before upgrading to 3.9.6.
        stale_attempt = root / 'var/mobile/Library/Caches/com.tony.thermallight.core.attempt'
        stale_attempt.write_text('2292 version=3.7.1\n')

        # Simulate stale 3.8.0/3.9.0 profile symlink being cleaned up on upgrade.
        old_profile = root / 'var/jb/usr/share/thermallight/current'
        old_profile.parent.mkdir(parents=True, exist_ok=True)
        old_profile.symlink_to('native')

        mock('var/jb/usr/sbin/sysctl', f'case "$2" in hw.machine) echo {shlex.quote(model)};; '
             f'kern.osversion) echo {shlex.quote(build)};; *) exit 1;; esac\n')
        mock('var/jb/usr/bin/opainject', 'exit 0\n')
        mock('var/jb/bin/launchctl', 'exit 0\n')
        mock('var/jb/bin/echo', 'echo "$@"\n')
        mock('var/jb/bin/rm', 'exec /bin/rm "$@"\n')
        mock('var/jb/bin/rmdir', 'exec /bin/rmdir "$@"\n')
        mock('ps', 'echo "123 ?? /usr/libexec/backboardd"\n')

        preinst = run(scripts['preinst'][0].decode(), 'upgrade')
        if not accepted:
            self.assertNotEqual(preinst.returncode, 0)
            self.assertFalse(stage.exists())
            return

        self.assertEqual(preinst.returncode, 0, preinst.stderr)
        if model.startswith('iPhone'):
            self.assertFalse(stage.exists())
            self.assertEqual(run(scripts['postinst'][0].decode(), 'configure').returncode, 0)
            self.assertTrue(stale_attempt.exists())
            self.assertTrue(old_profile.is_symlink())
            return
        self.assertEqual(stage.read_text().strip(), '123 version=3.9.6')
        self.assertFalse(stale_attempt.exists(), 'preinst must clear stale older-version attempt marker')

        postinst = run(scripts['postinst'][0].decode(), 'configure')
        self.assertEqual(postinst.returncode, 0, postinst.stderr)
        self.assertIn('manually reboot userspace', postinst.stdout)
        self.assertFalse(oversized_log.exists(), 'postinst must clean oversized legacy log')
        self.assertFalse(old_profile.is_symlink(), 'postinst must remove stale profile symlink')

        self.assertEqual(run(scripts['prerm'][0].decode(), 'remove').returncode, 0)
        self.assertFalse(stage.exists())


if __name__ == '__main__':
    unittest.main(verbosity=2)
