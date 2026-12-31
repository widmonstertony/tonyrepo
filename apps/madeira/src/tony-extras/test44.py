import pathlib,subprocess,tempfile
P=pathlib.Path
c=P('Madeira/madeira-d3d12/src/pe/madeira_d3d12.c').read_text()
src='''#include <string.h>
#include <stdint.h>
#include <assert.h>
typedef uint16_t UINT16;
typedef uint32_t UINT32;
typedef uint64_t UINT64, obj_handle_t;
static int g_use_dedup=1,g_es_use_skipped;
#define mad_cfg_int_pe(x,y) (y)
#define InterlockedIncrement(x) (++*x)
struct mad_exec {
''' + c[c.index('    obj_handle_t ud_enc;'):c.index('    /* What ud_enc')] +''' unsigned ud_roots,ud_views;
};
''' + c[c.index('static unsigned mad_ud_hash('):c.index('/* The list\'s root resources and the device')] + '''
int main(void){
 struct mad_exec e={0}; mad_use_begin(&e,10);
 for(int i=1;i<=150;i++)assert(!mad_use_seen(&e,10,i,1,1));
 e.ud_committed=e.ud_n;
 for(int i=151;i<=520;i++)assert(!mad_use_seen(&e,10,i,1,1));
 mad_use_begin(&e,10);
 for(int i=1;i<=150;i++)assert(mad_use_seen(&e,10,i,1,1));
 for(int i=151;i<=520;i++)assert(!mad_use_seen(&e,10,i,1,1));
 mad_use_begin(&e,10);
 assert(!mad_use_seen(&e,10,1,3,1));
 assert(!mad_use_seen(&e,10,1,3,3));
 assert(mad_use_seen(&e,10,1,1,2));
 mad_use_begin(&e,11); assert(!mad_use_seen(&e,11,1,1,1));
 e.ud_committed=e.ud_n; e.ud_enc=0;
 mad_use_begin(&e,11); assert(!mad_use_seen(&e,11,1,1,1));
}
'''
s=P('Madeira/app/Madeira/Library.swift').read_text()
swift='''import Foundation
struct MadeiraConfig {
 static func flag(_ s:String)->Bool {true}
 static func get(_ s:String)->String? {nil}
}
struct Test {
 var values:[String:String]=[:]
 func ownLine(_ s:String)->String? {values[s]}
''' + s[s.index('    private func feverArguments('):s.index('    /// The program\'s own arguments:')] + '''
 func run(_ text:String)->String {feverArguments(text)}
}
let a = Test().run("")
precondition(a.contains("--single-process") && a.contains("--disable-background-timer-throttling") && a.contains("--js-flags=--jitless"))
precondition(Test().run(a)==a)
let b = Test(values:["env.MADEIRA_FEVER_SINGLE_PROCESS":"0","env.MADEIRA_JITLESS":"0"]).run("--disable-features=Existing --js-flags=--existing")
precondition(!b.contains("--single-process") && !b.contains("--jitless") && b.contains("--disable-features=Existing --js-flags=--existing"))
precondition(Test().run("--disable-features=Existing").components(separatedBy:"--disable-features=").count == 2)
'''
with tempfile.TemporaryDirectory() as td:
 d=P(td)
 (d/'dedup.c').write_text(src)
 (d/'args.swift').write_text(swift)
 subprocess.run(['clang','-O2',d/'dedup.c','-o',d/'test'],check=True)
 subprocess.run([d/'test'],check=True)
 print("dedup OK")
 subprocess.run(['swift',d/'args.swift'],check=True)
 print("fever OK")
