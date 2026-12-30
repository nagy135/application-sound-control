# Application Sound Control

A native SwiftUI mixer for macOS 26 or later. See the peak level of each playing app and silence one or more apps without changing the Mac’s output volume or default device.

## Using the mixer

- Check **Mute** next to any number of apps. Search by name or filter to **Playing** or **Muted**.
- Turn on **Mute All** to cover current and future Core Audio playback. Uncheck any apps you want to hear. Switching **Mute All** off restores your previous individual mutes.
- Use **Clear All Mutes** to start over. Closing the window keeps the selection active. Open the mixer from the menu bar or quit to release all mutes. Selections last for the current session.
- The meters show the peak signal before muting, in dBFS. A dash means no measurable signal above −60 dBFS. Apps producing a measurable signal appear first. The most recently started app leads, and simultaneous streams keep their relative order. A two-second pause is allowed before moving an app into the recently active group. The remaining apps are sorted by last sound, then by name.

## Sound history

Click **History** (⇧⌘H) to open the graph inside the mixer, or click the chart icon next to an app to focus on its latest activity. Click **×** or press **Esc** to return to the mixer. Reopening **History** restores the selected app, zoom, live or paused view, and **Include muted** setting for the current session.

The menu bar’s **Sound History** opens the same panel, even if the mixer window is closed. **Open Application Sound Control** takes you straight to the mixer. History keeps collecting while the app runs. Quit to stop collection.

- Drag the divider below the graph up to see more applications or down to enlarge the graph. History remembers the split when you resize or reopen the window.
- Hold the **right mouse button** and drag across the graph in either direction. Release to fill the graph with the highlighted time range, down to a single second. Press **Esc** during the drag to cancel.
- Scroll or pinch over a peak to zoom around its timestamp. Double-click to zoom in, or Option-double-click to zoom out. Drag or scroll horizontally to pan. **Live** returns to the present.
- The slider, magnifying glasses, time menu, and keyboard shortcuts (⌘= and ⌘−) zoom from 1 second to 24 hours. These controls keep the newest samples in view while live and center the displayed interval while paused.
- Hover over the graph to read each app’s peak and the time it occurred. Click an app in the legend to isolate its line. Click it again to return to the combined graph.
- Each point represents the highest measured signal in the indicated time interval. Intervals align to the clock so completed peaks stay stable as the live view advances. Gaps indicate no recorded activity. Uncheck **Include muted** to exclude signals muted by this mixer. Levels are measured before the Mac’s system volume control.
- The app stores one-second peaks, timestamps, app names and identifiers, and mute state locally in `~/Library/Application Support/Application Sound Control/Levels.sqlite`. It keeps a rolling day across launches and prunes old entries while running. The trash button clears all saved history after confirmation.

## Privacy and limitations

Allow system audio recording when macOS asks. You can review the permission in **System Settings → Privacy & Security → Screen & System Audio Recording**. If levels stay blank during playback, check that access and relaunch the app.

Core Audio process taps supply the levels and mute selected output. The app reduces audio buffers to peak amplitudes in memory. It never writes audio to disk or transmits it. There is no microphone input, driver, or network service.

The list includes running desktop apps, additional audio clients, and background services when they play. Known browser and Electron helpers are grouped with their app. A separate service can appear under its own name. Core Audio notifications trigger a scan when streams start or stop. Very short sounds can finish before a tap attaches, and newly created helpers may take a refresh to match. Protected content, hardware alerts, and audio paths outside Core Audio process taps may be unavailable.

## Build

Use Xcode with the macOS 26 SDK or newer and Swift 6.2 or newer.

```sh
swift test
./Scripts/build.sh
open "dist/Application Sound Control.app"
```

To install, quit any running copy and drag the built app to Applications. The build script generates the icon and signs the bundle locally. Set `SIGN_IDENTITY` to use a code signing identity instead of the default ad hoc signature. macOS may ask for audio access again after an ad hoc rebuild.
