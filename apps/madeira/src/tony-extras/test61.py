from pathlib import Path
import subprocess,tempfile
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift'
 p.write_text(r'''
import Foundation
final class SlowStore: UserDefaults, @unchecked Sendable {
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    var pause = false
    override func set(_ value: Any?, forKey key: String) {
        if pause {
            pause = false
            entered.signal()
            precondition(release.wait(timeout: .now()+5) == .success)
        }
        super.set(value, forKey:key)
    }
}
let suite = "winpad-meter-test-" + UUID().uuidString
let store = SlowStore(suiteName:suite)!
defer { store.removePersistentDomain(forName:suite) }
JITPoolSmall.defaults = store
JITPoolFit.defaults = store
_ = JITPoolSmall.begin(windowsPath:"higu.exe", standard:512)
store.pause = true
let done = DispatchSemaphore(value:0)
DispatchQueue.global().async {
    JITPoolMeter.note("[pool-warmer] cycle=30 touched=100 pages (head=0x1000000 tail=0x1000000)")
    done.signal()
}
precondition(store.entered.wait(timeout:.now()+3) == .success)
precondition(JITPoolMeter.current.headPeak == (16 << 20))
JITPoolMeter.note("[pool-warmer] cycle=60 touched=100 pages (head=0x3000000 tail=0x1000000)")
DispatchQueue.concurrentPerform(iterations: 200) { _ in
    JITPoolMeter.note("[jit-pool] EXHAUSTED (image 0x1+0x2): want=0x3060000 bump=0x3000000/0x2c000000 tail_resv=0x0 freelist=0")
}
precondition(JITPoolMeter.current.exhausted == 200)
store.release.signal()
precondition(done.wait(timeout:.now()+3) == .success)
precondition(JITPoolSmall.load()["higu.exe"]!.headMB == 48)
print("PASS: UI snapshot and 200 updates while defaults writer stalls, latest peak persisted")
''')
 subprocess.run(['swiftc','app/Madeira/JITPoolMeter.swift',str(p),'-o',d+'/meter'],check=True)
 subprocess.run([d+'/meter'],timeout=12,check=True)
