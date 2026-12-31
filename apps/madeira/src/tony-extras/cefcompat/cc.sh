#!/bin/bash
set -e
exec ../Madeira/toolchains/llvm-mingw-20260421-ucrt-macos-universal/bin/x86_64-w64-mingw32-clang++ -DNDEBUG -DWRAPPING_CEF_SHARED -DUNICODE -D_UNICODE -DNOMINMAX -DWIN32_LEAN_AND_MEAN -std=c++17 -O2 -ffunction-sections -fdata-sections -fno-exceptions -fno-rtti -Isdk -Icore/src/Shared -Icore/include -Icore/src -I. -Wno-deprecated-builtins -Wno-unknown-pragmas -Wno-deprecated-declarations -include functional "$@"
