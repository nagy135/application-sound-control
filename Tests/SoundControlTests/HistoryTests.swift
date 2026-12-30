import Foundation
import Testing
@testable import SoundControl

private let a = Source(id: "a", name: "Player", iconPath: nil)
private let b = Source(id: "b", name: "Browser", iconPath: nil)
private let c = Source(id: "c", name: "Call", iconPath: nil)

@Test func stableWhilePlayingThenMostRecentFirst() {
    var activity = Activity()
    let sources = [a, b, c]
    activity.update(["a"], at: 1)
    activity.update(["a", "b"], at: 2)
    for i in 0..<20 {
        activity.update([i.isMultiple(of: 2) ? "a" : "b"], at: 2.1 + Double(i) * 0.3)
        #expect(activity.sorted(sources).map(\.id) == ["b", "a", "c"])
    }
    activity.update(["a"], at: 9)
    activity.update(["a"], at: 10)
    #expect(activity.sorted(sources).map(\.id) == ["a", "b", "c"])
    activity.update(["c"], at: 11)
    activity.update([], at: 14)
    #expect(activity.started.isEmpty)
    #expect(activity.sorted(sources).map(\.id) == ["c", "a", "b"])
    activity.update(["a"], at: 15)
    #expect(activity.sorted(sources).map(\.id) == ["a", "c", "b"])
}

@Test func quietStreamsAndIndependentMeters() {
    let peak = Peak()
    peak.accumulate([-0.8, 0.1], count: 2)
    #expect(peak.drain() == 0.8)
    #expect(peak.drainHistory() == 0.8)
    peak.accumulate([0.3], count: 1)
    #expect(peak.drainHistory() == 0.3)
    #expect(peak.drain() == 0.3)
    #expect(Sample(source: a, amplitude: 0.0001, time: 1, muted: false) == nil)
    #expect(Sample(source: a, amplitude: .nan, time: 1, muted: false) == nil)
    #expect(Sample(source: a, amplitude: 1.1, time: 1, muted: false)?.point.db == 0)
}

@Test func zoomBounds() {
    let now = 100_000
    let range = TimeRange(now: now, duration: 5, ending: 2)
    #expect(range.width == 15)
    #expect(range.start == now + 1 - TimeRange.day)
    let day = TimeRange(now: now, duration: 100_000, ending: now + 200)
    #expect(day.end == now + 1)
    #expect(day.width == 86400)
    #expect(day.count == 600)
    #expect(TimeRange(now: now, duration: 300).step == 1)
}

@Test func persistencePeakBucketsMuteAndCleanup() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "history.sqlite")
    let store = HistoryStore(url: file)
    let now = 200_000
    let samples = [
        Sample(source: a, amplitude: 0.4, time: 199_991, muted: false),
        Sample(source: a, amplitude: 0.3, time: 199_991, muted: false),
        Sample(source: a, amplitude: 0.9, time: 199_991, muted: true),
        Sample(source: b, amplitude: 0.0011, time: 199_993, muted: false),
        Sample(source: b, amplitude: 1, time: 199_994, muted: false),
        Sample(source: c, amplitude: 0.5, time: 199_999, muted: true)
    ].compactMap { $0 }
    try await store.save(samples, now: now)
    let reopened = HistoryStore(url: file)
    let times = try await reopened.recent(now: now)
    #expect(times == ["a": 199_991, "b": 199_994, "c": 199_999])
    let range = TimeRange(now: now, duration: 15)
    let tracks = try await reopened.tracks(range, includeMuted: false)
    #expect(tracks.map(\.id) == ["b", "a"])
    let sample = try #require(tracks.last?.points[5])
    #expect(abs(sample.db + 7.9588) < 0.001)
    #expect(tracks.first?.points[6] == nil)
    let full = try await reopened.tracks(TimeRange(now: now, duration: 86400), includeMuted: true)
    #expect(full.count == 3)
    #expect(full.last?.points[599]?.muted == true)
    #expect(full[1].points[599]?.second == 199_994)
    #expect(full[1].points[599]?.db == 0)
    try await reopened.save([], now: now + 86400)
    #expect(try await reopened.recent(now: now).isEmpty)
    try await reopened.save(samples, now: now)
    try await reopened.clear()
    #expect(try await reopened.recent(now: now).isEmpty)
}
