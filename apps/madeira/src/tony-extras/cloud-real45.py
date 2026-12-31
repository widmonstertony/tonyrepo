import tempfile,subprocess
from pathlib import Path
src=Path('Madeira/app/Madeira/SteamOwnedLibrary.swift').read_text()
part=src[src.index('    func settleCloud('):src.index('    // MARK: Upload and quit')]
s='''import Foundation
struct SteamLog { static func event(_ x: String) { print(x) } }
@MainActor final class Steam {
 enum CloudHold: Equatable { case syncing, stale, unchecked(String?), conflict(Int) }
 struct State { var problem:String? }
 var cloud:[Int:State] = [:]
 var cloudWaitingFor:Int?
 var hold:CloudHold?
 var calls = 0
 static let cloudPlayCheck = true
 func cloudHold(_ id:Int)->CloudHold? {hold}
 func syncCloud(_ id:Int) async { calls+=1; hold=nil }
''' + part + '''
}
@main struct App {
 @MainActor static func main() async {
 let s = Steam()
 for result:Steam.CloudHold? in [nil,.unchecked("offline"),.conflict(1)] {
   s.hold = .syncing
   let a = Task { await s.settleCloud(7,patience:2) }
   try? await Task.sleep(nanoseconds:50_000_000)
   precondition(s.cloudWaitingFor == 7)
   s.hold=result
   let actual = await a.value
   precondition(actual==result && s.cloudWaitingFor==nil && s.calls==0)
 }
 s.hold = .syncing
 let b = await s.settleCloud(7,patience:0)
 precondition(b == .syncing && s.calls==0 && s.cloudWaitingFor==nil)
 s.hold = .stale
 let c = await s.settleCloud(7)
 precondition(c==nil && s.calls==1)
 print("5 settle tests passed")
 }
}
'''
with tempfile.TemporaryDirectory() as d:
 f=Path(d)/'test.swift'
 f.write_text(s)
 subprocess.run(['swiftc','-parse-as-library',str(f),'-o',d+'/check'],check=True)
 subprocess.run([d+'/check'],check=True)
