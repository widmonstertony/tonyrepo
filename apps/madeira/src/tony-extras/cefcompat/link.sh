set -eu
tc=../Madeira/toolchains/llvm-mingw-20260421-ucrt-macos-universal/bin
echo 'LIBRARY winpadcef102.dll
EXPORTS
  cef_initialize=WinPadInitialize' > sdk.def
"$tc/llvm-nm" sdk/libcef.lib |awk '$2=="T" && $3 ~ /^cef_/ && $3!="cef_initialize" {print "  "$3"=libcef."$3}' >>sdk.def
bash cc.sh -c adapter.cpp -o adapter.o
bash cc.sh -shared -static -Wl,--gc-sections -Wl,--no-insert-timestamp -Wl,--strip-all -o winpadcef102.dll sdk.def adapter.o $(find obj -name '*.o' ! -name 'test.o') sdk/libcef.lib -luser32 -lshlwapi -lole32
"$tc/llvm-objdump" -p winpadcef102.dll |grep 'DLL Name:'
