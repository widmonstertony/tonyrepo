"""Run the real Wine registry writer against an isolated, temporary prefix."""
from pathlib import Path
import subprocess,tempfile
base=Path("app/Madeira")
if not base.exists(): base=Path("Madeira")/base
s=(base/'DockInstallers.swift').read_text()
def between(a,b):
 i=s.index(a)
 return s[i:s.index(b,i)]
h='import Foundation\nstruct SteamInstallRun { '+between('enum Hive:', '\n')+' }\nenum SteamInstallScripts {\n'
h+=between('    static func keys(_ hive:', '\n    /// Install scripts')
h+=between('    static func rewrite(hives:', '    static func escape(')+'}\n'
h+=between('struct SteamInstallValue:', '    @MainActor static func prepare(app: Int, prefix: URL)')+'}\n'
h+=r'''
let prefix=URL(fileURLWithPath:CommandLine.arguments[1])
let user=prefix.appendingPathComponent("user.reg")
let system=prefix.appendingPathComponent("system.reg")
let heat=HeatEACompatibility.values(app:1222680)
precondition(heat.count==8 && HeatEACompatibility.values(app:3489700).isEmpty)
precondition(Set(heat.map(\.key)).count==5)
precondition(heat.allSatisfy{$0.hive == .user && !$0.followsInstall && $0.key.hasPrefix("Software\\Wine\\AppDefaults\\EA")})
let first=try SteamInstallRegistry.write(heat,prefix:prefix)
precondition(first==0 && !FileManager.default.fileExists(atPath:user.path))
let seed="WINE REGISTRY Version 2\n\n[Software\\\\Wine\\\\AppDefaults\\\\eadesktop.exe\\\\DllOverrides] 42\n\"DXGI\"=\"native\"\n\n[Example] 43\n\"Other\"=\"中文\"\n"
try Data(seed.utf8).write(to:user)
try Data(seed.utf8).write(to:system)
let second=try SteamInstallRegistry.write(heat,prefix:prefix)
let text=try String(contentsOf:user,encoding:.utf8)
let bak=try Data(contentsOf:user.appendingPathExtension("madeira-bak"))
let sys=try Data(contentsOf:system)
precondition(second==7 && bak==Data(seed.utf8) && sys==bak)
precondition(text.contains("\"DXGI\"=\"native\"") && text.contains("中文"))
precondition(text.components(separatedBy:"\"winegstreamer\"=\"\"").count==5)
let third=try SteamInstallRegistry.write(heat,prefix:prefix)
let last=try Data(contentsOf:user)
precondition(third==0 && last==Data(text.utf8))
let full=SteamInstallRegistry.write(heat,in:"WINE REGISTRY Version 2\n",now:1)
precondition(full.changed==8 && full.text.components(separatedBy:"=\"builtin\"").count==5)
print("PASS Heat: 8 keys / 5 executables, no global or unrelated writes, missing prefix, backup, manual override and idempotence")
'''
with tempfile.TemporaryDirectory() as d:
 f=Path(d)/'main.swift'
 f.write_text(h)
 subprocess.run(['swift',str(f),d],check=True)
