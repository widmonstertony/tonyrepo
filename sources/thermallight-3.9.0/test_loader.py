#!/usr/bin/env python3
"""Host-only loader model tests: fast activation, cap reset, state-only logging, and 64KB rotation."""
from pathlib import Path
import fcntl
import select
import subprocess
import tempfile
import unittest

SOURCE = Path(__file__).parent / 'native/package/var/jb/usr/libexec/thermallight-autoload'
LOCK_SOURCE = Path(__file__).parent / 'src/loader_lock.c'
VERSION = 'version=3.9.0'


class LoaderTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='tl-loader-390-')
        self.root = Path(self.temp.name)

        def f(name, text, executable=False):
            p = self.root / name
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(text)
            if executable:
                p.chmod(0o755)
            return str(p)

        f('var/mobile/Library/Logs/.keep', '')
        f('var/mobile/Library/Caches/.keep', '')
        f('var/jb/usr/lib/thermallight/ThermalLightCore.dylib', 'fixture only')
        f('var/jb/usr/bin/thermallightctl',
          '#!/bin/sh\n'
          'case "$1" in\n'
          '  hookcheck) [ -f "' + str(self.root / 'loaded') + '" ] ;;\n'
          '  reset) echo reset >>"' + str(self.root / 'resets') + '" ;;\n'
          '  *) exit 99 ;;\n'
          'esac\n', True)
        f('var/jb/usr/bin/opainject',
          '#!/bin/sh\n'
          'echo "$1" >>"' + str(self.root / 'injected') + '"\n'
          'touch "' + str(self.root / 'loaded') + '"\n', True)
        f('mock-ps', '#!/bin/sh\necho "200 ?? /usr/libexec/backboardd"\n', True)
        f('var/jb/bin/sleep',
          '#!/bin/sh\necho "$1" >>"' + str(self.root / 'sleeps') + '"\nexit 0\n', True)
        for name in ('echo', 'mkdir', 'rmdir', 'rm', 'mv'):
            p = self.root / 'var/jb/bin' / name
            p.parent.mkdir(parents=True, exist_ok=True)
            p.symlink_to('/bin/' + name)
        for name in ('date', 'wc', 'tr'):
            p = self.root / 'var/jb/usr/bin' / name
            p.parent.mkdir(parents=True, exist_ok=True)
            p.symlink_to('/usr/bin/' + name)

        text = SOURCE.read_text()
        text = text.replace('/var/jb/', str(self.root) + '/var/jb/')
        text = text.replace('/var/mobile/', str(self.root) + '/var/mobile/')
        text = text.replace('/bin/ps -e', str(self.root / 'mock-ps') + ' -e')
        self.script = f('run-loader.sh', text)
        self.lock = self.root / 'loader.lock'
        self.launcher = self.root / 'loader-lock'
        subprocess.run(
            ['cc', '-Wall', '-Wextra', '-Werror',
             f'-DTL_LOCK_PATH="{self.lock}"', '-DTL_SHELL_PATH="/bin/sh"',
             f'-DTL_LOADER_PATH="{self.script}"', str(LOCK_SOURCE), '-o', str(self.launcher)],
            check=True, capture_output=True, timeout=15,
        )
        self.marker('staged', '100 ' + VERSION)

    def tearDown(self):
        self.temp.cleanup()

    def marker(self, name, text):
        (self.root / 'var/mobile/Library/Caches' / ('com.codex.thermallight.core.' + name)).write_text(text + '\n')

    def run_loader(self):
        return subprocess.run([str(self.launcher)], capture_output=True, text=True, timeout=5)

    def assertNotInjected(self):
        self.assertFalse((self.root / 'injected').exists())

    def test_install_time_pid_barred(self):
        self.marker('staged', '200 ' + VERSION)
        self.assertEqual(self.run_loader().returncode, 0)
        self.assertNotInjected()

    def test_unknown_pid_barred(self):
        self.marker('staged', 'unknown ' + VERSION)
        self.assertEqual(self.run_loader().returncode, 0)
        self.assertNotInjected()

    def test_wrong_version_barred(self):
        self.marker('staged', '100 version=3.8.0~rc2')
        self.assertEqual(self.run_loader().returncode, 0)
        self.assertNotInjected()

    def test_failed_attempt_blocks_new_pid(self):
        self.marker('attempt', '150 ' + VERSION)
        self.assertEqual(self.run_loader().returncode, 0)
        self.assertNotInjected()

    def test_upgrade_preserves_failed_attempt_barrier(self):
        self.marker('attempt', '150 version=3.8.0~rc2')
        self.assertEqual(self.run_loader().returncode, 0)
        self.assertNotInjected()

    def test_upgrade_from_rc2_loads_and_resets_caps(self):
        self.marker('attempt', '150 version=3.8.0~rc2')
        self.marker('proof', '150 version=3.8.0~rc2')
        self.assertEqual(self.run_loader().returncode, 0)
        self.assertEqual((self.root / 'injected').read_text(), '200\n')
        self.assertEqual((self.root / 'resets').read_text(), 'reset\n')
        sleeps = (self.root / 'sleeps').read_text().splitlines()
        self.assertEqual(sleeps, ['3', '1'])

    def test_old_resident_core_not_stacked(self):
        self.marker('proof', '200 version=3.8.0~rc2')
        self.assertEqual(self.run_loader().returncode, 0)
        self.assertNotInjected()

    def test_steady_state_writes_zero_extra_log_lines(self):
        self.assertEqual(self.run_loader().returncode, 0)
        log = self.root / 'var/mobile/Library/Logs/thermallight-autoload.log'
        first_size = log.stat().st_size
        self.assertGreater(first_size, 0)
        for _ in range(15):
            self.assertEqual(self.run_loader().returncode, 0)
        self.assertEqual(log.stat().st_size, first_size)
        self.assertEqual((self.root / 'injected').read_text(), '200\n')
        self.assertEqual((self.root / 'resets').read_text(), 'reset\n')

    def test_log_rotates_at_64kb(self):
        log = self.root / 'var/mobile/Library/Logs/thermallight-autoload.log'
        log.write_bytes(b'X' * 70000)
        self.assertEqual(self.run_loader().returncode, 0)
        rotated = self.root / 'var/mobile/Library/Logs/thermallight-autoload.log.1'
        self.assertTrue(rotated.exists())
        self.assertEqual(rotated.stat().st_size, 70000)
        self.assertLess(log.stat().st_size, 4096)

    def test_failed_injector_never_retried(self):
        injector = self.root / 'var/jb/usr/bin/opainject'
        injector.write_text('#!/bin/sh\necho attempt >>"' + str(self.root / 'injected') + '"\nexit 1\n')
        self.assertEqual(self.run_loader().returncode, 20)
        self.assertEqual(self.run_loader().returncode, 0)
        self.assertEqual((self.root / 'injected').read_text(), 'attempt\n')

    def test_live_lock_prevents_overlap(self):
        with self.lock.open('w') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            self.assertEqual(self.run_loader().returncode, 0)
            self.assertNotInjected()

    def test_process_death_releases_lock(self):
        original = Path(self.script).read_text()
        Path(self.script).write_text('echo locked\nread -r line\n')
        proc = subprocess.Popen([str(self.launcher)], stdin=subprocess.PIPE,
                                stdout=subprocess.PIPE, text=True)
        try:
            self.assertTrue(select.select([proc.stdout], [], [], 3)[0])
            self.assertEqual(proc.stdout.readline().strip(), 'locked')
            self.assertEqual(self.run_loader().returncode, 0)
            self.assertNotInjected()
        finally:
            proc.kill()
            proc.communicate(timeout=3)
        self.assertTrue(self.lock.is_file())
        Path(self.script).write_text(original)
        self.assertEqual(self.run_loader().returncode, 0)
        self.assertEqual((self.root / 'injected').read_text(), '200\n')

    def test_pid_change_during_settle_aborts(self):
        sleeper = self.root / 'var/jb/bin/sleep'
        sleeper.write_text('#!/bin/sh\ncat >"' + str(self.root / 'mock-ps') +
                           '" <<\'EOF\'\n#!/bin/sh\necho "201 ?? /usr/libexec/backboardd"\nEOF\n')
        self.assertEqual(self.run_loader().returncode, 20)
        self.assertNotInjected()


if __name__ == '__main__':
    unittest.main(verbosity=2)
