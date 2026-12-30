# Application Sound Control

A native SwiftUI mixer for macOS 26 or later. See the peak level of each playing app and silence one or more apps without changing the Mac’s output volume or default device.

## Using the mixer

- Check **Mute** next to any number of apps. Search by name or filter to **Playing** or **Muted**.
- Turn on **Mute All** to cover current and future Core Audio playback. Uncheck any apps you want to hear. Switching **Mute All** off restores your previous individual mutes.
- Use **Clear All Mutes** to start over. Closing the window keeps the selection active. Open the mixer from the menu bar or quit to release all mutes. Selections last for the current session.
- The meters show the peak signal before muting, in dBFS. A dash means no measurable signal above −60 dBFS. An app with an open but silent output stream can appear under **Playing**.

## Privacy and limitations

Allow system audio recording when macOS asks. You can review the permission in **System Settings → Privacy & Security → Screen & System Audio Recording**. If levels stay blank during playback, check that access and relaunch the app.

Core Audio process taps supply the levels and mute selected output. The app reduces audio buffers to peak amplitudes in memory. It never writes audio to disk or transmits it. There is no microphone input, driver, or network service.

The list includes running desktop apps, additional audio clients, and background services when they play. Known browser and Electron helpers are grouped with their app. A separate service can appear under its own name. Newly created helpers may take a refresh to match. Protected content, hardware alerts, and audio paths outside Core Audio process taps may be unavailable.

## Build

Use Xcode with the macOS 26 SDK or newer and Swift 6.2 or newer.

```sh
swift test
./Scripts/build.sh
open "dist/Application Sound Control.app"
```

To install, quit any running copy and drag the built app to Applications. The build script generates the icon and signs the bundle locally. Set `SIGN_IDENTITY` to use a code signing identity instead of the default ad hoc signature. macOS may ask for audio access again after an ad hoc rebuild.
