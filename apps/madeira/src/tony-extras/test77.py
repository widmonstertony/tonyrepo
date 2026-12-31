"""From the patched source root on a Mac with Xcode and the Metal toolchain."""
from pathlib import Path
import ast,subprocess,tempfile
s=Path('dxmt/src/winemetal/unix/winemetal_unix.c').read_text()
start='static const char *g_fg_msl ='
end=';\n\nstatic struct {\n  NSUInteger w, h;'
msl=ast.literal_eval('('+s.split(start)[1].split(end)[0]+')')
with tempfile.TemporaryDirectory() as p:
 t=Path(p)
 (t/'flow.metal').write_text(msl)
 subprocess.run(['xcrun','-sdk','iphoneos','metal','-std=metal3.0','-mios-version-min=16.0','-c',t/'flow.metal','-o',t/'flow.air'],check=True)
 subprocess.run(['clang','-fobjc-arc','-framework','Foundation','-framework','Metal',Path(__file__).with_suffix('.m'),'-o',t/'test'],check=True)
 subprocess.run([t/'test',t/'flow.metal'],check=True)
