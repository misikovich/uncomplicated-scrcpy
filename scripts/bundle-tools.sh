#!/usr/bin/env bash
# Install the portable Apple silicon release and its notices before signing the app.
set -euo pipefail
contents="$1/Contents"
cache="$2"
mkdir -p "$cache" "$contents/Helpers" "$contents/Resources/Licenses"
licenses="$contents/Resources/Licenses"

fetch() {
  local file="$cache/$1" digest="$2" url="$3"
  if [[ ! -f "$file" ]]; then
    curl --fail --location --silent --show-error --retry 3 "$url" -o "$file.part"
    mv "$file.part" "$file"
  fi
  if ! printf '%s  %s\n' "$digest" "$file" | shasum -a 256 -c -; then
    rm -f "$file"
    exit 1
  fi
}

release=scrcpy-macos-aarch64-v5.1
fetch "$release.tar.gz" 7b7a3323ab4936bcfee60b4312c58406a8367339f528f5d3a0b871798a8eaa26 \
  "https://github.com/Genymobile/scrcpy/releases/download/v5.1/$release.tar.gz"
tar -xzf "$cache/$release.tar.gz" -C "$cache"
cp "$cache/$release/adb" "$contents/Helpers/"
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
bash scripts/build-client.sh "$cache" "$contents/Helpers/scrcpy"
cp "$cache"/scrcpy-5.1/app/deps/work/sources/dav1d-*/COPYING "$licenses/dav1d.txt"
cp "$cache/$release/scrcpy-server" "$contents/Resources/"
cp "$cache/$release/LICENSE" "$licenses/scrcpy.txt"

# The scrcpy archive includes Google's adb binary without its NOTICE file.
fetch platform-tools_r37.0.4-darwin.zip afc79bd65189cd57bbd55ee86cecbf5ceac7df986eb44c089fe20b2797112045 \
  https://dl.google.com/android/repository/platform-tools_r37.0.4-darwin.zip
unzip -p "$cache/platform-tools_r37.0.4-darwin.zip" platform-tools/adb | cmp - "$contents/Helpers/adb"
unzip -p "$cache/platform-tools_r37.0.4-darwin.zip" platform-tools/NOTICE.txt > "$licenses/Android-Platform-Tools.txt"
fetch SDL-3.4.22.txt 1c040b8271b37e5076359f8fd54240e371114112924d2df81ef87c7d6a1dfdfd \
  https://raw.githubusercontent.com/libsdl-org/SDL/release-3.4.22/LICENSE.txt
fetch LGPL-2.1.txt 5df07007198989c622f5d41de8d703e7bef3d0e79d62e24332ee739a452af62a \
  https://raw.githubusercontent.com/libusb/libusb/v1.0.30/COPYING
cp "$cache/"{SDL-3.4.22,LGPL-2.1}.txt "$licenses/"
cat > "$licenses/Components.txt" <<'NOTICES'
scrcpy 5.1 and scrcpy-server (Apache 2.0)
https://github.com/Genymobile/scrcpy/tree/v5.1
The client is modified with native macOS capture controls and a disconnect
animation. It includes dav1d 1.5.5, SDL 3.4.22 (zlib), FFmpeg libraries
(https://ffmpeg.org) and libusb 1.0.30 (https://libusb.info).
See LGPL-2.1.txt for FFmpeg and libusb.
ADB 37.0.4 is from Android Platform Tools. See Android-Platform-Tools.txt.
NOTICES

codesign --verify --strict "$contents/Helpers/adb"
codesign --force --sign - --timestamp=none "$contents/Helpers/scrcpy"
