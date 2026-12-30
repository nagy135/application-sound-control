import Foundation
import Observation

/// Shared by the mixer and menu bar so reopening History resumes the same view.
@MainActor @Observable
final class HistorySession {
    private(set) var isPresented = false
    var focusedApp: String?
    var includeMuted = true
    var timeline = Timeline(now: Int(Date.now.timeIntervalSince1970))

    func show(now: Int = Int(Date.now.timeIntervalSince1970)) {
        timeline.tick(now)
        isPresented = true
    }

    // Only an explicit request from an app row should reposition the graph.
    func show(for id: String, lastSound: Double?, now: Int = Int(Date.now.timeIntervalSince1970)) {
        show(now: now)
        focusedApp = id
        if let lastSound, Int(lastSound) < now - timeline.duration {
            timeline.move(to: lastSound + timeline.span / 2)
        } else {
            timeline.follow()
        }
    }

    func close() {
        timeline.selection = nil
        isPresented = false
    }
}
