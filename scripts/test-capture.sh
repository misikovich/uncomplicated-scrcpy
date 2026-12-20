#!/usr/bin/env bash
# Requires a built app and FFmpeg.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PWD/build/downloads/local/bin:$PATH"
export PKG_CONFIG_LIBDIR="$PWD/build/downloads/scrcpy-5.1/app/deps/work/install/macos-native-static/lib/pkgconfig"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
clang -fobjc-arc -O2 Capture/SmokeTest.m -o "$tmp/test" \
    $(pkg-config --static --libs --cflags sdl3 libavutil) -framework CoreImage
swiftc Sources/UncomplicatedScrcpy/CaptureNotifications.swift Capture/TestEvents.swift -o "$tmp/events"
cd "$tmp"
for rate in 30 60 120; do
    mkdir "$rate – test"
    (
        cd "$rate – test"
        if [[ "$rate" != 30 ]]; then export TEST_NV12=1; fi
        if [[ "$rate" == 120 ]]; then
            ../test --max-fps="$rate" --no-audio
        else
            ../test --max-fps="$rate"
        fi 2>capture.log
        ../events <capture.log
        audio=$(ffprobe -v error -select_streams a -show_entries stream=codec_name,sample_rate,channels -of csv=p=0 ./*.mp4)
        if [[ "$rate" == 120 ]]; then
            [[ -z "$audio" ]]
        else
            [[ "$audio" == "aac,48000,2" ]]
            ffmpeg -hide_banner -i ./*.mp4 -vn -af volumedetect -f null - 2>volume.log
            grep 'mean_volume:' volume.log
            awk '/mean_volume:/ { found = ($(NF-1) + 0 > -20) } END { exit !found }' volume.log
        fi
        fps=$((rate > 60 ? 60 : rate))
        video=$(ffprobe -v error -select_streams v -show_entries stream=codec_name,width,height,r_frame_rate -of csv=p=0 ./*.mp4)
        still=$(ffprobe -v error -show_entries stream=codec_name,width,height -of csv=p=0 ./*.png)
        echo "$rate fps → $video / $audio / $still"
        [[ "$video" == "hevc,720,1280,$fps/1" && "$still" == "png,720,1280" ]]
    )
done
