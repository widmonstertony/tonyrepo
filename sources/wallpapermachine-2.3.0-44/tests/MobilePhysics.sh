set -e
src=build/wm-engine-src/Renderer/Engine/src
clang++ -std=c++20 -O1 -Wl,-dead_strip -Iios-deps/include -I"$src" -I"$src"/Utils/include -I"$src"/Scene/include -Ibuild/wm-engine-src/ThirdParty "$src"/Scene/Parse/WPPuppetPhysics.cpp tests/MobilePhysics.cpp -o build/saver/physical-test
build/saver/physical-test
