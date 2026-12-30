import AppKit
import Testing
@testable import SoundControl

@Test func selectionFreezesLiveWindowAndKeepsRightEdgePaused() {
    var timeline = Timeline(now: 99_999, duration: 300)
    timeline.selection = 0.8...1
    timeline.tick(100_003)
    #expect(timeline.selectedSeconds == 99_940..<100_000)
    timeline.zoomToSelection()
    #expect(timeline.selection == nil)
    #expect(!timeline.live)
    timeline.tick(100_005)
    #expect(timeline.range.start == 99_940)
    #expect(timeline.range.end == 100_000)
    timeline.follow()
    #expect(timeline.range.end == 100_006)
}

@Test func selectionIncludesPartialSecondsAtFractionalZoom() {
    var timeline = Timeline(now: 99_999)
    timeline.zoom(to: 20.25)
    timeline.selection = 0.1...0.3
    #expect(timeline.selectedSeconds == 99_981..<99_986)
    timeline.zoomToSelection()
    #expect(timeline.range.start == 99_981)
    #expect(timeline.duration == 5)
    timeline.selection = 0.42...0.44
    timeline.zoomToSelection()
    #expect(timeline.range.start == 99_983)
    #expect(timeline.duration == 1)
    #expect(timeline.bucket(at: 1) == 0)
}

@MainActor
private func mouse(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 20), modifierFlags: [],
        timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
}

@MainActor
@Test func rightDragPreviewsBothDirectionsAndClampsRelease() throws {
    let surface = TimelineInput.Surface(frame: NSRect(x: 0, y: 0, width: 400, height: 80))
    var timeline = Timeline(now: 99_999, duration: 100)
    surface.input = TimelineInput(zoom: { _, _ in Issue.record("Unexpected zoom") },
        pan: { _ in Issue.record("Unexpected pan") }, hover: { _ in },
        preview: { timeline.selection = $0 }, commit: { timeline.zoomToSelection() })

    surface.rightMouseDown(with: try mouse(.rightMouseDown, 300))
    surface.rightMouseDragged(with: try mouse(.rightMouseDragged, 100))
    #expect(timeline.selectedSeconds == 99_925..<99_975)
    #expect(timeline.duration == 100)
    surface.rightMouseUp(with: try mouse(.rightMouseUp, -20))
    #expect(timeline.range.start == 99_900)
    #expect(timeline.range.end == 99_975)

    surface.rightMouseDown(with: try mouse(.rightMouseDown, 80))
    surface.rightMouseDragged(with: try mouse(.rightMouseDragged, 500))
    #expect(timeline.selectedSeconds == 99_915..<99_975)
    surface.rightMouseUp(with: try mouse(.rightMouseUp, 500))
    #expect(timeline.duration == 60)
    #expect(timeline.range.start == 99_915)
}

@MainActor
@Test func smallRightClicksAndCancelledDragsLeaveLiveModeAlone() throws {
    let surface = TimelineInput.Surface(frame: NSRect(x: 0, y: 0, width: 400, height: 80))
    var timeline = Timeline(now: 99_999)
    surface.input = TimelineInput(zoom: { _, _ in }, pan: { _ in }, hover: { _ in },
        preview: { timeline.selection = $0 }, commit: { Issue.record("Unexpected selection") })
    surface.rightMouseDown(with: try mouse(.rightMouseDown, 200))
    surface.rightMouseUp(with: try mouse(.rightMouseUp, 202))
    #expect(timeline.selection == nil)
    surface.rightMouseDown(with: try mouse(.rightMouseDown, 100))
    surface.rightMouseDragged(with: try mouse(.rightMouseDragged, 300))
    #expect(timeline.selectedSeconds != nil)
    let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: 0, windowNumber: 0, context: nil, characters: "\u{1B}",
        charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
    surface.keyDown(with: escape)
    surface.rightMouseUp(with: try mouse(.rightMouseUp, 300))
    #expect(timeline.selection == nil)
    timeline.tick(100_002)
    #expect(timeline.range.end == 100_003)
    #expect(timeline.live)
}
