<img src="assets/icon.svg" width="64" height="64" alt="">

# uncomplicated-scrcpy

A tiny macOS menu bar app that mirrors your Android phone's screen with
[scrcpy](https://github.com/Genymobile/scrcpy). It runs in the background, and the
moment a phone with USB debugging is plugged in, a ▶ play icon appears in the menu bar (a red ■ while streaming).

**The menu** follows the macOS 27 audio menu's Liquid Glass style:

- **Phone row.** Click the phone to start sharing. While streaming, its ▶ badge becomes a red ■ stop button; click it again to stop.
- **Quality slider: Low / Medium / Native.** Sets resolution and bit rate together:

  | Stop | Longest side | Bit rate |
  | --- | --- | --- |
  | Low | 1024 px | 4 Mbps |
  | Medium | 1600 px | 8 Mbps |
  | Native | phone's own | 16 Mbps |

  At 120 fps the bit rate is raised by 50%.
- **Frame Rate slider: 30 / 60 fps.** 120 fps appears only when a connected Mac display runs at 120 Hz (ProMotion).
- **Phone Audio** on or off. **Options** has Keep Phone Awake, Window Always on Top,
  Launch at Login and Show Icon When No Phone Is Connected.

Changing a setting while sharing restarts the mirror so the change applies right away.
Each phone gets its own row, so several can be mirrored at once. When no phone is
connected the icon hides; open the app again from Spotlight to see the menu anyway.

## Requirements

- macOS 26+ on Apple Silicon (for Liquid Glass)
- `brew install scrcpy android-platform-tools`
- On the phone: Developer options → **USB debugging** on, then accept the
  "Allow USB debugging?" prompt the first time you connect.

## Build & install

```sh
scripts/build-app.sh            # → build/Uncomplicated Scrcpy.app
scripts/build-app.sh --install  # also copies to /Applications and launches it
```

Only the Xcode Command Line Tools are needed (no Xcode project). The script builds an
arm64 binary with SwiftPM, assembles the `.app` bundle, renders the icon from
`assets/icon.svg`, and ad-hoc signs it. Enable **Launch at Login** from the menu.

Mirror windows get their own icon too: the script renders `assets/session-icon.svg`
and `assets/session-disconnected.svg` into the bundle, and the app points scrcpy at
them through `SCRCPY_ICON_DIR`, so each session shows it in the window and the Dock.

## How it works

| File | Role |
| --- | --- |
| `DeviceMonitor.swift` | Keeps `adb track-devices -l` running. adb pushes a new device list on every plug/unplug, so there is no polling. It then asks each phone for its name and screen size. |
| `SessionManager.swift` | Runs one `scrcpy --serial=…` process per phone, restarts it when settings change, and shows an alert if it fails right after launch. |
| `AppDelegate.swift` | Status item and menu. The menu is rebuilt each time it opens. |
| `GlassStepSlider.swift` | The capsule slider. Its handle is an `NSGlassEffectView`: a white pill at rest, clear glass while dragging, springing to the nearest stop on release. |
| `Settings.swift` | Preferences stored in UserDefaults and their mapping to scrcpy flags. |
| `Tools.swift` | Finds `adb` and `scrcpy` in Homebrew paths, because GUI apps don't inherit your shell `PATH`. |

## Troubleshooting

- **Phone says "USB debugging connected" but nothing appears.** Check whether macOS sees
  the phone at all: `system_profiler SPUSBHostDataType`. If it isn't listed, the cable
  or port only carries power. Try a known data cable, a different port, or no hub.
- **Phone listed as "unauthorized".** Unlock the phone and accept the RSA prompt. If no
  prompt appears, use Developer options → *Revoke USB debugging authorizations*, then replug.
