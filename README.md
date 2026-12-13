<div align="center">
  <img src="assets/icon.svg" width="80" alt="">
  <h1>Uncomplicated Scrcpy</h1>
  <p>Mirror and control your Android phone from the macOS menu bar.</p>
  <p><strong>macOS 26+</strong> · Apple silicon · Powered by <a href="https://github.com/Genymobile/scrcpy">scrcpy</a></p>
  <img src="assets/menu-ready.png" width="48%" alt="Light mode menu with a Pixel 9 ready to share over USB at Medium quality and 60 fps">
  <img src="assets/menu-streaming.png" width="48%" alt="Dark mode menu with a Pixel 9 streaming at Native quality and 60 fps">
</div>

## Install

With [Homebrew](https://brew.sh) and the Xcode Command Line Tools installed, run these commands from the project folder.

```sh
brew install scrcpy android-platform-tools
scripts/build-app.sh --install
```

The script builds the app, copies it to Applications and launches it.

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
