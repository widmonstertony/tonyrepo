# SPDX-License-Identifier: GPL-3.0-or-later
# Run from the patched source root on macOS. Uses only a fresh temporary folder.
import tempfile,subprocess
from pathlib import Path
src=Path('app/Madeira/')
dock=(src/'DockInstallers.swift').read_text()
continuity=(src/'SteamContinuity.swift').read_text()
a=dock.index('    nonisolated static func inside(')
b=dock.index('        // Drive libraries:',a)
c=continuity.index('    static let legacy')
d=continuity.index('    // A relative link',c)
s='''import Foundation
enum SteamContinuity {
'''+continuity[c:d].replace('FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]','docs')+''' }
enum Test {
'''+dock[a:b].replace('#if os(iOS)','').replace('#endif','')+'''        return false
    }
}
let fm=FileManager.default
let docs=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
let drive=docs.appendingPathComponent("wine/drive_c")
let mount=drive.appendingPathComponent(SteamContinuity.legacy)
let real=docs.appendingPathComponent(SteamContinuity.local)
let outside=docs.appendingPathComponent("MadeiraSteam/steamapps-other")
defer { try? fm.removeItem(at:docs) }
for d in [mount.deletingLastPathComponent(),real.appendingPathComponent("common/Test"),outside] {
 try fm.createDirectory(at:d,withIntermediateDirectories:true)
}
try fm.createSymbolicLink(atPath:mount.path,withDestinationPath:"../../../../MadeiraSteam/steamapps/")
try fm.createSymbolicLink(at:real.appendingPathComponent("common/escape"),withDestinationURL:outside)
try fm.createSymbolicLink(at:drive.appendingPathComponent("rogue"),withDestinationURL:real)
func ok(_ url:URL)->Bool {Test.inside(url,drive:drive)}
precondition(ok(mount))
precondition(ok(mount.appendingPathComponent("common/Test")))
precondition(!ok(mount.appendingPathComponent("common/escape")))
precondition(!ok(outside))
precondition(!ok(drive.appendingPathComponent("rogue")))
precondition(ok(mount.deletingLastPathComponent()))
print("6 mount cases passed")
'''

def sample(first, after):
 i=dock.index(first)
 return dock[i:dock.index(after,i)]
s+=sample("struct SteamInstallRun:", "    static func values(script:") + sample("    private static func tokens(", "    static func mark(_ runs:") + "}\n"
s+=sample("enum DockInstallScripts {","    /// The value a run") + "}\n"
s+=r'''
let game=mount.appendingPathComponent("common/Test")
let nested=game.appendingPathComponent("Demo/Binaries/Win64")
try fm.createDirectory(at:nested,withIntermediateDirectories:true)
let script=nested.appendingPathComponent("installscript.vdf")
let scriptText = #"{ "Run Process" { "demo" { "process 1" "%INSTALLDIR%\Demo\Binaries\Win64\install_pspc_sdk_runtime.bat" "command 1" "quiet" } } }"#
let fixture=Data(scriptText.utf8)
try fixture.write(to:script)
precondition(SteamInstallScripts.scripts(folder:game).isEmpty)
let found=SteamInstallScripts.scripts(folder:game,binaries:true)
precondition(found.count == 1 && found[0].lastPathComponent == script.lastPathComponent)
func parse(_ t:String)->Int { DockInstallScripts.processes(script:Data(t.utf8),installDir:#"C:\Test"#,appID:42).count }
precondition(parse(scriptText)==1)
for bad in ["arbitrary.bat","setup.cmd","..\\install_pspc_sdk_runtime.bat","other&name\\install_pspc_sdk_runtime.bat"] {
 precondition(parse(scriptText.replacingOccurrences(of:"install_pspc_sdk_runtime.bat",with:bad))==0)
}
precondition(parse(scriptText.replacingOccurrences(of:"quiet",with:"quiet & invalid"))==0)
try fm.createSymbolicLink(at:game.appendingPathComponent("Rogue"),withDestinationURL:game.appendingPathComponent("Demo"))
precondition(SteamInstallScripts.scripts(folder:game,binaries:true).count==1)
print("9 discovery and parser cases passed")
'''
with tempfile.TemporaryDirectory() as tmp:
 source=Path(tmp)/'test.swift'
 source.write_text(s)
 subprocess.run(['swift','-module-cache-path',str(Path(tmp)/'cache'),str(source)],check=True)
