#!/usr/bin/env python3
"""Build a standalone rootless compatibility package without publishing an APT update."""
import plistlib
import subprocess
import sys
from pathlib import Path
import runpy

ROOT = Path(__file__).resolve().parent
OUT = ROOT / 'build'
OUT.mkdir(exist_ok=True)
PACKAGE = 'com.tony.iosmcp-safecapture'
VERSION = '1.0.0'
NAME = 'IOSMCPSafeCapture'
CONTROL = f"""Package: {PACKAGE}
Name: iOS MCP SafeCapture
Version: {VERSION}
Architecture: iphoneos-arm64
Maintainer: widmonstertony
Section: Utilities
Priority: optional
Depends: firmware (>= 16.0), firmware (<< 18.0), ellekit, com.witchan.ios-mcp (= 1.2.7)
Description: Bounded, software-only JPEG screenshot encoding for iOS MCP.
Rootless: true
"""

def run(*args):
    subprocess.run(args, cwd=ROOT, check=True)

def main():
    flags = ['-O2', '-fobjc-arc', '-fblocks', '-Wall', '-Wextra', '-Werror',
             '-framework', 'Foundation', '-framework', 'CoreGraphics']
    run('xcrun', '--sdk', 'macosx', 'clang', *flags, '-framework', 'ImageIO',
        '-fsanitize=undefined', '-fno-sanitize-recover=undefined', 'Test.m', '-o', OUT/'test')
    run(OUT/'test')
    if '--test' in sys.argv:
        return
    target = '/var/jb/usr/lib/TweakInject/' + NAME
    slices = []
    for arch in ['arm64', 'arm64e']:
        binary = OUT/arch
        run('xcrun', '--sdk', 'iphoneos', 'clang', '-target', arch + '-apple-ios16.0',
            *flags, '-framework', 'UIKit', '-dynamiclib', '-Wl,-install_name,' + target + '.dylib',
            'SafeCapture.m', '-o', binary)
        slices.append(binary)
    dylib = OUT/(NAME+'.dylib')
    run('lipo', '-create', *slices, '-output', dylib)
    run('codesign', '-f', '-s', '-', dylib)
    run('codesign', '--verify', '--strict', dylib)
    tools = runpy.run_path(str(ROOT.parent/'iosmcp-safevision-1.0.1'/'package.py'))
    tar = tools['write_tar']
    plist = plistlib.dumps({'Filter': {'Bundles': ['com.apple.springboard']}})
    package = tools['write_deb'](tar([('control', CONTROL.encode(), 0o644)]),
        tar([(target[1:]+'.dylib', dylib.read_bytes(), 0o755), (target[1:]+'.plist', plist, 0o644)]))
    path = ROOT.parent.parent/'debs'/f'{PACKAGE}_{VERSION}_iphoneos-arm64.deb'
    path.write_bytes(package)
    print(path)

if __name__ == '__main__':
    main()
