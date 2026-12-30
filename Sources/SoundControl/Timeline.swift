import Foundation

/// Keep fractional positions between small trackpad events. The graph resolves
/// to whole seconds only when requesting the visible samples.
struct Timeline {
    static let minimum = 15
    private(set) var now: Int
    private(set) var span: Double
    private(set) var ending: Double?
    var live: Bool { ending == nil }
    var duration: Int { Int(span.rounded()) }
    var start: Double { (ending ?? Double(now + 1)) - span }
    var range: TimeRange {
        let startSecond = Int(start.rounded())
        let endSecond = Int((start + span).rounded())
        return TimeRange(start: startSecond, end: endSecond, span: duration)
    }

    func bucket(at fraction: Double) -> Int {
        let second = Int(start + fraction * span)
        return range.bucket(containing: second)
    }

    init(now: Int, duration: Int = 300) {
        self.now = now
        span = Double(min(TimeRange.day, max(Self.minimum, duration)))
    }

    mutating func tick(_ second: Int) {
        now = second
        if let ending { move(to: ending) }
    }

    mutating func move(to end: Double) {
        let latest = Double(now + 1)
        let bounded = max(latest - Double(TimeRange.day) + span, end)
        ending = bounded >= latest ? nil : bounded
    }

    mutating func follow() { ending = nil }

    mutating func pan(fraction: Double) {
        move(to: (ending ?? Double(now + 1)) + span * fraction)
    }

    /// Toolbar zoom follows the live edge or centers a paused view. Pointer
    /// gestures pin the time under the pointer, even when starting from Live.
    mutating func zoom(to seconds: Double, anchor: Double? = nil) {
        guard seconds.isFinite else { return }
        let next = min(Double(TimeRange.day), max(Double(Self.minimum), seconds))
        let fraction = min(1, max(0, anchor ?? (live ? 1 : 0.5)))
        let end = (ending ?? Double(now + 1)) + (next - span) * (1 - fraction)
        span = next
        move(to: end)
    }
}

struct SampleSeries: Sendable {
    let name: String
    var samples: [SoundPoint] = []

    func lowerBound(_ second: Int) -> Int {
        var low = 0, high = samples.count
        while low < high {
            let mid = low + (high - low) / 2
            if samples[mid].second < second { low = mid + 1 } else { high = mid }
        }
        return low
    }

    func track(id: String, in range: TimeRange, includeMuted: Bool) -> SoundTrack? {
        var i = lowerBound(range.start)
        let end = lowerBound(range.end)
        guard i < end else { return nil }
        var result = SoundTrack(id: id, name: name, last: range.start)
        result.points.reserveCapacity(min(end - i, range.count))
        while i < end {
            let bucket = range.bucket(containing: samples[i].second)
            let limit = range.interval(bucket).upperBound
            var best: SoundPoint?
            repeat {
                let point = samples[i]
                if includeMuted || !point.muted {
                    result.last = point.second
                    if point.db >= (best?.db ?? -.infinity) { best = point }
                }
                i += 1
            } while i < end && samples[i].second < limit
            if let best { result.points[bucket] = best }
        }
        return result.points.isEmpty ? nil : result
    }
}

/// Window-local snapshot. Only the small overlapping tail is refreshed each
/// second, independent of how often the user moves or resizes the viewport.
final class HistoryBuffer {
    private var series: [String: SampleSeries] = [:]
    private var through: Int?
    private var nextPrune = 0

    func interval(now: Int) -> Range<Int> {
        let first = now + 1 - TimeRange.day
        guard let through, through <= now else { return first..<(now + 1) }
        return max(first, through - 2)..<(now + 1)
    }

    func replace(_ interval: Range<Int>, with batch: [String: SampleSeries]) {
        let now = interval.upperBound - 1
        if interval.count == TimeRange.day { series.removeAll() }
        for id in Array(series.keys) {
            guard var data = series.removeValue(forKey: id) else { continue }
            let index = data.lowerBound(interval.lowerBound)
            data.samples.removeSubrange(index...)
            if now >= nextPrune {
                let expired = data.lowerBound(now + 1 - TimeRange.day)
                if expired > 0 { data.samples.removeFirst(expired) }
            }
            if !data.samples.isEmpty { series[id] = data }
        }
        if now >= nextPrune { nextPrune = now + 60 }
        for (id, incoming) in batch {
            if series[id] == nil { series[id] = incoming }
            else { series[id]?.samples.append(contentsOf: incoming.samples) }
        }
        through = now
    }

    func tracks(_ range: TimeRange, includeMuted: Bool) -> [SoundTrack] {
        series.compactMap { id, data in
            data.track(id: id, in: range, includeMuted: includeMuted)
        }
    }
}
