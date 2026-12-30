import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let mixer = Mixer()

    func applicationDidFinishLaunching(_ notification: Notification) {
        mixer.start()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await mixer.flush()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct SoundControl: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private var mixer: Mixer { delegate.mixer }
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Application Sound Control", id: "mixer") {
            MixerView(mixer: mixer)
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

        Window("Sound History", id: "history") {
            HistoryView(mixer: mixer)
        }
        .defaultSize(width: 940, height: 820)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            Button("Sound History") {
                mixer.focusedApp = nil
                openWindow(id: "history")
                NSApp.activate(ignoringOtherApps: true)
            }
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
        }
    }
}
