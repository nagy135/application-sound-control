import Testing
@testable import SoundControl

@MainActor @Test func reopeningHistoryKeepsPausedViewAndFilters() {
    let history = HistorySession()
    history.show(now: 200_000)
    history.focusedApp = "player"
    history.includeMuted = false
    history.timeline.zoom(to: 60)
    history.timeline.pan(fraction: -2)
    let paused = history.timeline.range
    history.timeline.selection = 0.1...0.6

    history.close()
    #expect(!history.isPresented)
    history.show(now: 201_000)
    #expect(history.isPresented)
    #expect(history.focusedApp == "player")
    #expect(!history.includeMuted)
    #expect(history.timeline.selection == nil)
    #expect(history.timeline.range == paused)
}

@MainActor @Test func liveHistoryCatchesUpAndOnlyRowRequestsJumpToLastSound() {
    let history = HistorySession()
    history.show(now: 200_000)
    history.timeline.zoom(to: 30)
    history.close()
    history.show(now: 201_000)
    #expect(history.timeline.live)
    #expect(history.timeline.range.end == 201_001)
    #expect(history.timeline.duration == 30)

    history.close()
    history.show(for: "player", lastSound: 200_000, now: 201_001)
    #expect(history.focusedApp == "player")
    #expect(history.timeline.range.start == 199_985)
    history.close()
    history.show(for: "browser", lastSound: nil, now: 201_002)
    #expect(history.focusedApp == "browser")
    #expect(history.timeline.live)
    #expect(history.timeline.duration == 30)
}
