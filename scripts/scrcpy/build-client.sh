#!/usr/bin/env bash
# Sourced in a subshell by bundle-tools.sh, which provides fetch and cache.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for tool in meson ninja cmake; do
    command -v "$tool" >/dev/null || { echo "Missing $tool. Run brew install meson ninja cmake"; exit 1; }
done

fetch scrcpy-5.1.tar.gz af919613f5676cd5310e5b0a4a9bbf58f8f34dd35ff34f00d3ba5f2d93958763 \
    https://codeload.github.com/Genymobile/scrcpy/tar.gz/refs/tags/v5.1
fetch libusb.tar.bz2 fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf \
    https://github.com/libusb/libusb/releases/download/v1.0.30/libusb-1.0.30.tar.bz2

if ! command -v pkg-config >/dev/null; then
    fetch pkgconf-2.3.0.tar.xz 3a9080ac51d03615e7c1910a0a2a8df08424892b5f13b0628a204d3fcce0ea8b \
        https://distfiles.ariadne.space/pkgconf/pkgconf-2.3.0.tar.xz
    export PATH="$cache/local/bin:$PATH"
    if [[ ! -x "$cache/local/bin/pkg-config" ]]; then
        tar xf "$cache/pkgconf-2.3.0.tar.xz" -C "$cache"
        (cd "$cache/pkgconf-2.3.0" && ./configure --prefix="$cache/local" --disable-shared && make -j4 install)
        ln -sf pkgconf "$cache/local/bin/pkg-config"
    fi
fi

cd "$cache"
tar xf scrcpy-5.1.tar.gz
cd scrcpy-5.1
patch -p1 < "$here/client.patch"
cp "$here/Disconnect.m" app/src/

# Use the same pinned static dependencies as upstream's macOS build.
prefix="$PWD/app/deps/work/install/macos-native-static"
if [[ ! -f "$prefix/.complete" ]]; then
    sed -i '' 's/wget "\$url" -O "\$file"/curl -fsSL --retry 3 "$url" --remove-on-error -o "$file"/' app/deps/_init
    for dep in sdl dav1d ffmpeg; do
        "app/deps/$dep.sh" macos native static
    done
    # The release tarball includes configure, avoiding an autotools dependency.
    tar xf ../libusb.tar.bz2
    (cd libusb-1.0.30 && ./configure --disable-shared --prefix="$prefix" && make -j4 install)
    touch "$prefix/.complete"
fi
export PKG_CONFIG_PATH="" PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig"
meson setup out --buildtype=release -Dcompile_server=false -Dportable=true -Dstatic=true
ninja -C out
