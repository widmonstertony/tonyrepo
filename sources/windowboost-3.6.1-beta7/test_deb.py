"""Check the exact WindowBoost package destined for device testing, offline."""
import io
import plistlib
import subprocess
import tarfile
from package import PACKAGE, VERSION, OUT, ARCHS

deb = OUT / f"{PACKAGE}_{VERSION}_iphoneos-arm64.deb"

def files(part):
    data = subprocess.check_output(["ar", "-p", str(deb), part + ".tar.gz"])
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as f:
        return {m.name.removeprefix("./"): f.extractfile(m).read() for m in f if m.isfile()}

ctl = files("control")["control"].decode().splitlines()
assert f"Package: {PACKAGE}" in ctl and f"Version: {VERSION}" in ctl
payload = files("data")
prefix = "var/jb/usr/lib/TweakInject/"
bundle = "var/jb/Library/PreferenceBundles/WindowBoostSettings.bundle/"
for name in ("WindowBoost.dylib", "WindowBoostPhone.dylib", "WindowBoostSettings"):
    binary = OUT / name
    assert payload[(prefix if name.endswith(".dylib") else bundle) + name] == binary.read_bytes()
    assert set(subprocess.check_output(["lipo", "-archs", binary], text=True).split()) == set(ARCHS)
for suffix in ("", "@2x", "@3x"):
    assert payload[bundle+"icon"+suffix+".png"].startswith(b"\x89PNG\r\n\x1a\n")
def targets(lib):
    return set(plistlib.loads(payload[prefix+lib+".plist"])["Filter"]["Bundles"])
assert targets("WindowBoost") == {"com.apple.springboard", "com.apple.Preferences"}
assert targets("WindowBoostPhone") == {"com.apple.UIKit"}
assert not any("Library/Preferences/" in path or "LaunchDaemons/" in path for path in payload)
print(f"PASS {VERSION} package, 3 universal binaries, icons, injection filters and preferences isolation")
