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
    let range = TimeRange(now: now, duration: 0, ending: 2)
    #expect(range.width == 1)
    #expect(range.start == now + 1 - TimeRange.day)
    let day = TimeRange(now: now, duration: 100_000, ending: now + 200)
    #expect(day.end == now + 1)
    #expect(day.width == 86400)
    #expect(day.count == 601) // Both edges contain partial intervals.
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
    let buffer = HistoryBuffer()
    let interval = buffer.interval(now: now)
    buffer.replace(interval, with: try await reopened.samples(in: interval))
    let tracks = buffer.tracks(range, includeMuted: false).sorted { $0.last > $1.last }
    #expect(tracks.map(\.id) == ["b", "a"])
    let sample = try #require(tracks.last?.points[5])
    #expect(abs(sample.db + 7.9588) < 0.001)
    #expect(tracks.first?.points[6] == nil)
    let day = TimeRange(now: now, duration: 86400)
    let full = buffer.tracks(day, includeMuted: true)
        .sorted { $0.last > $1.last }
    #expect(full.count == 3)
    #expect(full.last?.points[day.bucket(containing: 199_991)]?.muted == true)
    #expect(full[1].points[day.bucket(containing: 199_994)]?.second == 199_994)
    #expect(full[1].points[day.bucket(containing: 199_994)]?.db == 0)
    try await reopened.save([], now: now + 86400)
    #expect(try await reopened.recent(now: now).isEmpty)
    try await reopened.save(samples, now: now)
    try await reopened.clear()
    #expect(try await reopened.recent(now: now).isEmpty)
}

@Test func pointerZoomPreservesOlderPeaksAndIgnoresLiveTicks() {
    var timeline = Timeline(now: 99_999)
    let target = timeline.range.start + 75
    timeline.zoom(to: 120, anchor: 0.25)
    #expect(!timeline.live)
    #expect(timeline.range.start + 30 == target)
    timeline.tick(100_006)
    #expect(timeline.range.start + 30 == target)
    for _ in 0..<120 {
        timeline.zoom(to: timeline.span * 0.996, anchor: 0.25)
    }
    #expect(abs(Double(timeline.range.start - target) + timeline.span / 4) <= 1)
    timeline.zoom(to: 300, anchor: 0.25)
    #expect(timeline.range.start + 75 == target)
    timeline.follow()
    timeline.zoom(to: 60)
    #expect(timeline.live)
    #expect(timeline.range.end == 100_007)
}

@Test func smallDragDeltasReversalAndLimits() {
    var timeline = Timeline(now: 99_999, duration: 60)
    for _ in 0..<100 { timeline.pan(fraction: -0.001) }
    #expect(timeline.range.end == 99_994)
    let center = timeline.range.end - 30
    timeline.zoom(to: 0)
    #expect(timeline.duration == 1)
    timeline.zoom(to: 60)
    #expect(timeline.range.end - 30 == center)
    timeline.pan(fraction: -3000)
    #expect(timeline.range.start == 100_000 - TimeRange.day)
    timeline.zoom(to: 999_999)
    #expect(timeline.live)
    #expect(timeline.duration == TimeRange.day)
    timeline.zoom(to: 0.1, anchor: 0)
    #expect(timeline.range.start == 100_000 - TimeRange.day)
    timeline.pan(fraction: Double(TimeRange.day))
    #expect(timeline.live)
}

@Test func cacheMergesAndExpiresWithoutLosingPeakTime() throws {
    let buffer = HistoryBuffer()
    let now = 200_000
    let first = SoundPoint(second: now - 80, db: -9, muted: false)
    let peak = SoundPoint(second: now - 1, db: -1, muted: true)
    let revised = SoundPoint(second: now - 1, db: -3, muted: false)
    let next = SoundPoint(second: now, db: -11, muted: false)
    buffer.replace(buffer.interval(now: now), with: ["a": SampleSeries(name: "Player", samples: [first, peak])])
    let tail = buffer.interval(now: now + 1)
    #expect(tail == now - 2 ..< now + 2)
    buffer.replace(tail, with: ["a": SampleSeries(name: "Player", samples: [revised, next])])
    let wide = TimeRange(now: now + 1, duration: TimeRange.day)
    let track = try #require(buffer.tracks(wide, includeMuted: true).first)
    #expect(track.points[wide.bucket(containing: now - 1)] == revised)
    #expect(track.last == now)
    let close = TimeRange(now: now + 1, duration: 180)
    let detail = try #require(buffer.tracks(close, includeMuted: true).first)
    #expect(detail.points.count == 3)
    #expect(detail.points[98] == first)
    let later = now + TimeRange.day + 2
    buffer.replace(buffer.interval(now: later), with: [:])
    #expect(buffer.tracks(TimeRange(now: later, duration: TimeRange.day), includeMuted: true).isEmpty)
}

@Test func denseZoomPreservesSpikesAndGaps() throws {
    let buffer = HistoryBuffer()
    let now = 99_999
    let points = (13_600...now).compactMap { t -> SoundPoint? in
        if (60_000..<60_900).contains(t) { return nil }
        return SoundPoint(second: t, db: t == 70_000 ? -0.1 : -40, muted: false)
    }
    buffer.replace(buffer.interval(now: now), with: ["a": SampleSeries(name: "Player", samples: points)])
    for width in [86400, 43200, 21000, 6000, 1200, 601, 600, 300, 30, 15] {
        let r = TimeRange(now: now, duration: width, ending: 70_000 + width / 2)
        let result = try #require(buffer.tracks(r, includeMuted: true).first)
        #expect(result.points.count <= 601)
        #expect(result.points[r.bucket(containing: 70_000)]?.second == 70_000)
        #expect(result.points.values.allSatisfy { !(60_000..<60_900).contains($0.second) })
    }
}

@Test func completedPeaksStayFixedAsLiveWindowSlides() throws {
    let now = 200_000
    // Include the 15m 11s view, plus wider intervals and a one-second view.
    let series = SampleSeries(name: "Player", samples: (now-600...now-150).map {
        SoundPoint(second: $0, db: -Double(($0 * 13) % 47), muted: false)
    })
    for width in [600, 911, 1801, 3600, 21600, 86400] {
        let range = TimeRange(now: now, duration: width)
        let baseline = try #require(series.track(id: "a", in: range, includeMuted: true))
        for advance in [1, 2, 3, 5, 11] {
            let next = TimeRange(now: now + advance, duration: width)
            let live = try #require(series.track(id: "a", in: next, includeMuted: true))
            for (bucket, peak) in baseline.points {
                let seconds = range.interval(bucket)
                guard seconds.lowerBound >= next.start, seconds.upperBound < range.end else { continue }
                let index = next.bucket(containing: peak.second)
                #expect(next.interval(index) == seconds)
                #expect(live.points[index] == peak)
            }
        }
    }
}

@Test func fractionalPanKeepsResolutionAndClipsPartialBuckets() {
    var timeline = Timeline(now: 200_000)
    timeline.zoom(to: 600.4, anchor: 0.5)
    for _ in 0..<50 {
        timeline.pan(fraction: -0.0005)
        #expect(timeline.range.step == 1)
    }
    timeline.zoom(to: 911)
    let r = timeline.range
    #expect(r.step == 2)
    #expect(r.interval(0).lowerBound == r.start)
    #expect(r.interval(r.count - 1).upperBound == r.end)
    #expect(timeline.bucket(at: 0) == 0)
    #expect(timeline.bucket(at: 1) == r.count - 1)
    for second in r.start..<r.end {
        #expect(r.interval(r.bucket(containing: second)).contains(second))
    }
}
