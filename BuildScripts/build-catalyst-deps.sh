#!/bin/bash
# Builds the prebuilt static libs in libs/ (FFmpeg, opus, SDL2) for Mac Catalyst
# (arm64 + x86_64, universal) and installs them into libs/<lib>/lib/macCatalyst.
#
# Versions match the iOS/tvOS libs already in libs/ (and their headers):
#   FFmpeg  3f890fbfd9 (moonlight-mobile-deps pin, configured like FFmpeg.sh there)
#   opus    1.4
#   SDL2    2.28.5
#
# Usage: BuildScripts/build-catalyst-deps.sh [work-dir]
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${1:-$(mktemp -d -t catalyst-deps)}"
MIN=15.0          # Mac Catalyst (iOS-numbered) minimum version
ARCHS="arm64 x86_64"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
CC="$(xcrun -f clang)"
JOBS="$(sysctl -n hw.ncpu)"

FFMPEG_COMMIT=3f890fbfd9014843c51408c8f7ab3ba4aef7d354
OPUS_VERSION=1.4
SDL_TAG=release-2.28.5

mkdir -p "$WORK"
cd "$WORK"
echo "Working in $WORK"

catalyst_cflags() { # $1 arch
    echo "-target $1-apple-ios$MIN-macabi -isysroot $SDK" \
         "-isystem $SDK/System/iOSSupport/usr/include" \
         "-iframework $SDK/System/iOSSupport/System/Library/Frameworks"
}

# ---- Sources ----
if [ ! -d ffmpeg ]; then
    mkdir ffmpeg && git -C ffmpeg init -q
    git -C ffmpeg fetch -q --depth 1 https://github.com/FFmpeg/FFmpeg.git $FFMPEG_COMMIT
    git -C ffmpeg checkout -q FETCH_HEAD
fi
[ -f opus-$OPUS_VERSION.tar.gz ] || curl -fsSLO https://downloads.xiph.org/releases/opus/opus-$OPUS_VERSION.tar.gz
[ -d sdl2 ] || git clone -q --depth 1 --branch $SDL_TAG https://github.com/libsdl-org/SDL.git sdl2

# ---- FFmpeg ----
for ARCH in $ARCHS; do
    rm -rf ffmpeg-build-$ARCH && mkdir ffmpeg-build-$ARCH
    pushd ffmpeg-build-$ARCH >/dev/null
    ../ffmpeg/configure --prefix="$WORK/out/ffmpeg-$ARCH" \
        --cc="$CC" --extra-cflags="$(catalyst_cflags $ARCH)" \
        --extra-ldflags="-target $ARCH-apple-ios$MIN-macabi -isysroot $SDK" \
        --arch=$ARCH --target-os=darwin --enable-cross-compile \
        --disable-all --disable-autodetect --disable-x86asm \
        --enable-avcodec --enable-avformat --enable-muxer=flv --enable-decoder=av1
    make -j$JOBS && make install
    popd >/dev/null
done

# ---- opus ----
for ARCH in $ARCHS; do
    rm -rf opus-$ARCH && mkdir opus-$ARCH
    tar xzf opus-$OPUS_VERSION.tar.gz -C opus-$ARCH --strip-components 1
    pushd opus-$ARCH >/dev/null
    HOST=$ARCH; [ $ARCH = arm64 ] && HOST=aarch64
    ./configure --prefix="$WORK/out/opus-$ARCH" \
        --disable-shared --enable-static --with-pic --disable-extra-programs --disable-doc \
        --host=$HOST-apple-darwin \
        CC="$CC" CPP="$CC $(catalyst_cflags $ARCH) -E" \
        CFLAGS="-O3 -g $(catalyst_cflags $ARCH)" \
        LDFLAGS="-target $ARCH-apple-ios$MIN-macabi -isysroot $SDK"
    make -j$JOBS && make install
    popd >/dev/null
done

# ---- SDL2 (UIKit backend, via SDL's own Xcode project) ----
# Its "Static Library-iOS" target is the only one with SUPPORTED_PLATFORMS = iphoneos;
# opt it into Mac Catalyst.
sed -i '' 's/SUPPORTED_PLATFORMS = "iphonesimulator iphoneos";/& SUPPORTS_MACCATALYST = YES;/' \
    sdl2/Xcode/SDL/SDL.xcodeproj/project.pbxproj
xcodebuild -project sdl2/Xcode/SDL/SDL.xcodeproj -scheme "Static Library-iOS" \
    -configuration Release -destination 'generic/platform=macOS,variant=Mac Catalyst' \
    -derivedDataPath "$WORK/sdl-dd" SUPPORTS_MACCATALYST=YES ONLY_ACTIVE_ARCH=NO \
    IPHONEOS_DEPLOYMENT_TARGET=$MIN SKIP_INSTALL=NO \
    EXCLUDED_SOURCE_FILE_NAMES="*.metal" build  # shaders are prebuilt headers; avoids needing the Metal toolchain
SDL_LIB="$(find "$WORK/sdl-dd/Build/Products" -name libSDL2.a -path '*maccatalyst*' | head -1)"

# ---- Install (universal) ----
install_lib() { # $1 dest-dir, $2 lib name, rest: per-arch paths
    local dest="$1" name="$2"; shift 2
    mkdir -p "$dest"
    lipo -create "$@" -output "$dest/$name"
    lipo -info "$dest/$name"
}
for L in libavcodec libavformat libavutil; do
    install_lib "$REPO/libs/FFmpeg/lib/macCatalyst" $L.a $(for A in $ARCHS; do echo "$WORK/out/ffmpeg-$A/lib/$L.a"; done)
done
install_lib "$REPO/libs/opus/lib/macCatalyst" libopus.a $(for A in $ARCHS; do echo "$WORK/out/opus-$A/lib/libopus.a"; done)
mkdir -p "$REPO/libs/SDL2/lib/macCatalyst"
cp "$SDL_LIB" "$REPO/libs/SDL2/lib/macCatalyst/libSDL2.a"
lipo -info "$REPO/libs/SDL2/lib/macCatalyst/libSDL2.a"
echo "Done."
