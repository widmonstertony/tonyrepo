"""Build the standalone iPhone edition without replacing either iPad package."""
import package as pkg
from datetime import datetime, timezone
from email.utils import format_datetime
import plistlib, subprocess, tempfile, hashlib

ID='com.tony.thermalcontrol.phone'
VERSION='3.9.5-1'
PANE='TonyPhoneThermalSettings'
TWEAK='TonyPhoneThermal'
CONTROL=f'''Package: {ID}
Name: ThermalLightControl · iPhone
Version: {VERSION}
Architecture: iphoneos-arm64
Description: iPhone 温度与亮度。查看电池温度和系统热状态，可选降温后恢复亮度。与旧版独立共存。 Does not override thermal protection.
Maintainer: widmonstertony
Author: widmonstertony
Section: Tweaks
Depends: firmware (>= 16.0), firmware (<< 18.0), mobilesubstrate (>= 0.9.5000), preferenceloader
Priority: optional
Rootless: true
'''
PREINST=b'''#!/var/jb/bin/sh
set -eu
case "$(/var/jb/usr/sbin/sysctl -n hw.machine)" in
    iPhone[0-9]*,*) exit 0 ;;
    *) echo "iPhone only. On iPad use ThermalLightControl for iPadOS." >&2; exit 1 ;;
esac
'''

def build():
    clang=subprocess.check_output(['xcrun','--find','clang'],text=True).strip()
    sdk=pkg.resolve_sdk()
    flags=['-fobjc-arc','-fblocks','-framework','Foundation','-framework','UIKit']
    pkg.OUT.mkdir(exist_ok=True)
    pkg.compile_universal_binary(clang,sdk,TWEAK+'.dylib','src/Phone.m',
        [*flags,'-dynamiclib','-Wl,-install_name,/var/jb/usr/lib/TweakInject/'+TWEAK+'.dylib'])
    pkg.compile_universal_binary(clang,sdk,PANE,'src/Phone.m',
        [*flags,'-framework','IOKit','-DTP_SETTINGS=1','-bundle'])
    pane='var/jb/Library/PreferenceBundles/'+PANE+'.bundle/'
    lib='var/jb/usr/lib/TweakInject/'+TWEAK
    ctl='TonyPhoneThermalController'
    files={
      pane+PANE:((pkg.OUT/PANE).read_bytes(),0o755),
      pane+'Info.plist':(plistlib.dumps(dict(CFBundleIdentifier=ID+'.prefs', CFBundleName=PANE,
          CFBundleExecutable=PANE,CFBundleVersion='3.9.5',CFBundleShortVersionString='3.9.5',
          CFBundlePackageType='BNDL', NSPrincipalClass=ctl)),0o644),
      'var/jb/Library/PreferenceLoader/Preferences/'+TWEAK+'.plist':(plistlib.dumps(dict(entry=dict(
          bundle=PANE,cell='PSLinkCell',detail=ctl,isController=True,label='ThermalLight · 手机温度'))),0o644),
      lib+'.dylib':((pkg.OUT/(TWEAK+'.dylib')).read_bytes(),0o755),
      lib+'.plist':(plistlib.dumps({'Filter':{'Bundles':['com.apple.springboard']}}),0o644)}
    payload=pkg.write_deb(pkg.write_tar({'control':(CONTROL.encode(),0o644),'preinst':(PREINST,0o755)}),pkg.write_tar(files))
    old=pkg.PACKAGE,pkg.VERSION
    try:
        pkg.PACKAGE,pkg.VERSION=ID,VERSION
        pkg.update_index(payload,CONTROL,format_datetime(datetime.now(timezone.utc),usegmt=True))
    finally:
        pkg.PACKAGE,pkg.VERSION=old
    print(hashlib.sha256(payload).hexdigest(),ID,VERSION)
if __name__=='__main__':build()
