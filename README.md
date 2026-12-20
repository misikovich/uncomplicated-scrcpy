<div align="center">
  <img src="assets/icon.svg" width="80" alt="">
  <h1>Uncomplicated Scrcpy</h1>
  <p>Mirror and control your Android phone from the macOS menu bar.</p>
  <p><strong>macOS 26+</strong> · Apple silicon · Powered by <a href="https://github.com/Genymobile/scrcpy">scrcpy</a></p>
  <img src="assets/menu-ready.png" width="48%" alt="Light mode menu with a Pixel 9 ready to share over USB at Medium quality and 60 fps">
  <img src="assets/menu-streaming.png" width="48%" alt="Dark mode menu with a Pixel 9 streaming at Native quality and 60 fps">
</div>

## Install

1. [Download the latest DMG](https://github.com/misikovich/uncomplicated-scrcpy/releases/latest), open it and drag **Uncomplicated Scrcpy** into **Applications**.
2. Eject the disk image and open the app from Applications.
3. If macOS blocks the first launch because it cannot verify the developer, check that you trust the download. Then go to **System Settings → Privacy & Security → Open Anyway** and confirm. See [Apple’s guide](https://support.apple.com/en-us/102445).

The app includes scrcpy, its matching Android server and ADB. No Homebrew or developer tools are needed to run it. This build is ad-hoc signed and has not been notarized.

## Build from source

Install the Xcode Command Line Tools and run `brew install cmake meson ninja`. Then run `scripts/build-app.sh --dmg` from the project folder. The first build downloads checksum-pinned dependencies and license notices into `build/downloads` and compiles a static scrcpy client with native titlebar capture controls and a disconnect animation. Subsequent builds reuse the compiled dependencies. The disk image is written to `build/`. Use `scripts/build-app.sh --install` to build, install and launch locally.

## Mirror your phone

1. On Android, turn on **USB debugging** in **Developer options**.
2. Connect your phone with a USB data cable. Unlock it and tap **Allow** when prompted.
3. Click **▶** in the Mac menu bar, then click your phone’s name. Click it again to stop.

Each phone has its own row, so you can mirror several at once. Enable **Auto-Stream on Connect** under a phone to start mirroring with your current settings whenever it connects or the app opens with it connected. Stopping manually keeps the stream off until the next connection or app launch.

## Capture the stream

Click the camera in the mirror titlebar for a PNG, or click the record circle to start an HEVC MP4. Click the red stop button to finish. Both use the stream resolution regardless of window size. Recordings use 30 fps for a 30 fps stream and 60 fps for 60 or 120 fps streams. The encoder adjusts the target bitrate to the resolution and frame rate, up to an average target of 8 Mbps for video. File size varies with motion and detail. A resolution change (such as rotating the phone) finishes the current file.

Choose **Options → Save Captures To…** to change the folder for future captures. The default is **Movies/Uncomplicated Scrcpy**. Allow notifications when prompted on your first capture. Click a save notification to reveal that file in Finder. The titlebar controls require the bundled client built by `scripts/build-app.sh`.

## Adjust the stream

- **Quality** limits the longest side to 1024 px on Low or 1600 px on Medium. Native keeps the phone’s full resolution.
- **Frame Rate** offers 30 or 60 fps. A Mac display that supports 120 Hz also unlocks 120 fps.
- **Phone Audio** plays the phone’s sound through your Mac and includes it in recordings as stereo AAC. Turn it off for video-only recordings.

Changing stream settings restarts active mirrors. Under **Options**, you can keep the phone awake, keep the mirror on top or launch the app at login.

**Missing menu icon?** The icon hides when no phone is connected. Reopen the app from Spotlight to access the menu, then enable **Options → Show Icon When No Phone Is Connected** to keep it visible.
