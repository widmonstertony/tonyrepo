#!/bin/bash
set -euo pipefail
task_root=$(cd "$(dirname "$0")/../.." && pwd)
task_tc="$task_root/toolchains/llvm-mingw-20260421-ucrt-macos-universal/bin"
for task_arch in arm64ec; do
    "$task_tc/$task_arch-w64-mingw32-clang" -O2 -Wall -Wextra -o "$task_root/app/Madeira/$task_arch-windows/icacls.exe" "$task_root/build/windows-tools/icacls_grant.c" -ladvapi32 -lshell32
    "$task_tc/$task_arch-w64-mingw32-strip" --strip-debug "$task_root/app/Madeira/$task_arch-windows/icacls.exe"
done

cp "$task_root/app/Madeira/arm64ec-windows/icacls.exe" "$task_root/app/Madeira/aarch64-windows/icacls.exe"
