#!/bin/bash
set -euo pipefail
test -f app/Madeira/StoreArt.swift
stage=$(mktemp -d "$PWD/tony-build.XXXXXX")
unzip -q "${1:?provide matching Tony IPA}" -d "$stage"
bundle="$stage/Payload/Madeira.app"
test "$(plutil -extract CFBundleIdentifier raw "$bundle/Info.plist")" = com.tonytan.Madeira0331
test "$(plutil -extract CFBundleVersion raw "$bundle/Info.plist")" = 331.84
for item in aarch64-windows arm64ec-windows i386-windows x86_64-vcruntime x86_64-opengl prefix-template.tar.gz gl vulkan opencl openal d3d12 fonts-arial fonts-zh fonts-core fonts-ja soundfont nls legal licenses compat webwindow cacert.pem; do
    cp -R "$bundle/$item" app/Madeira/
done
xcodebuild -project app/Madeira.xcodeproj -scheme Madeira -configuration Debug -sdk iphoneos -derivedDataPath build/xcode-ios16 IPHONEOS_DEPLOYMENT_TARGET=16.0 ENABLE_DEBUG_DYLIB=NO CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO MADEIRA_BUNDLE_IDENTIFIER=com.tonytan.Madeira0331 CURRENT_PROJECT_VERSION=331.84 build
app=build/xcode-ios16/Build/Products/Debug-iphoneos/Madeira.app
cp -R "$bundle/WinPadNotices" "$app/"
ldid -Sapp/Madeira/Madeira-IOS16-TrollStore.entitlements "$app/Madeira"
mkdir "$stage/out" "$stage/out/Payload"
cp -R "$app" "$stage/out/Payload/"
(cd "$stage/out" && COPYFILE_DISABLE=1 zip -qry -5 ../Madeira-Wine12-rc3-r84.ipa Payload -x '*/.DS_Store' '*/._*')
echo "$stage/Madeira-Wine12-rc3-r84.ipa"
