#!/bin/bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d -t sticker-vendor)
trap 'rm -rf "$work"' EXIT
cd "$work"

curl -fLsS https://codeload.github.com/webmproject/libvpx/tar.gz/refs/tags/v1.17.0 -o libvpx.tar.gz
curl -fLsS https://github.com/openssl/openssl/releases/download/openssl-3.5.10/openssl-3.5.10.tar.gz -o openssl-3.5.10.tar.gz
shasum -a 256 -c <<'CHECKSUMS'
1020f184046187baa2985dbde38e0691f49c44088bca7a1842b0236c6081dc0a  libvpx.tar.gz
809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03  openssl-3.5.10.tar.gz
CHECKSUMS
tar xzf libvpx.tar.gz
tar xzf openssl-3.5.10.tar.gz

# libvpx's arm64 Darwin target selects the device SDK even for an arm64 simulator.
mv libvpx-1.17.0 src-iphoneos
cp -R src-iphoneos src-iphonesimulator
sed -i '' -e 's/miphoneos-version-min/mios-simulator-version-min/g' \
    -e 's/iphoneos/iphonesimulator/g' -e 's/IOS_VERSION_MIN="7.0"/IOS_VERSION_MIN="16.0"/g' \
    src-iphonesimulator/build/make/configure.sh

for sdk in iphoneos iphonesimulator; do
    echo "Building libvpx and OpenSSL for $sdk"
    if [[ "$sdk" == iphoneos ]]; then
        cflags=-miphoneos-version-min=16.0
        target=ios64-xcrun
        minVersion=-miphoneos-version-min=16.0
    else
        cflags="-target arm64-apple-ios16.0-simulator"
        target=iossimulator-arm64-xcrun
        minVersion=-mios-simulator-version-min=16.0
    fi
    mkdir "$work/vpx-$sdk" "$work/ssl-$sdk"
    cd "$work/vpx-$sdk"
    "$work/src-$sdk/configure" --target=arm64-darwin-gcc --extra-cflags="$cflags" \
        --disable-examples --disable-tools --disable-docs --disable-unit-tests \
        --disable-webm-io --disable-libyuv --disable-vp8-encoder --disable-vp9-encoder \
        --disable-shared --enable-static --size-limit=512x512
    make -s -j6
    make -s install DIST_DIR="$PWD/install"

    cd "$work/ssl-$sdk"
    ../openssl-3.5.10/Configure "$target" no-shared no-tests no-apps no-module no-dso \
        no-pinshared --prefix=/usr/local/ssl "$minVersion"
    make -s -j6 build_libs
    xcrun libtool -static -no_warning_for_no_symbols -o libOpenSSL.a libssl.a libcrypto.a
done

cd "$work"
xcodebuild -create-xcframework \
    -library "$work/vpx-iphoneos/install/lib/libvpx.a" -headers "$work/vpx-iphoneos/install/include" \
    -library "$work/vpx-iphonesimulator/install/lib/libvpx.a" -headers "$work/vpx-iphonesimulator/install/include" \
    -output "$work/libvpx.xcframework"
xcodebuild -create-xcframework \
    -library "$work/ssl-iphoneos/libOpenSSL.a" -library "$work/ssl-iphonesimulator/libOpenSSL.a" \
    -output "$work/OpenSSL.xcframework"
for name in libvpx OpenSSL; do
    rsync -a --delete "$name.xcframework/" "$root/Vendor/$name.xcframework/"
done
