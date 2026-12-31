#!/usr/bin/env python3
"""Verify ChargeLimitControl 1.0.4-1 fat binaries, entitlements, plist, dpkg order, and APT index."""
import bz2
import gzip
import hashlib
import io
import plistlib
import subprocess
import tarfile
import unittest
from pathlib import Path

from package import ARCHS, OUT, PACKAGE, REPO, VERSION, deb_path, read_deb, read_tar


class ChargeLimit104PackageTest(unittest.TestCase):
    def test_universal_fat_binaries_and_entitlements(self):
        for name in ('chargelimitd', 'chargelimitctl', 'ChargeLimitSettings'):
            binary = OUT / name
            self.assertTrue(binary.exists(), f'Missing {binary}')
            info = subprocess.check_output(['lipo', '-info', str(binary)], text=True)
            for arch in ARCHS:
                self.assertIn(arch, info, f'{name} missing {arch} slice: {info}')
            if name == 'ChargeLimitSettings':
                hv = subprocess.check_output(['otool', '-hv', str(binary)], text=True)
                self.assertIn('BUNDLE', hv)
                continue
            ents_xml = subprocess.check_output(
                ['codesign', '-d', '--entitlements', ':-', '--xml', str(binary)],
                stderr=subprocess.DEVNULL, text=True,
            )
            ents = plistlib.loads(ents_xml.encode())
            for req_key in (
                'platform-application',
                'com.apple.private.security.no-sandbox',
                'com.apple.private.security.no-container',
                'com.apple.private.iopmps.property-override',
                'com.apple.private.powersource-read',
                'com.apple.private.powersource-write',
                'com.apple.private.powersource-write-all',
                'com.apple.private.applesmartbattery-smcdatastream',
                'com.apple.private.iokit.batterydata',
            ):
                self.assertTrue(ents.get(req_key), f'{name} missing entitlement {req_key}')
            self.assertIs(ents.get('com.apple.private.security.container-required'), False)

    def test_dpkg_directory_order_scripts_and_index(self):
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
        job = plistlib.loads(data['var/jb/Library/LaunchDaemons/com.tony.chargelimitd.plist'][0])
        self.assertEqual(job['ProgramArguments'], ['/var/jb/usr/libexec/chargelimitd'])
        self.assertTrue(job.get('RunAtLoad'))
        self.assertTrue(job.get('KeepAlive'))
        self.assertNotIn('UserName', job)

        prefs = plistlib.loads(data['var/jb/Library/PreferenceLoader/Preferences/ChargeLimit.plist'][0])
        self.assertEqual(prefs['entry']['cell'], 'PSLinkCell')
        self.assertEqual(prefs['entry']['bundle'], 'ChargeLimitSettings')
        self.assertEqual(prefs['entry']['detail'], 'CLSettingsController')
        self.assertTrue(prefs['entry'].get('isController'))
        self.assertEqual(prefs['entry']['icon'], 'icon.png')
        for suffix in ('', '@2x', '@3x'):
            png = data[f'var/jb/Library/PreferenceBundles/ChargeLimitSettings.bundle/icon{suffix}.png'][0]
            self.assertTrue(png.startswith(b'\x89PNG\r\n\x1a\n'))
        self.assertIn('var/jb/Library/PreferenceBundles/ChargeLimitSettings.bundle/ChargeLimitSettings', data)

        control = read_tar(archive['control.tar.gz'])
        for name in ('preinst', 'postinst', 'prerm'):
            code = control[name][0].decode().splitlines()
            active = '\n'.join(l for l in code if not l.lstrip().startswith(('#', 'echo ')))
            self.assertNotRegex(active, r'\b(reboot|ldrestart|sbreload|respring|finish:usreboot|kickstart|killall)\b')

        indexes = {name: (REPO / name).read_bytes() for name in ('Packages', 'Packages.gz', 'Packages.bz2')}
        self.assertEqual(indexes['Packages'], gzip.decompress(indexes['Packages.gz']))
        self.assertEqual(indexes['Packages'], bz2.decompress(indexes['Packages.bz2']))
        stanzas = indexes['Packages'].decode().strip().split('\n\n')
        matched = [s for s in stanzas if s.startswith(f'Package: {PACKAGE}\n')]
        self.assertEqual(len(matched), 1)
        self.assertIn(f'Version: {VERSION}\n', matched[0])
        self.assertIn(hashlib.sha256(pkg.read_bytes()).hexdigest(), matched[0])
        release = (REPO / 'Release').read_text()
        for filename, content in indexes.items():
            self.assertIn(f'{hashlib.sha256(content).hexdigest()} {len(content)} {filename}', release)


if __name__ == '__main__':
    unittest.main(verbosity=2)
