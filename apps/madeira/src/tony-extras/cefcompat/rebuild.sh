#!/bin/bash
# Run in cefcompat next to the existing Madeira source directory.
set -eu
cd "$(dirname "$0")"
fetch() {
  if ! test -e "$1"; then curl --fail --silent --show-error --location "$2" -o "$1"; fi
  printf '%s  %s\n' "$3" "$1" | shasum -a 256 -c -
}
fetch sdk.tar.bz2 'https://cef-builds.spotifycdn.com/cef_binary_102.0.10%2Bgf249b2e%2Bchromium-102.0.5005.115_windows64_minimal.tar.bz2' 7d56d07170b4170a363af385119b05903eff5463827e75b8a2503f1ce77380ae
fetch core.tar.gz 'https://codeload.github.com/CefView/CefViewCore/tar.gz/d80e17723f1e59f633fd8f52d8d6ac5fdf59d59b' abbb73d9b3d44f3e8fa48f835107abb1e98c77ca93574230eb9892abb0061963
mkdir -p sdk core obj
tar -xzf core.tar.gz --strip-components 1 -C core
tar -xjf sdk.tar.bz2 --strip-components 1 -C sdk '*/include/*' '*/libcef_dll/*' '*/LICENSE.txt' '*/Release/libcef.lib'
cp sdk/Release/libcef.lib sdk/libcef.lib
sed 's/@CEFVIEW_WING_NAME@/FeverGamesWeb/;s/"cefViewQuery/"CefViewQuery/;s/"invoke"/"invokeMethod"/' core/src/CefViewCoreProtocol.h.in > CefViewCoreProtocol.h
python3 prepare.py
clang++ -std=c++17 test_origin.cpp -o test_origin
./test_origin
python3 compile.py
bash link.sh
cp winpadcef102.dll ../Madeira/app/Madeira/arm64ec-windows/
