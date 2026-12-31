#!/usr/bin/env python3
"""Package Tony WallpaperMachine iOS 2.0.0-1 (full standalone iPadOS App + Metal Scene Engine +
Steam QR/Workshop CDN client + wallpapermachined + SpringBoard tweak + Settings bundle)."""
import bz2
import gzip
import hashlib
import io
import os
import plistlib
import posixpath
import shutil
import subprocess
import tarfile
from datetime import datetime, timezone
from email.utils import format_datetime
from pathlib import Path

SOURCE = Path(__file__).resolve().parent
REPO = SOURCE.parent.parent
OUT = SOURCE / 'build'
WM_REF = Path(os.environ.get('WALLPAPERMACHINE_ROOT', REPO.parent / 'WallpaperMachine'))
DEMO_SRC = REPO / 'sources/wallpapermachine-1.0.0/demo/00_Aurora_Live'

PACKAGE = 'com.tony.wallpapermachine'
VERSION = '2.3.0-44'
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


def find_ldid():
    return shutil.which('ldid') or '/opt/homebrew/bin/ldid'


def sign_binary(path: Path, entitlements_plist: Path | None = None):
    cmd = ['codesign', '-f', '-s', '-']
    if entitlements_plist is not None:
        cmd += ['--entitlements', str(entitlements_plist)]
    cmd.append(str(path))
    subprocess.run(cmd, check=True)
    subprocess.run(['codesign', '--verify', '--strict', str(path)], check=True)


def compile_tweak_and_prefs(sdk):
    clang = subprocess.check_output(['xcrun', '--sdk', 'iphoneos', '-f', 'clang'], text=True).strip()

    # 1. WallpaperMachine.dylib (fat arm64 + arm64e, installed in /var/jb/usr/lib/TweakInject/)
    slices = []
    for arch in ARCHS:
        s = OUT / f'WallpaperMachine.dylib.{arch}'
        subprocess.run([
            clang, '-dynamiclib', '-arch', arch, '-isysroot', sdk,
            '-miphoneos-version-min=16.0', '-O2', '-fobjc-arc',
            '-Wall', '-Wextra',
            '-install_name', '/var/jb/usr/lib/TweakInject/WallpaperMachine.dylib',
            '-framework', 'Foundation', '-framework', 'UIKit', '-framework', 'CoreGraphics',
            '-framework', 'AVFoundation', '-framework', 'QuartzCore', '-framework', 'WebKit',
            str(SOURCE / 'tweak/WallpaperMachine.m'), str(SOURCE / 'app/Sources/Bridge/WMFileSchemeHandler.m'),
            '-o', str(s),
        ], check=True)
        slices.append(str(s))
    fat_tweak = OUT / 'WallpaperMachine.dylib'
    subprocess.run(['lipo', '-create', *slices, '-output', str(fat_tweak)], check=True)
    subprocess.run(['strip', '-x', str(fat_tweak)], check=True)

    # 2. WallpaperMachineSettings (fat arm64 + arm64e, pure two-level dyld4-safe!)
    slices = []
    for arch in ARCHS:
        s = OUT / f'WallpaperMachineSettings.{arch}'
        subprocess.run([
            clang, '-bundle', '-arch', arch, '-isysroot', sdk,
            '-miphoneos-version-min=16.0', '-O2', '-fobjc-arc',
            '-Wall', '-Wextra',
            '-framework', 'Foundation', '-framework', 'UIKit',
            str(SOURCE / 'prefs/WMSettingsBundle.m'),
            '-o', str(s),
        ], check=True)
        slices.append(str(s))
    fat_prefs = OUT / 'WallpaperMachineSettings'
    subprocess.run(['lipo', '-create', *slices, '-output', str(fat_prefs)], check=True)
    subprocess.run(['strip', '-x', str(fat_prefs)], check=True)


    # 3. wallpapermachined (arm64, links libWallpaperMachineEngine.dylib + cursor socket!)
    subprocess.run([
        clang, '-arch', 'arm64', '-isysroot', sdk,
        '-miphoneos-version-min=16.0', '-O2', '-fobjc-arc',
        '-Wall', '-Wextra',
        '-I', str(SOURCE / 'app/Sources/Bridge'),
        '-L', str(OUT), '-lWallpaperMachineEngine',
        '-Wl,-rpath,/var/jb/usr/lib',
        '-framework', 'Foundation', '-framework', 'UIKit', '-framework', 'CoreGraphics',
        '-framework', 'AVFoundation',
        '-framework', 'QuartzCore', '-framework', 'Metal',
        '-framework', 'IOSurface',
        str(SOURCE / 'daemon/wallpapermachined.m'),
        '-o', str(OUT / 'wallpapermachined'),
    ], check=True)


def make_icons():
    icon_dir = OUT / 'icons'
    icon_dir.mkdir(exist_ok=True)
    src = SOURCE / 'app/AppIcon1024.png'
    if not src.exists():
        src = WM_REF / 'App/Resources/Assets.xcassets/AppIconDay.imageset/day.png'
    icons = {}
    if src.exists():
        for name, px in [('AppIcon60x60@2x.png', 120), ('AppIcon60x60@3x.png', 180),
                         ('AppIcon76x76@2x.png', 152), ('AppIcon83.5x83.5@2x.png', 167)]:
            dst = icon_dir / name
            subprocess.run(['sips', '-z', str(px), str(px), str(src), '--out', str(dst)],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            icons[name] = dst.read_bytes()
    return icons


def make_package():
    OUT.mkdir(exist_ok=True)
    sdk = resolve_sdk()
    # Build the Swift preview from the same sources as the daemon. Reusing
    # the last app binary silently packaged old scaling behavior.
    swift = SOURCE / 'app/Sources'
    web_handler = OUT / 'WMFileSchemeHandler.o'
    subprocess.run([
        'xcrun', '--sdk', 'iphoneos', 'clang', '-target', 'arm64-apple-ios16.0', '-isysroot', sdk,
        '-O2', '-fobjc-arc', '-c', str(swift / 'Bridge/WMFileSchemeHandler.m'), '-o', str(web_handler)
    ], check=True)
    subprocess.run([
        'xcrun', '--sdk', 'iphoneos', 'swiftc', '-sdk', sdk, '-target', 'arm64-apple-ios16.0',
        '-O', '-whole-module-optimization', '-swift-version', '5',
        '-module-cache-path', str(OUT / 'ModuleCache'), '-module-name', 'WallpaperMachine', '-import-objc-header', str(swift / 'Bridge/Bridging-Header.h'),
        '-L', str(OUT), '-lWallpaperMachineEngine', '-Xlinker', '-rpath', '-Xlinker', '/var/jb/usr/lib',
        *map(str, sorted(swift.rglob('*.swift'))), str(web_handler), '-o', str(OUT / 'WallpaperMachine')
    ], check=True)
    compile_tweak_and_prefs(sdk)

    # Entitlements for WallpaperMachine.app (no-sandbox rootless + Keychain persistence)
    app_ent = OUT / 'app.entitlements.plist'
    app_ent.write_bytes(plistlib.dumps({
        'platform-application': True,
        'com.apple.private.security.no-sandbox': True,
        'com.apple.private.security.no-container': True,
        # The preview uses the same Metal device and IOSurface-backed
        # drawables as the renderer. It does not need screen capture.
        'com.apple.security.iokit-user-client-class': [
            'AGXDeviceUserClient', 'IOGPUDeviceUserClient', 'IOSurfaceRootUserClient',
        ],
        'application-identifier': 'com.tony.wallpapermachine',
        'keychain-access-groups': ['com.tony.wallpapermachine'],
    }))

    # Entitlements for wallpapermachined (remote CAContext + Metal GPU in background daemon + no-sandbox)
    daemon_ent = OUT / 'daemon.entitlements.plist'
    daemon_ent.write_bytes(plistlib.dumps({
        'platform-application': True,
        'com.apple.private.security.no-sandbox': True,
        'com.apple.private.security.no-container': True,
        'com.apple.QuartzCore.displayable-context': True,
        'com.apple.QuartzCore.global-capture': True,
        'com.apple.QuartzCore.secure-mode': True,
        'com.apple.private.allow-explicit-graphics-priority': True,
        'com.apple.private.IOSurface.protected-access': True,
        'com.apple.private.metal.allow-background-execution': True,
        'com.apple.private.memorystatus': True,
        'com.apple.security.iokit-user-client-class': [
            'AGXDeviceUserClient',
            'IOGPUDeviceUserClient',
            'IOSurfaceRootUserClient',
        ],
    }))

    # Sign every Mach-O binary cleanly with ldid
    sign_binary(OUT / 'libWallpaperMachineEngine.dylib')
    sign_binary(OUT / 'WallpaperMachine', app_ent)
    sign_binary(OUT / 'wallpapermachined', daemon_ent)
    sign_binary(OUT / 'WallpaperMachine.dylib')
    sign_binary(OUT / 'WallpaperMachineSettings')

    files = {}

    # 1. Shared Metal Scene Engine + Rust naga + Steam decompressor dylib
    files['var/jb/usr/lib/libWallpaperMachineEngine.dylib'] = (
        (OUT / 'libWallpaperMachineEngine.dylib').read_bytes(), 0o755
    )

    # 2. Standalone WallpaperMachine.app
    app_root = 'var/jb/Applications/WallpaperMachine.app'
    files[f'{app_root}/WallpaperMachine'] = ((OUT / 'WallpaperMachine').read_bytes(), 0o755)
    icons = make_icons()
    for icon_name, icon_bytes in icons.items():
        files[f'{app_root}/{icon_name}'] = (icon_bytes, 0o644)

    app_info = {
        'CFBundleDevelopmentRegion': 'zh_CN',
        'CFBundleDisplayName': 'WallpaperMachine',
        'CFBundleExecutable': 'WallpaperMachine',
        'CFBundleIdentifier': 'com.tony.wallpapermachine',
        'CFBundleInfoDictionaryVersion': '6.0',
        'CFBundleName': 'WallpaperMachine',
        'CFBundlePackageType': 'APPL',
        'CFBundleShortVersionString': VERSION.split('-')[0],
        'CFBundleVersion': VERSION.split('-')[0].replace('.', ''),
        'LSRequiresIPhoneOS': True,
        'MinimumOSVersion': '16.0',
        'UIDeviceFamily': [1, 2],
        'UIRequiresFullScreen': False,
        'UILaunchScreen': {},
        'UISupportedInterfaceOrientations': [
            'UIInterfaceOrientationPortrait',
            'UIInterfaceOrientationLandscapeLeft',
            'UIInterfaceOrientationLandscapeRight',
        ],
        'UISupportedInterfaceOrientations~ipad': [
            'UIInterfaceOrientationPortrait',
            'UIInterfaceOrientationPortraitUpsideDown',
            'UIInterfaceOrientationLandscapeLeft',
            'UIInterfaceOrientationLandscapeRight',
        ],
        'NSAppTransportSecurity': {
            'NSAllowsArbitraryLoads': True,
        },
        'CFBundleIcons': {
            'CFBundlePrimaryIcon': {
                'CFBundleIconFiles': ['AppIcon60x60'],
            }
        },
        'CFBundleIcons~ipad': {
            'CFBundlePrimaryIcon': {
                'CFBundleIconFiles': ['AppIcon60x60', 'AppIcon76x76', 'AppIcon83.5x83.5'],
            }
        },
    }
    files[f'{app_root}/Info.plist'] = (plistlib.dumps(app_info), 0o644)

    # 3. Out-of-process Metal Scene Daemon + LaunchDaemon plist
    files['var/jb/usr/libexec/wallpapermachined'] = ((OUT / 'wallpapermachined').read_bytes(), 0o755)
    ld_plist = {
        'Label': 'com.tony.wallpapermachined',
        'ProgramArguments': ['/var/jb/usr/libexec/wallpapermachined'],
        'UserName': 'mobile',
        'RunAtLoad': True,
        'KeepAlive': True,
        'ProcessType': 'Interactive',
        'POSIXSpawnType': 'Interactive',
        'JetsamProperties': {
            'JetsamPriority': 10,
            'JetsamMemoryLimit': 768,
        },
        'StandardErrorPath': '/var/mobile/Library/Logs/wallpapermachined.log',
    }
    files['var/jb/Library/LaunchDaemons/com.tony.wallpapermachined.plist'] = (plistlib.dumps(ld_plist), 0o644)

    # 4. SpringBoard Tweak (ElleKit TweakInject)
    files['var/jb/usr/lib/TweakInject/WallpaperMachine.dylib'] = (
        (OUT / 'WallpaperMachine.dylib').read_bytes(), 0o755
    )
    tweak_filter = {'Filter': {'Bundles': ['com.apple.springboard']}}
    files['var/jb/usr/lib/TweakInject/WallpaperMachine.plist'] = (plistlib.dumps(tweak_filter), 0o644)

    # 5. Settings PreferenceBundle
    bundle_root = 'var/jb/Library/PreferenceBundles/WallpaperMachineSettings.bundle'
    files[f'{bundle_root}/WallpaperMachineSettings'] = (
        (OUT / 'WallpaperMachineSettings').read_bytes(), 0o755
    )
    bundle_info = {
        'CFBundleDevelopmentRegion': 'zh_CN',
        'CFBundleExecutable': 'WallpaperMachineSettings',
        'CFBundleIdentifier': 'com.tony.wallpapermachine.settings',
        'CFBundleInfoDictionaryVersion': '6.0',
        'CFBundleName': 'WallpaperMachine',
        'CFBundlePackageType': 'BNDL',
        'CFBundleShortVersionString': VERSION.split('-')[0],
        'CFBundleVersion': VERSION.split('-')[0].replace('.', ''),
        'NSPrincipalClass': 'WMSettingsListController',
    }
    files[f'{bundle_root}/Info.plist'] = (plistlib.dumps(bundle_info), 0o644)
    pl_entry = {
        'entry': {
            'bundle': 'WallpaperMachineSettings',
            'cell': 'PSLinkCell',
            'detail': 'WMSettingsListController',
            'icon': '',
            'isController': True,
            'label': 'WallpaperMachine',
        }
    }
    files['var/jb/Library/PreferenceLoader/Preferences/WallpaperMachineSettings.plist'] = (
        plistlib.dumps(pl_entry), 0o644
    )

    # 6. Built-in Demo wallpaper
    if DEMO_SRC.exists():
        for demo_file in sorted(DEMO_SRC.iterdir()):
            if demo_file.is_file():
                files[f'var/jb/Library/Application Support/WallpaperMachine/Demo/00_Aurora_Live/{demo_file.name}'] = (
                    demo_file.read_bytes(), 0o644
                )

    # 7. DEBIAN control + postinst + prerm (NEVER auto-respring SpringBoard!)
    postinst = """#!/bin/sh
set -e
LIB_DIR="/var/mobile/Media/WallpaperMachine"
mkdir -p "$LIB_DIR/_shared_assets" "$LIB_DIR/_properties" "$LIB_DIR/_shader_cache"
chown -R mobile:mobile "$LIB_DIR" 2>/dev/null || true

if [ -x /var/jb/usr/bin/uicache ]; then
    /var/jb/usr/bin/uicache -p /var/jb/Applications/WallpaperMachine.app >/dev/null 2>&1 || true
fi

LD_PLIST="/var/jb/Library/LaunchDaemons/com.tony.wallpapermachined.plist"
if [ -f "$LD_PLIST" ]; then
    chown root:wheel "$LD_PLIST" 2>/dev/null || true
    chmod 644 "$LD_PLIST" 2>/dev/null || true
    touch "$LD_PLIST" 2>/dev/null || true
    launchctl bootout system/com.tony.wallpapermachined >/dev/null 2>&1 || true
    launchctl bootstrap system "$LD_PLIST" >/dev/null 2>&1 || launchctl load -w "$LD_PLIST" >/dev/null 2>&1 || true
fi
exit 0
"""

    prerm = """#!/bin/sh
launchctl bootout system/com.tony.wallpapermachined >/dev/null 2>&1 || true
if [ "$1" = "remove" ] && [ -x /var/jb/usr/bin/uicache ]; then
    /var/jb/usr/bin/uicache -u /var/jb/Applications/WallpaperMachine.app >/dev/null 2>&1 || true
fi
exit 0
"""

    control = (
        f'Package: {PACKAGE}\n'
        'Name: Tony WallpaperMachine\n'
        f'Version: {VERSION}\n'
        'Architecture: iphoneos-arm64\n'
        'Description: Full iPadOS/iOS 16-17 port of widmonstertony/WallpaperMachine. Includes a '
        'standalone WallpaperMachine.app with native Steam QR sign-in, Steam Workshop browser, '
        'direct Steam CDN downloads (AppID 431960 & Depot 431961 shared scene assets), real '
        'wescene-renderer Metal Scene Engine (Rust naga GLSL-to-MSL, QuickJS SceneScript, '
        'VideoToolbox WebM), per-wallpaper Properties Editor, Playlists, and crash-isolated '
        'SpringBoard live Home/Lock Screen wallpaper playback coexisting with Stella snow.\n'
        'Maintainer: widmonstertony\n'
        'Author: widmonstertony\n'
        'Section: Tweaks\n'
        'Depends: firmware (>= 16.0), firmware (<< 18.0), ellekit (>= 1.2), preferenceloader\n'
        'Priority: optional\n'
        'Rootless: true\n'
    )

    controls = {
        'control': (control.encode(), 0o644),
        'postinst': (postinst.encode(), 0o755),
        'prerm': (prerm.encode(), 0o755),
    }
    return write_deb(write_tar(controls), write_tar(files)), control


def update_index(package, control, release_date):
    path = deb_path(VERSION)
    index = REPO / 'Packages'
    stanzas = [s for s in index.read_text().strip().split('\n\n')
               if not s.startswith(f'Package: {PACKAGE}\n')]
    stanza = control + f'Filename: {path.relative_to(REPO)}\nSize: {len(package)}'
    for label, alg in [('MD5sum', 'md5'), ('SHA1', 'sha1'), ('SHA256', 'sha256')]:
        stanza += f'\n{label}: {hashlib.new(alg, package).hexdigest()}'
    stanzas.append(stanza)

    plain = ('\n\n'.join(stanzas) + '\n').encode()
    indexes = {'Packages': plain, 'Packages.gz': gzip.compress(plain, mtime=0), 'Packages.bz2': bz2.compress(plain)}
    rel = REPO / 'Release'
    lines = rel.read_text().split('MD5Sum:', 1)[0].rstrip().splitlines()
    for i, line in enumerate(lines):
        if line.startswith('Date:'):
            lines[i] = f'Date: {release_date}'
    for label, alg in [('MD5Sum', 'md5'), ('SHA1', 'sha1'), ('SHA256', 'sha256')]:
        lines.append(label + ':')
        for fn, payload in indexes.items():
            lines.append(f' {hashlib.new(alg, payload).hexdigest()} {len(payload)} {fn}')
    path.write_bytes(package)
    for fn, payload in indexes.items():
        (REPO / fn).write_bytes(payload)
    rel.write_text('\n'.join(lines) + '\n')


if __name__ == '__main__':
    pkg, ctrl = make_package()
    update_index(pkg, ctrl, format_datetime(datetime.now(timezone.utc), usegmt=True))
    out_deb = deb_path(VERSION)
    print(f'Built {out_deb} ({len(pkg) / (1024*1024):.2f} MB) sha256={hashlib.sha256(pkg).hexdigest()}')
