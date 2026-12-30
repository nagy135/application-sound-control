import SwiftUI

@main
struct SoundControl: App {
    @State private var mixer = Mixer()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Application Sound Control", id: "mixer") {
            MixerView(mixer: mixer)
                .onAppear { mixer.visible = true }
                .onDisappear { mixer.visible = false }
        }
        .defaultSize(width: 640, height: 600)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            CommandMenu("Audio") {
                Button(mixer.selection.all ? "Turn Off Mute All" : "Mute All") { mixer.toggleAll() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                    .disabled(mixer.busy)
                Button("Clear All Mutes") { mixer.clear() }.disabled(mixer.busy)
            }
        }

        MenuBarExtra {
            Button("Open Application Sound Control") {
                openWindow(id: "mixer")
                NSApp.activate(ignoringOtherApps: true)
            }
            Divider()
            Toggle("Mute All", isOn: Binding(get: { mixer.selection.all }, set: { _ in mixer.toggleAll() }))
                .disabled(mixer.busy)
            if mixer.selection.all && !mixer.selection.exceptions.isEmpty {
                Text("\(mixer.selection.exceptions.count) allowed")
            }
            Button("Clear All Mutes") { mixer.clear() }.disabled(mixer.busy)
            Divider()
            Button("Quit Application Sound Control") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(systemName: mixer.selection.all ? "speaker.slash.fill" : "slider.horizontal.3")
                .accessibilityLabel("Application Sound Control")
                .task {
                    while !Task.isCancelled {
                        mixer.refresh()
                        try? await Task.sleep(for: .milliseconds(mixer.visible || mixer.selection != MuteSelection() ? 650 : 3000))
                    }
                }
        }
    }
}
