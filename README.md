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

Install the Xcode Command Line Tools and run `brew install cmake meson ninja`. Then run `scripts/build-app.sh --dmg` from the project folder. The first build downloads checksum-pinned dependencies into `build/downloads` and compiles a static scrcpy client with a native disconnect animation. Subsequent builds reuse the compiled dependencies. The disk image is written to `build/`. Use `scripts/build-app.sh --install` to build, install and launch locally.

## Mirror your phone

1. On Android, turn on **USB debugging** in **Developer options**.
2. Connect your phone with a USB data cable. Unlock it and tap **Allow** when prompted.
3. Click **▶** in the Mac menu bar, then click your phone’s name. Click it again to stop.

Each phone has its own row, so you can mirror several at once. Enable **Auto-Stream on Connect** under a phone to start mirroring with your current settings whenever it connects or the app opens with it connected. Stopping manually keeps the stream off until the next connection or app launch.

## Adjust the stream

- **Quality** limits the longest side to 1024 px on Low or 1600 px on Medium. Native keeps the phone’s full resolution.
- **Frame Rate** offers 30 or 60 fps. A Mac display that supports 120 Hz also unlocks 120 fps.
- **Phone Audio** plays the phone’s sound through your Mac.

Changing stream settings restarts active mirrors. Under **Options**, you can keep the phone awake, keep the mirror on top or launch the app at login.

**Missing menu icon?** The icon hides when no phone is connected. Reopen the app from Spotlight to access the menu, then enable **Options → Show Icon When No Phone Is Connected** to keep it visible.
