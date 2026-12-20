#!/usr/bin/env bash
# Build the pinned scrcpy client with titlebar capture controls and the disconnect animation.
# bundle-tools.sh downloads the sources into the cache first.
#   scripts/build-client.sh <cache> <output binary>
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cache="$(cd "$1" && pwd)"
cd "$cache"
src="$cache/scrcpy-5.1"
patches=("$root/scripts/scrcpy/client.patch" "$root/Capture/screen.patch")

# Re-extract when a patch or this script changes, so patches apply to pristine sources.
stale=false
[[ -f "$src/.patched" ]] || stale=true
for f in "${patches[@]}" "$0"; do [[ "$f" -nt "$src/.patched" ]] && stale=true; done
if $stale; then
    tar xf scrcpy-5.1.tar.gz
    for p in "${patches[@]}"; do patch -d "$src" -p1 --forward < "$p"; done
    # Use the system downloader in upstream's checksum-verifying dependency scripts.
    sed -i '' 's/wget "\$url" -O "\$file"/curl -fLsS --retry 3 "$url" -o "$file"/' "$src/app/deps/_init"
    touch "$src/.patched"
fi
cd "$src"

# Use the same pinned static dependencies as upstream's macOS build.
deps="$src/app/deps/work/install/macos-native-static"
for component in sdl dav1d ffmpeg; do
    if [[ ! -f "$deps/.$component" ]]; then
        app/deps/"$component".sh macos native static
        touch "$deps/.$component"
    fi
done
# The libusb release tarball includes configure, avoiding an autotools dependency.
if [[ ! -f "$deps/.libusb" ]]; then
    tar xf "$cache/libusb.tar.bz2" -C "$cache"
    (cd "$cache/libusb-1.0.30" && ./configure --disable-shared --prefix="$deps" && make -j4 install)
    touch "$deps/.libusb"
fi

cp "$root/scripts/scrcpy/Disconnect.m" app/src/
cp "$root/Capture/Capture.m" app/
unset PKG_CONFIG_PATH
export PKG_CONFIG_LIBDIR="$deps/lib/pkgconfig"
meson setup --reconfigure out --buildtype=release -Dcompile_server=false -Dportable=true -Dstatic=true \
    "-Dc_args=-I$deps/include" "-Dobjc_args=-fobjc-arc -I$deps/include" "-Dc_link_args=-L$deps/lib"
ninja -C out app/scrcpy
cp out/app/scrcpy "$2"
