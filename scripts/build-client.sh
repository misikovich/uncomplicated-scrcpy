#!/usr/bin/env bash
# Build the pinned client with access to its Cocoa window and decoded frames.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$1"
src="$PWD/scrcpy-5.1"
if [[ ! -f "$src/.patched" ]] || [[ "$root/Capture/screen.patch" -nt "$src/.patched" ]]; then
    tar xf scrcpy-5.1.tar.gz
    patch -d "$src" -p1 < "$root/Capture/screen.patch"
    # Use the system downloader in upstream's checksum-verifying dependency scripts.
    sed -i '' 's/wget "\$url" -O "\$file"/curl -fLsS "$url" -o "$file"/' "$src/app/deps/_init"
    touch "$src/.patched"
fi
cd "$src"
deps="$src/app/deps/work/install/macos-native-static"
for component in sdl dav1d ffmpeg; do
    if [[ ! -f "$deps/.$component" ]]; then
        app/deps/"$component".sh macos native static
        touch "$deps/.$component"
    fi
done
cp "$root/Capture/Capture.m" app/
unset PKG_CONFIG_PATH
export PKG_CONFIG_LIBDIR="$deps/lib/pkgconfig:$(brew --prefix libusb)/lib/pkgconfig"
meson setup --reconfigure out --buildtype=release -Dcompile_server=false -Dportable=true -Dstatic=true \
    "-Dc_args=-I$deps/include -I$(brew --prefix libusb)/include" "-Dobjc_args=-fobjc-arc -I$deps/include" "-Dc_link_args=-L$deps/lib"
ninja -C out app/scrcpy
cp out/app/scrcpy "$2"
