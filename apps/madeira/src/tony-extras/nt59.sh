#!/bin/bash
set -e

BUILD_DIR="$PWD/build/ntdll-unix"
REPO_ROOT="$(cd "$BUILD_DIR/../.." && pwd)"
WINE_SRC="$REPO_ROOT/wine"
WINE_BUILD="$WINE_SRC/build-macos"
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
OBJ_DIR="$BUILD_DIR/obj"
APP_LIB="$REPO_ROOT/app/Madeira/libntdll_unix.a"

# Optional Vulkan route; do not change the normal native build.
VULKAN_FLAGS=()
if [ "${MADEIRA_MOLTENVK:-0}" = 1 ]; then
    VULKAN_FLAGS=(-DMADEIRA_MOLTENVK=1)
fi

# Detect optional diagnostic fields in the SDK used for this target build.
# Keep SDK versions without this member buildable; it is not a runtime requirement.
RUSAGE_PAGE_WAIT_FLAGS=()
if printf '#include <sys/resource.h>\nvoid probe(struct rusage_info_v6 *r) { (void)r->ri_page_wait_time_mach; }\n' | \
    xcrun -sdk iphoneos clang -arch arm64 -isysroot "$SDK" \
        -miphoneos-version-min=16.0 -x c -fsyntax-only - >/dev/null 2>&1; then
    RUSAGE_PAGE_WAIT_FLAGS=(-DMADEIRA_HAVE_RUSAGE_PAGE_WAIT_TIME_MACH=1)

fi

SUCCEEDED=0
FAILED=0
FAILED_FILES=""

compile_one() {
    local src=$1
    local name=$2
    shift 2   # anything after src and name: extra flags for this file only
    echo -n "  $name... "

    if xcrun -sdk iphoneos clang \
        -arch arm64 -isysroot "$SDK" -miphoneos-version-min=16.0 \
        -O2 -fPIC -fvisibility=hidden -fno-stack-protector -fno-strict-aliasing \
        "${VULKAN_FLAGS[@]}" \
        -Wno-implicit-function-declaration -Wno-int-conversion \
        -include "$WINE_BUILD/include/config.h" \
        -include "$BUILD_DIR/shims/wine_ios_exit.h" \
        -I"$BUILD_DIR/shims" -I"$BUILD_DIR/../madsync" -DHAVE_LINUX_NTSYNC_H=1 \
        -I"$WINE_BUILD/dlls/ntdll" -I"$WINE_SRC/dlls/ntdll" -I"$WINE_SRC/dlls/ntdll/unix" \
        -I"$WINE_BUILD/include" -I"$WINE_SRC/include" \
        -D__WINESRC__ -DLTC_NO_PROTOTYPES -DLTC_SOURCE -D_NTSYSTEM_ \
        -D_ACRTIMP= -DWINBASEAPI= \
        -DBINDIR=\"/usr/local/bin\" -DLIBDIR=\"/usr/local/lib\" \
        -DDATADIR=\"/usr/local/share\" -DSYSTEMDLLPATH=\"\" \
        -DWINE_UNIX_LIB -DWINE_IOS=1 \
        "${RUSAGE_PAGE_WAIT_FLAGS[@]}" \
        -Dget_thread_context=ntdll_get_thread_context \
        -Dset_thread_context=ntdll_set_thread_context \
        "$@" \
        -c "$src" -o "$OBJ_DIR/$name.o" 2>"$OBJ_DIR/$name.err"; then
        echo "OK"
        SUCCEEDED=$((SUCCEEDED + 1))
    else
        echo "FAILED"
        FAILED=$((FAILED + 1))
        FAILED_FILES="$FAILED_FILES $name"
    fi
}


compile_one "$BUILD_DIR/virtual_ios.c" virtual
test "$FAILED" = 0 || { head -18 "$OBJ_DIR/virtual.err";exit 1; }
ar rcs "$APP_LIB" "$OBJ_DIR/virtual.o"
test "$(ar -t "$APP_LIB" | grep -xc virtual.o)" = 1
ar -p "$APP_LIB" virtual.o |cmp - "$OBJ_DIR/virtual.o"
strings "$OBJ_DIR/virtual.o" |grep MADEIRA_CHILD_NTDLL_FRESH
