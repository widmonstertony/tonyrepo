#!/bin/bash
set -euo pipefail
# Run from the provisioned port root of r84.
test -f madeira-d3d12/src/unix/madeira_atomic32.cpp
bash build/win32u-unix/build.sh
MADEIRA_ONLY=madeira_atomic32 bash build/dxmt-ios/build.sh
MADEIRA_ONLY=winemetal_unix bash build/dxmt-ios/build.sh
MADEIRA_ONLY=madeira_ir_unix bash build/dxmt-ios/build.sh
bash build/madeira-d3d12/build-pe.sh
out=build/madeira-d3d12/out-pe
dest=app/Madeira/arm64ec-windows
cmp "$out/madeira_d3d12.dll" "$out/d3d12.dll"
for dll in d3d12.dll madeira_d3d12.dll; do
  grep -aq 'winpad-rg' "$out/$dll"
  cp "$out/$dll" "$dest/$dll"
  cmp "$out/$dll" "$dest/$dll"
done
