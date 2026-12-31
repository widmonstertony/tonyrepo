"""Validate mobile shader selection. Optional stock shader pairs come from a render capture."""
from pathlib import Path
import subprocess
import sys
import tempfile

engine = Path(__file__).resolve().parents[1] / "engine"
region = (engine/"WMEffectRegions.inc").read_text()
signature = region[region.index('static uint64_t WMProgramSignature'):region.index('struct WMEffectChain')]
mobile = (engine/"WMMobilePasses.inc").read_text()
constants = next(line for line in mobile.splitlines() if line.startswith('constexpr uint64_t wmWater='))
code = r"""
#include <cassert>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>
enum class SceneMetalStageKind { Vertex, Fragment };
struct SceneMetalStage { SceneMetalStageKind kind; std::string source; };
""" + signature + constants + r"""
#include "WMStockEffects.inc"
using K=SceneMetalStageKind;
using Stages=std::vector<SceneMetalStage>;
int main(int argc,char** argv) {
    Stages empty;
    assert(!WMStockVariant(empty,wmWater));
    Stages unknown{{K::Vertex,"v"},{K::Fragment,"f"}};
    assert(!WMStockVariant(unknown,WMProgramSignature(unknown)));
    assert(!WMStockVariant(unknown,wmFoliage));
    assert(!WMStockVariant(unknown,wmWater));
    assert(!WMStockVariant(unknown,0x90ed824104228731ULL));
    for(auto key : {0xd13f5a0c9216596fULL,0xea37b6b59af05883ULL,0x1fa5507e5282ecfaULL})
        assert(!WMStockVariant(unknown,key));
    for(int i=1;i<argc;i+=2){
        Stages input;
        for(int j=0;j<2;j++){
            std::ifstream file(argv[i+j],std::ios::binary);
            assert(file);
            input.push_back({j?K::Fragment:K::Vertex,
                std::string(std::istreambuf_iterator<char>(file),{})});
        }
        auto modified=input;
        modified[1].source+="\n// custom\n";
        assert(!WMStockVariant(modified,WMProgramSignature(modified)));
        auto variant=input;
        auto key=WMProgramSignature(input);
        assert(WMStockVariant(variant,key));
        assert(WMProgramSignature(variant)!=key);
        assert(variant[1].source!=input[1].source);
        assert(!WMStockVariant(variant,WMProgramSignature(variant)));
        for(int j=0;j<2;j++)
            std::ofstream(std::to_string(i+j)+".metal")<<variant[j].source;
    }
}
"""
pairs = [p.resolve() for p in map(Path,sys.argv[1:])]
assert len(pairs)%2 == 0
with tempfile.TemporaryDirectory() as folder:
    path=Path(folder)/"test.cpp"
    path.write_text(code)
    binary=path.with_suffix("")
    subprocess.run(["clang++","-std=c++20","-I",engine,path,"-o",binary],check=True)
    subprocess.run([binary,*pairs],cwd=folder,check=True)
    for i in range(1,len(pairs)+1):
        subprocess.run(["xcrun","--sdk","iphoneos","metal","-std=ios-metal2.4",
                        "-mios-version-min=16.0","-c",f"{i}.metal","-o",f"{i}.air"],
                       cwd=folder,check=True)
print(f"PASS stock variant rejection and fallback, {len(pairs)} iOS Metal stages compiled")
